## Unit tests for Built-in Tools: Calculator, Echo, Time, Sandboxed Workspace, Web SSRF, Computer Control

import std/[unittest, asyncdispatch, json, os, strutils]
import ../src/nimagent/tools/registry
import ../src/nimagent/tools/builtin/calculator
import ../src/nimagent/tools/builtin/echo_tool
import ../src/nimagent/tools/builtin/time
import ../src/nimagent/tools/builtin/workspace_tools
import ../src/nimagent/tools/builtin/web
import ../src/nimagent/tools/builtin/computer_control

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

    let okRes = waitFor reg.callTool("calculator", """{"expression":"2 + 3 * 4"}""")
    check okRes == "14.0"

    let divZeroRes = waitFor reg.callTool("calculator", """{"expression":"10 / (5 - 5)"}""")
    check "Division by zero" in divZeroRes

    let badExprRes = waitFor reg.callTool("calculator", """{"expression":"2 + * 3"}""")
    check badExprRes.startsWith("Error:")

  test "Echo tool and Time tool (ISO8601, RFC2822 GMT, Unix)":
    let reg = newToolRegistry()
    reg.register(echoTool())
    reg.register(timeNowTool())

    let echoed = waitFor reg.callTool("echo", """{"message":"Hello NimAgent!"}""")
    check echoed == "Hello NimAgent!"

    # Extra unknown argument rejected by echoTool's strict schema
    let badEcho = waitFor reg.callTool("echo", """{"message":"hi","unexpected":1}""")
    check "Error validating arguments" in badEcho

    let isoStr = waitFor reg.callTool("timeNow", """{"format":"ISO8601"}""")
    check "T" in isoStr and isoStr.len >= 19

    let rfcStr = waitFor reg.callTool("timeNow", """{"format":"RFC2822"}""")
    check rfcStr.endsWith("GMT")

    let unixStr = waitFor reg.callTool("timeNow", """{"format":"Unix"}""")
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
    let w1 = waitFor reg.callTool("workspaceWrite", """{"path":"notes/todo.txt","content":"Buy milk\nImplement RAG"}""")
    check w1.startsWith("Successfully wrote")

    # 2. Overwrite blocked by default
    let w2 = waitFor reg.callTool("workspaceWrite", """{"path":"notes/todo.txt","content":"Overwrite attempt"}""")
    check "overwrite is disabled" in w2

    # 3. Overwrite allowed when allowOverwrite=true
    let w3 = waitFor reg.callTool("workspaceWrite", """{"path":"notes/todo.txt","content":"Line1\nSecretToken42","allowOverwrite":true}""")
    check w3.startsWith("Successfully wrote")

    # 4. Read back
    let r1 = waitFor reg.callTool("workspaceRead", """{"path":"notes/todo.txt"}""")
    check "SecretToken42" in r1

    # 5. Search across workspace
    let s1 = waitFor reg.callTool("workspaceSearch", """{"query":"secrettoken42"}""")
    let searchArr = parseJson(s1)
    check searchArr.kind == JArray
    check searchArr.len == 1
    check searchArr[0]["path"].getStr() == "notes/todo.txt"
    check searchArr[0]["line"].getInt() == 2

    # 6. Recursive list respects maxDepth = 2
    createDir(tmpRoot / "d1" / "d2" / "d3")
    writeFile(tmpRoot / "d1" / "d2" / "inside_d2.txt", "ok")
    writeFile(tmpRoot / "d1" / "d2" / "d3" / "too_deep.txt", "hidden by depth")

    let listJson = parseJson(waitFor reg.callTool("workspaceList", """{}"""))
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

    let ssrf1 = waitFor reg.callTool("httpFetch", """{"url":"http://127.0.0.1:8080/admin"}""")
    check "blocked" in ssrf1

    let ssrf2 = waitFor reg.callTool("httpFetch", """{"url":"http://169.254.169.254/latest/meta-data/"}""")
    check "blocked" in ssrf2

    let badScheme = waitFor reg.callTool("httpFetch", """{"url":"file:///etc/passwd"}""")
    check "Only http:// and https://" in badScheme

  test "Computer control shell quoting and screenshot path validation":
    let cmd = buildKeyboardKeyCommand("Return; rm -rf /")
    check cmd.startsWith("xdotool key -- ")
    # Shell metacharacters are safely enclosed in single quotes on POSIX
    when defined(posix):
      check cmd == "xdotool key -- 'Return; rm -rf /'"

    check validateScreenshotSavePath("/tmp/valid_capture.png").isValid
    check not validateScreenshotSavePath("../escape.png").isValid
    check not validateScreenshotSavePath("/etc/passwd.png").isValid
    check not validateScreenshotSavePath("/tmp/not_an_image.sh").isValid
