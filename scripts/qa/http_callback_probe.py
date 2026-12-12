#!/usr/bin/env python3
"""One loopback HTTP diagnostic; instrument only a temporary copy of SDK src/."""
import argparse
import os
from pathlib import Path
import shutil
import sys
import tempfile

PROBE = r'''import std/[asyncdispatch, asynchttpserver, json, monotimes, times]
import nimagent/tools/builtin/web

proc probe() {.async.} =
  let server = newAsyncHttpServer()
  server.listen(Port(0), "127.0.0.1")
  defer: server.close()
  let port = server.getPort.uint16
  var received = 0
  proc receive(req: Request) {.async, gcsafe.} =
    inc received
    await req.respond(Http200, "probe-ok", newHttpHeaders({"Connection": "close"}))
  let accepted = server.acceptRequest(receive)
  let fetch = httpFetchTool(allowPrivateNetworks = true, timeoutMs = 2_000)
  let started = getMonoTime()
  var report = %*{"port": port, "result": "unknown"}
  try:
    let body = await fetch.action(%*{"url": "http://127.0.0.1:" & $port & "/probe"})
    report["bodyMatches"] = %(body == "probe-ok")
    report["result"] = %"ok"
  except WebFetchError as error:
    report["result"] = %"error"
    report["code"] = %error.code
    report["phase"] = %error.transportPhase
    report["nativeCode"] = %error.transportCode
    report["option"] = %error.transportOption
  report["elapsedMs"] = %((getMonoTime() - started).inMilliseconds)
  report["received"] = %received
  report["acceptFinishedBeforeWait"] = %accepted.finished
  echo $report
  let acceptedInTime = await withTimeout(accepted, 250)
  echo $(%*{"acceptedInTime": acceptedInTime, "received": received})

waitFor probe()
'''


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Transport source differs from the expected diagnostic baseline")
    return text.replace(old, new, 1)


def instrument(text):
    start = text.index("proc openChecked(")
    end = text.index("\nproc receive(", start)
    callback = text[start:end]
    callback = replace_once(callback,
        "  let t = cast[ptr Transfer](data)\n",
        '''  let t = cast[ptr Transfer](data)
  let entryErrno = posix.errno
  echo "curl-open purpose=", purpose, " family=", dest.family,
    " socktype=", dest.socktype, " protocol=", dest.protocol,
    " length=", dest.length, " ipv4Size=", sizeof(Sockaddr_in),
    " ipv6Size=", sizeof(Sockaddr_in6)
  posix.errno = entryErrno
''')
    # Keep both the original diagnostic baseline and the corrected flag-aware
    # guard usable. Match exact guards and retain the selected condition.
    guards = (
        "  if purpose != 0 or dest.socktype != posix.SOCK_STREAM: return -1",
        "  if purpose != 0 or socketType != posix.SOCK_STREAM: return -1",
    )
    matching = [guard for guard in guards if guard in callback]
    if len(matching) != 1:
        raise ValueError("Transport source differs from the expected diagnostic baseline")
    guard = matching[0]
    callback = replace_once(callback, guard,
        guard.removesuffix(": return -1") + ''':
    let traceErrno = posix.errno
    echo "curl-open reject=purpose_or_type"
    posix.errno = traceErrno
    return -1''')
    callback = replace_once(callback,
        "  else:\n    return -1",
        "  else:\n    let traceErrno = posix.errno\n    echo \"curl-open reject=family_or_length\"\n    posix.errno = traceErrno\n    return -1")
    callback = replace_once(callback,
        "    t.denied = true",
        '''    let traceErrno = posix.errno
    echo "curl-open reject=policy portMatches=", (port.int == t.port),
      " privateAllowed=", t.privateAllowed
    posix.errno = traceErrno
    t.denied = true''')
    callback = replace_once(callback,
        "  return cint(posix.socket(dest.family, dest.socktype or SOCK_CLOEXEC, dest.protocol))",
        '''  let socketResult = posix.socket(dest.family, dest.socktype or SOCK_CLOEXEC, dest.protocol)
  let socketErrno = posix.errno
  echo "curl-open descriptor=", cint(socketResult), " errno=", (if cint(socketResult) < 0: socketErrno else: 0.cint)
  posix.errno = socketErrno
  return cint(socketResult)''')
    return text[:start] + callback + text[end:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-root", required=True, type=Path)
    parser.add_argument("--nim", required=True)
    args = parser.parse_args()
    sdk = args.sdk_root.resolve(strict=True)
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(sdk / "scripts/qa"))
    from campaign import run_process
    from campaign_credentials import sanitized_environment
    environment = sanitized_environment()
    source = sdk / "src/nimagent/tools/builtin/web_transfer.nim"
    patched = instrument(source.read_text())
    temporary_parent = Path(os.environ.get("TMPDIR", "/tmp")).resolve(strict=True)
    protected_root = sdk.parent if (sdk.parent / "owner.json").is_file() else sdk
    if temporary_parent.is_relative_to(protected_root):
        raise ValueError("TMPDIR must be outside the SDK and its campaign evidence")
    with tempfile.TemporaryDirectory(prefix="nimagent-http-callback-", dir=temporary_parent) as name:
        work = Path(name).resolve()
        if work.is_relative_to(sdk):
            raise ValueError("TMPDIR must be outside the SDK checkout")

        def invoke(argv, log_name, timeout):
            log = work / log_name
            result = run_process(argv, cwd=work, env=environment,
                                 log=log, timeout=timeout)
            print(log.read_text(errors="replace"), end="", flush=True)
            if result["status"] != "passed":
                raise RuntimeError("Diagnostic command " + result["status"] + ": " + log_name)

        invoke([sys.executable, "-c",
                "import ctypes,json; c=ctypes.CDLL('libcurl.so.4'); "
                "c.curl_version.restype=ctypes.c_char_p; "
                "print(json.dumps({'libcurl':c.curl_version().decode()}))"], "version.log", 5)
        shutil.copytree(sdk / "src", work / "src")
        (work / "src/nimagent/tools/builtin/web_transfer.nim").write_text(patched)
        probe = work / "http_callback_probe.nim"
        probe.write_text(PROBE)
        binary = work / "http_callback_probe"
        invoke([args.nim, "c", "--hints:off", "-d:ssl",
                        "--path:" + str(work / "src"),
                        "--nimcache:" + str(work / "nimcache"),
                        "--out:" + str(binary), str(probe)],
               "compile.log", 120)
        invoke([str(binary)], "probe.log", 10)


if __name__ == "__main__":
    main()
