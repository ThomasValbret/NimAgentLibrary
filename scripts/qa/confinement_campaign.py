#!/usr/bin/env python3
"""Offline, host-authorized confinement campaign. Never confuses skips with proof.

Run from repository root. Native tests own the actual canaries; this runner
collects their logs, process exit statuses, and expected case observations.
No installation, firewall/ACL/cgroup changes or provider calls are performed.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import time

# Each suite's expected native cases are explicit: if a conditional compile
# or an altered test silently omits them, a successful process is not enough.
COMMON = {
    "confinement": (
        "none leaves the standard agent unchanged, does not install a shell",
        "backends are explicit, not selected from the current host",
        "incompatible platform and invalid configurations do not register a shell",
    ),
    "candidate": (
        "one verified Git tree published atomically with add and remove, checkout preserved",
        "stale and rejected proofs cannot authorize a newer state",
        "required verifiers bind to the same revision and session",
        "mutation during verification invalidates proof",
        "recovery after process death before or after create never replays an effect",
        "candidate execution ownership and unresolved effects block verification and publication",
    ),
}
LINUX = {
    "confinement": (
        "native selection never falls back to a present bubblewrap executable",
        "composition registers the existing shell and preserves host authorization",
        "common composition refuses a workspace-owned launcher and never launches a substituted host helper",
        "common composition keeps workspace identity pinned across calls",
        "common kernel profile verifies local writes and external denial on a supported host",
    ),
    "project_tools": (
        "native kernel lock refuses external writes and socket creation or fails closed",
        "shell never accepts a host executor with unconfirmed termination",
        "shell refuses replacement of its bound workspace",
    ),
    "disposable_shell": (
        "native namespace overlay and descendant teardown on provisioned host",
        "native candidate retains files and publishes only through the host on provisioned Linux",
        "all confinement layers on explicitly provisioned host",
        "real namespace and overlay canaries on explicitly provisioned host",
        "real delegated cgroup admission and cleanup on provisioned host",
        "persistent candidate commands and explicit publication on provisioned host",
        "orphan cgroup recovery is journal-bound on provisioned host",
    ),
}
WINDOWS = {
    "windows_process": (
        "real full-duplex pipe traffic with bounded separate output",
        "output cap, timeout and cancellation stop the job",
        "leader exit disposes of a descendant holding stdio",
        "real independent guardian records empty job after normal completion",
        "real guardian outlives killed host and confirms descendant teardown",
    ),
    "windows_worktree_lock": (
        "real second process cannot enter while locked, can after release",
        "exception and abrupt child termination release kernel lock",
    ),
    "windows_sandbox": (
        "durable lease phases fail closed and remain in the existing journal",
        "durable lease rejects a changed resource identity",
        "provisioned crash recovery cleans confirmed idle workspace only",
        "provisioned disposable workspace isolates profile and deletes only own tree",
        "native Windows job and AppContainer fixture on provisioned host",
        "provisioned LPAC requires verified opt-out before resume",
    ),
    "windows_network": (
        "real ordinary runner reaches controlled IPv4 and IPv6 TCP and UDP canaries",
        "unreachable TCP endpoint and missing UDP echo never qualify denial",
        "provisioned AppContainer and LPAC local and remote network canaries",
    ),
    "candidate": (
        "Windows base executable modes are preserved and additions stay non-executable",
        "native Windows snapshot refuses junction and hardlink",
    ),
}
CASE = re.compile(r"^\s*\[(OK|FAILED|SKIPPED)\]\s+(.+?)\s*$", re.M)
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def classify(output, code, expected):
    clean = ANSI.sub("", output)
    found = {}
    duplicates = []
    for state, name in CASE.findall(clean):
        if name in found:
            duplicates.append(name)
        found[name] = state
    missing = sorted(set(expected) - found.keys())
    skipped = sorted(name for name, state in found.items() if state == "SKIPPED")
    failed = sorted(name for name, state in found.items() if state == "FAILED")
    unqualified = [line.strip() for line in clean.splitlines()
                   if "NOT QUALIFIED:" in line]
    if code != 0 or missing or duplicates or failed:
        status = "failed"
    elif skipped or unqualified:
        status = "not_qualified"
    else:
        status = "passed"
    return dict(status=status, exit_code=code, cases=found, missing=missing,
                duplicates=duplicates, failed=failed, skipped=skipped,
                not_qualified=unqualified)


def suite_plan(system):
    if system not in ("Linux", "Windows"):
        raise ValueError("Full confinement campaign requires Linux or Windows")
    merged = dict(COMMON)
    for name, cases in (LINUX if system == "Linux" else WINDOWS).items():
        merged[name] = merged.get(name, ()) + cases
    return merged


def capture(args, timeout, log):
    start = time.monotonic()
    try:
        p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout, check=False)
        raw, code = p.stdout, p.returncode
    except subprocess.TimeoutExpired as e:
        raw = (e.stdout or b"") + b"\nHARNESS TIMEOUT\n"
        code = 124
    except OSError as e:
        raw, code = str(e).encode("utf-8"), 125
    log.write_bytes(raw)
    return raw.decode("utf-8", errors="replace"), code, {
        "command": args, "duration_seconds": round(time.monotonic()-start, 3),
        "log": log.name, "sha256": hashlib.sha256(raw).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True,
                        help="New evidence directory (never overwrites a previous run)")
    parser.add_argument("--strict", action="store_true",
                        help="Nonzero exit if ANY native case remains unqualified")
    args = parser.parse_args()
    system = platform.system()
    plan = suite_plan(system)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    report = {"schema": 1, "platform": system, "machine": platform.machine(),
              "kernel": platform.release(), "strict": args.strict, "suites": {}}
    rev, code, meta = capture(["git", "rev-parse", "HEAD"], 15, out/"git.log")
    report["revision"] = rev.strip() if code == 0 else None
    dirty, code, _ = capture(["git", "status", "--porcelain", "--untracked-files=no"],
                             15, out/"git-status.log")
    report["tracked_worktree_clean"] = code == 0 and not dirty.strip()
    version, code, _ = capture(["nim", "--version"], 15, out/"nim-version.log")
    report["nim_version"] = version.strip() if code == 0 else None
    # In strict mode the existing Windows network suite additionally enforces
    # completeness of both modes and the operator-controlled remote target.
    if args.strict and system == "Windows":
        os.environ["NIMAGENT_WINDOWS_REQUIRE_NETWORK"] = "1"
    for name, expected in plan.items():
        binary = out / (name + (".exe" if system == "Windows" else ""))
        _, compile_code, compile_meta = capture(
            ["nim", "c", "--path:src", "-d:ssl", "-o:"+str(binary),
             "tests/test_"+name+".nim"], 600, out/(name+".compile.log"))
        if compile_code != 0:
            receipt = {"status": "failed", "compile_exit_code": compile_code,
                       "compile": compile_meta, "missing": list(expected)}
        else:
            output, run_code, run_meta = capture([str(binary)], 300, out/(name+".run.log"))
            receipt = classify(output, run_code, expected)
            receipt.update(compile=compile_meta, run=run_meta)
        report["suites"][name] = receipt
        print(name + ": " + receipt["status"], flush=True)
        (out/"report.json").write_text(json.dumps(report, indent=2)+"\n", encoding="utf-8")
    statuses = [s["status"] for s in report["suites"].values()]
    if "failed" in statuses or report["revision"] is None or report["nim_version"] is None:
        report["status"] = "failed"
    elif "not_qualified" in statuses or not report["tracked_worktree_clean"]:
        report["status"] = "not_qualified"
    else:
        report["status"] = "passed"
    (out/"report.json").write_text(json.dumps(report, indent=2)+"\n", encoding="utf-8")
    print("campaign: " + report["status"], flush=True)
    return int(report["status"] == "failed" or
               (args.strict and report["status"] != "passed"))


if __name__ == "__main__":
    sys.exit(main())
