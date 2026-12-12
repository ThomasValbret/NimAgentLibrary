## Unit tests for Built-in Tools: Calculator, Echo, Time, Sandboxed Workspace, Web SSRF, Computer Control

import std/[unittest, asyncdispatch, json, os, strutils, uri, asynchttpserver,
            net, monotimes, times]
import ../src/nimagent/tools/registry
import ../src/nimagent/utils/platform
import ../src/nimagent/tools/builtin/calculator
import ../src/nimagent/tools/builtin/echo_tool
import ../src/nimagent/tools/builtin/time
import ../src/nimagent/tools/builtin/workspace_tools
import ../src/nimagent/tools/builtin/web
import ../src/nimagent/tools/builtin/computer_control

when NimAgentPlatformLinux:
  import ./fixtures/web_socket_policy
  runSocketPolicyTests()

proc finishRequest(server: AsyncHttpServer, accepted: Future[void],
                   timeoutMs = 2_000): Future[void] {.async.} =
  # A failed client may never connect. Closing the listener also unregisters the
  # outstanding accept; a timeout alone would leave it in the dispatcher.
  if not await withTimeout(accepted, timeoutMs):
    server.close()
    raise newException(IOError, "HTTP fixture did not receive a connection before deadline")
  await accepted

suite "Built-in Tools Suite":

  test "Calculator recursive descent precedence, parentheses, unary minus, and right-assoc power":
    check evaluateArithmetic("2 + 3 * 4") == 14.0
    check evaluateArithmetic("4 * (2 + 3)") == 20.0
    check evaluateArithmetic("-5 + 3") == -2.0
    check evaluateArithmetic("-(2 + 3) * -4") == 20.0
    check evaluateArithmetic("2 ^ 3 ^ 2") == 512.0
    check evaluateArithmetic("17 % 5") == 2.0
    check evaluateArithmetic("((10 - 2) / 4) + 1.5") == 3.5

    let reg = newToolRegistry()
    reg.register(calculatorTool())

    let okRes = waitFor reg.invokeToolRaw("calculator", """{"expression":"2 + 3 * 4"}""")
    check okRes == "14.0"

    let divZeroRes = waitFor reg.invokeToolRaw("calculator", """{"expression":"10 / (5 - 5)"}""")
    check "Division by zero" in divZeroRes

    let badExprRes = waitFor reg.invokeToolRaw("calculator", """{"expression":"2 + * 3"}""")
    check badExprRes.startsWith("Error:")

  test "Echo tool and Time tool (ISO8601, RFC2822 GMT, Unix)":
    let reg = newToolRegistry()
    reg.register(echoTool())
    reg.register(timeNowTool())

    let echoed = waitFor reg.invokeToolRaw("echo", """{"message":"Hello NimAgent!"}""")
    check echoed == "Hello NimAgent!"

    # Extra unknown argument rejected by echoTool's strict schema
    let badEcho = waitFor reg.invokeToolRaw("echo", """{"message":"hi","unexpected":1}""")
    check "Error validating arguments" in badEcho

    let isoStr = waitFor reg.invokeToolRaw("timeNow", """{"format":"ISO8601"}""")
    check "T" in isoStr and isoStr.len >= 19

    let rfcStr = waitFor reg.invokeToolRaw("timeNow", """{"format":"RFC2822"}""")
    check rfcStr.endsWith("GMT")

    let unixStr = waitFor reg.invokeToolRaw("timeNow", """{"format":"Unix"}""")
    check parseBiggestInt(unixStr) > 1_700_000_000

  test "Workspace sandboxed tools: write/overwrite/read/list(maxDepth)/search & symlink/traversal defense":
    let tmpRoot = getTempDir() / "nimagent_test_ws_" & $getCurrentProcessId()
    if dirExists(tmpRoot):
      removeDir(tmpRoot)
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    var cfg = defaultWorkspaceConfig(tmpRoot)
    cfg.maxDepth = 2
    cfg.maxFiles = 20

    let reg = newToolRegistry()
    for t in newWorkspaceTools(cfg):
      reg.register(t)

    # 1. Write new file
    let w1 = waitFor reg.invokeToolRaw("workspaceWrite", """{"path":"notes/todo.txt","content":"Buy milk\nImplement RAG"}""")
    check w1.startsWith("Successfully wrote")

    # 2. Overwrite blocked by default
    let w2 = waitFor reg.invokeToolRaw("workspaceWrite", """{"path":"notes/todo.txt","content":"Overwrite attempt"}""")
    check "overwrite is disabled" in w2

    # 3. Overwrite allowed when allowOverwrite=true
    let w3 = waitFor reg.invokeToolRaw("workspaceWrite", """{"path":"notes/todo.txt","content":"Line1\nSecretToken42","allowOverwrite":true}""")
    check w3.startsWith("Successfully wrote")

    # 4. Read back
    let r1 = waitFor reg.invokeToolRaw("workspaceRead", """{"path":"notes/todo.txt"}""")
    check "SecretToken42" in r1

    # 5. Search across workspace
    let s1 = waitFor reg.invokeToolRaw("workspaceSearch", """{"query":"secrettoken42"}""")
    let searchArr = parseJson(s1)
    check searchArr.kind == JArray
    check searchArr.len == 1
    check searchArr[0]["path"].getStr() == "notes/todo.txt"
    check searchArr[0]["line"].getInt() == 2

    # 6. Recursive list respects maxDepth = 2
    createDir(tmpRoot / "d1" / "d2" / "d3")
    writeFile(tmpRoot / "d1" / "d2" / "inside_d2.txt", "ok")
    writeFile(tmpRoot / "d1" / "d2" / "d3" / "too_deep.txt", "hidden by depth")

    let listJson = parseJson(waitFor reg.invokeToolRaw("workspaceList", """{}"""))
    var listedPaths: seq[string] = @[]
    for item in listJson:
      listedPaths.add(item["path"].getStr())
    check "notes/todo.txt" in listedPaths
    check "d1/d2" in listedPaths
    check "d1/d2/d3/too_deep.txt" notin listedPaths

    # 7. Reject traversal, absolute paths, and hidden files
    check not validateWorkspacePath(cfg, "../outside.txt").isValid
    check not validateWorkspacePath(cfg, "/etc/passwd").isValid
    check not validateWorkspacePath(cfg, ".env").isValid

    # 8. Reject symlink escaping workspace root
    when defined(posix):
      let outsideFile = getTempDir() / "nimagent_outside_" & $getCurrentProcessId() & ".txt"
      writeFile(outsideFile, "outside secret")
      defer:
        if fileExists(outsideFile):
          removeFile(outsideFile)
      createSymlink(outsideFile, tmpRoot / "escape_link.txt")
      let (symOk, symErr) = validateWorkspacePath(cfg, "escape_link.txt")
      check not symOk
      check "escapes workspace root" in symErr

  test "Web fetch SSRF host blocker & HTML readable text extraction":
    check isPrivateOrBlockedHost("localhost")
    check isPrivateOrBlockedHost("127.0.0.1")
    check isPrivateOrBlockedHost("10.0.0.5")
    check isPrivateOrBlockedHost("172.16.4.1")
    check isPrivateOrBlockedHost("192.168.1.10")
    check isPrivateOrBlockedHost("169.254.169.254")
    check isPrivateOrBlockedHost("[::1]")
    check isPrivateOrBlockedHost("metadata.google.internal")
    check not isPrivateOrBlockedHost("example.com")
    check not isPrivateOrBlockedHost("93.184.216.34")

    let sampleHtml = """
      <html>
        <head><style>body { color: red; }</style><script>alert("xss");</script></head>
        <body><h1>Title &amp; Intro</h1><p>Hello   <b>world</b>!</p></body>
      </html>
    """
    let extracted = extractReadableText(sampleHtml)
    check extracted == "Title & Intro Hello world !"

    let reg = newToolRegistry()
    reg.register(httpFetchTool())

    let ssrf1 = waitFor reg.invokeToolRaw("httpFetch", """{"url":"http://127.0.0.1:8080/admin"}""")
    check "blocked" in ssrf1

    let ssrf2 = waitFor reg.invokeToolRaw("httpFetch", """{"url":"http://169.254.169.254/latest/meta-data/"}""")
    check "blocked" in ssrf2

    let badScheme = waitFor reg.invokeToolRaw("httpFetch", """{"url":"file:///etc/passwd"}""")
    check "\"code\":\"blocked_scheme\"" in badScheme

  test "Computer control argv builders and screenshot path validation":
    let argv = buildKeyboardKeyArgv("Return; rm -rf /")
    check argv == @["key", "--", "Return; rm -rf /"]

    check validateScreenshotSavePath("/tmp/valid_capture.png").isValid
    check not validateScreenshotSavePath("../escape.png").isValid
    check not validateScreenshotSavePath("/etc/passwd.png").isValid
    check not validateScreenshotSavePath("/tmp/not_an_image.sh").isValid

llmTool "Legacy pure function":
  proc lengthOf(s: string): int = s.len
llmTool "Declared pure function", secStandard, {tpReadOnly, tpNoNetwork}:
  proc countLetters(s: string): int = s.len

suite "Explicit network and tool boundaries":
  test "public targets pin one numeric destination and reject unusable destinations":
    var calls = 0
    proc lookup(host: string): seq[string] {.gcsafe.} =
      doAssert host == "fixture.example"
      inc calls
      if calls == 1: @["93.184.216.34"] else: @["127.0.0.1"]
    let url = parseUri("http://fixture.example/page")
    let pinned = publicFetchTarget(url, lookup)
    check $pinned == "http://93.184.216.34/page"
    expect ValueError: discard publicFetchTarget(url, lookup)
    check calls == 2 and pinned.hostname == "93.184.216.34"
    for target in ["http://127.1/", "http://2130706433/", "http://0177.0.0.1/",
                   "http://[::1]/", "http://[::ffff:127.0.0.1]/", "http://[fc00::1]/",
                   "http://10.2.3.4/", "http://93.184.216.34:22/", "ftp://fixture.example/"]:
      expect ValueError: discard publicFetchTarget(parseUri(target), lookup)
    check calls == 2

  test "missing client connection fails the fixture within its deadline":
    proc exercise() {.async.} =
      let server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      defer: server.close()
      var seen = false
      proc receive(req: Request) {.async, gcsafe.} =
        seen = true
        await req.respond(Http200, "unexpected")
      let accepted = server.acceptRequest(receive)
      let fetch = httpFetchTool()
      var code = ""
      try:
        discard await fetch.action(%*{"url":"http://127.0.0.1:" & $server.getPort.uint16})
      except WebFetchError as error:
        code = error.code
      check code == "blocked_destination"
      let started = getMonoTime()
      var timedOut = false
      try: await finishRequest(server, accepted, 50)
      except IOError as error:
        timedOut = "did not receive a connection" in error.msg
      check timedOut
      check not seen
      check (getMonoTime() - started).inMilliseconds < 2_000
    waitFor exercise()

  test "authorized local transport returns redirects without following Location":
    proc exercise() {.async.} =
      let server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      defer: server.close()
      let base = "http://127.0.0.1:" & $server.getPort.uint16
      var seen: seq[string]
      proc receive(req: Request) {.async, gcsafe.} =
        seen.add(req.url.path)
        case req.url.path
        of "/allowed": await req.respond(Http200, "witness")
        of "/redirect": await req.respond(Http302, "", newHttpHeaders({"Location":base & "/forbidden"}))
        else: await req.respond(Http404, "")
      let fetch = httpFetchTool(allowPrivateNetworks = true, timeoutMs = 2_000)
      for path in ["/allowed", "/redirect"]:
        let accepted = server.acceptRequest(receive)
        var code = ""
        var status = 0
        var output = ""
        try: output = await fetch.action(%*{"url":base & path})
        except WebFetchError as error:
          code = error.code
          status = error.httpStatus
          # Keep the original client diagnosis if the missing connection makes
          # finishRequest fail next. Do not copy its URL-bearing input/message.
          checkpoint("HTTP client: code=" & error.code &
            " status=" & $error.httpStatus & " phase=" & error.transportPhase &
            " nativeCode=" & $error.transportCode & " option=" & $error.transportOption)
        await finishRequest(server, accepted)
        if path == "/allowed": check output == "witness" and code.len == 0
        else: check code == "http_status" and status == 302
      check seen == @["/allowed", "/redirect"]
    waitFor exercise()

  when NimAgentPlatformLinux:
    test "connection failure exposes numeric curl diagnostics without URL contents":
      # Hold the port without listening, so no unrelated process can claim it.
      let reserved = newSocket()
      reserved.bindAddr(Port(0), "127.0.0.1")
      defer: reserved.close()
      let port = reserved.getLocalAddr()[1]
      let fetch = httpFetchTool(allowPrivateNetworks = true, timeoutMs = 2_000)
      var diagnosed = false
      try:
        discard waitFor fetch.action(%*{
          "url":"http://127.0.0.1:" & $port.uint16 & "/private-path?secret=fixture-secret"})
      except WebFetchError as error:
        diagnosed = true
        check error.code == "transport_error"
        check error.transportPhase == "transfer"
        check error.transportCode == 7 # CURLE_COULDNT_CONNECT
        check error.transportOption == 0
        let payload = parseJson(error.msg.split("\nAsync traceback:")[0])
        check payload["error"]["transport"]["code"].getInt == 7
        check "private-path" notin error.msg
        check "fixture-secret" notin error.msg
        check "127.0.0.1" notin error.msg
      check diagnosed

  test "strict registry requires explicit coherent capability assertions":
    let old = newToolRegistry([lengthOfTool()])
    check old.hasTool("lengthOf")
    let strict = newToolRegistry(requireExplicitPermissions = true)
    expect ValueError: strict.register(lengthOfTool())
    check not strict.hasTool("lengthOf")
    strict.register(countLettersTool())
    check (waitFor strict.invokeToolRaw("countLetters", """{"s":"abc"}""")) == "3"
    var invalid = countLettersTool()
    invalid.permissions = {tpNetwork, tpNoNetwork}
    expect ValueError: strict.register(invalid)
    invalid.permissions = defaultWritePermissions()
    invalid.securityLevel = secNone
    expect ValueError: strict.register(invalid)
    invalid.securityLevel = secStandard
    strict.register(invalid)
    check strict.getTool("countLetters").mandatoryConfirmation

suite "Builtin effect declarations":
  test "read-only workspace tools never create their missing root":
    let root = getTempDir() / ("nimagent-absent-root-" & $getCurrentProcessId())
    if dirExists(root): removeDir(root)
    let cfg = defaultWorkspaceConfig(root)
    check workspaceListWithConfig(cfg) == "[]"
    check workspaceReadWithConfig(cfg, "a.txt").startsWith("Error:")
    check workspaceSearchWithConfig(cfg, "x") == "[]"
    check not dirExists(root)
  test "calculator and time explicitly declare read-only":
    check calculatorTool().effectClass == teReadOnly
    check timeNowTool().effectClass == teReadOnly
  test "all workspace write overloads declare the native witness contract on Linux":
    when NimAgentPlatformLinux:
      for tool in [workspaceWriteTool(defaultWorkspaceConfig()), workspaceWriteTool(newWorkspace()), workspaceWriteTool()]:
        check tool.effectClass == teVerified
        check tool.effectPrepare != nil and tool.preparedAction != nil and tool.effectProbe != nil
