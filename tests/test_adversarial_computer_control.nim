## L3 adversarial vectors for computer_control: argv-direct, no shell, injectable runner.
import std/[os, strutils, unittest, asyncdispatch, json]
import nimagent
import ../src/nimagent/tools/builtin/computer_control

type
  CapturedCall = object
    executable: string
    args: seq[string]

var captured: seq[CapturedCall]
var fakeLocation = "x:100 y:200 screen:0 window:1"

proc capturingRunner(executable: string, args: seq[string]): ComputerControlRunResult =
  captured.add(CapturedCall(executable: executable, args: args))
  # Never launch a real binary; synthesize minimal success payloads.
  if executable == "xdotool" and args.len > 0 and args[0] == "getmouselocation":
    return ComputerControlRunResult(output: fakeLocation, exitCode: 0)
  if executable == "scrot":
    if args.len >= 1:
      let path = args[^1]
      try:
        writeFile(path, "PNG")
      except CatchableError:
        discard
    return ComputerControlRunResult(output: "", exitCode: 0)
  if executable == "tesseract":
    # args: imgPath, outBase [, "tsv"]
    if args.len >= 2:
      let outBase = args[1]
      if args.len >= 3 and args[2] == "tsv":
        writeFile(outBase & ".tsv",
          "level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n" &
          "5\t1\t1\t1\t1\t1\t10\t20\t30\t40\t99\tHello\n")
      else:
        writeFile(outBase & ".txt", "Hello screen")
    return ComputerControlRunResult(output: "", exitCode: 0)
  ComputerControlRunResult(output: "", exitCode: 0)

proc resetCapture() =
  captured = @[]
  setComputerControlRunner(capturingRunner)

proc assertNoShell(calls: seq[CapturedCall]) =
  for c in calls:
    check c.executable != "/bin/sh"
    check c.executable != "sh"
    check c.executable != "/bin/bash"
    check c.executable != "bash"
    for a in c.args:
      check a != "/bin/sh"
      check a != "-c"

proc quietConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false

suite "Adversarial computer_control (L3)":
  setup:
    resetCapture()
    stealthMode = false

  teardown:
    resetComputerControlRunner()
    stealthMode = true

  test "1. keyboard_type preserves metacharacters as one intact argv text":
    let payloads = @[
      "; rm -rf /",
      "$(id)",
      "`id`",
      "| cat /etc/passwd",
      "line1\nline2",
      "he said \"hi\" and 'bye'"
    ]
    for text in payloads:
      resetCapture()
      let outp = waitFor keyboard_type(text)
      check outp == "Text typed successfully."
      check captured.len == 1
      check captured[0].executable == "xdotool"
      check captured[0].args == buildKeyboardTypeArgv(text)
      check captured[0].args[^1] == text
      assertNoShell(captured)

  test "2. keyboard_key passes compound key tokens intact":
    for key in ["Return;xdotool type pwned", "ctrl+c && echo"]:
      resetCapture()
      let outp = keyboard_key(key)
      check outp == "Key pressed: " & key
      check captured.len == 1
      check captured[0].executable == "xdotool"
      check captured[0].args == buildKeyboardKeyArgv(key)
      check captured[0].args[^1] == key
      assertNoShell(captured)

  test "3. window_focus keeps name with spaces and metacharacters intact":
    let name = "Foo; rm -rf / && `id` $(whoami) | bar"
    let outp = window_focus(name)
    check "brought to foreground" in outp
    check captured.len == 1
    check captured[0].executable == "xdotool"
    check captured[0].args == buildWindowFocusArgv(name)
    check "Foo; rm -rf / && `id` $(whoami) | bar" in captured[0].args
    assertNoShell(captured)

  test "4. take_screenshot refuses bad paths before launch; valid path uses scrot argv":
    resetCapture()
    check "Path traversal" in take_screenshot("../escape.png")
    check captured.len == 0

    resetCapture()
    check "protected system" in take_screenshot("/etc/x.png")
    check captured.len == 0

    resetCapture()
    check "must end with" in take_screenshot(getVisionTempDir() / "not_an_image.sh")
    check captured.len == 0

    let valid = getVisionTempDir() / "nimagent_l3_valid.png"
    resetCapture()
    let outp = take_screenshot(valid)
    check outp == valid
    check captured.len == 1
    check captured[0].executable == "scrot"
    check captured[0].args == buildScrotArgv(valid)
    check captured[0].args[^1].startsWith(getVisionTempDir())
    assertNoShell(captured)
    if fileExists(valid):
      removeFile(valid)

  test "5. mouse_scroll clamps amount and never emits negative argv values":
    for amount in [-100, 0, 3, 50, 999]:
      resetCapture()
      let expected = clampScrollAmount(amount)
      let outp = mouse_scroll("down", amount)
      check "Scroll down performed" in outp
      check captured.len == 1
      check captured[0].executable == "xdotool"
      check captured[0].args == buildScrollArgv("5", amount)
      check captured[0].args.len == expected * 2
      for a in captured[0].args:
        if a != "click":
          check parseInt(a) > 0
      assertNoShell(captured)

  test "6. enable_stealth refuses without confirmation and applies after approval":
    let tool = enable_stealthTool()
    check tool.securityLevel == secStandard
    check tpRequiresConfirmation in tool.permissions

    stealthMode = false
    var approvals = 0
    var approve = false
    let agent = newAgent(tools = [tool], config = quietConfig(),
      confirmationHandler = proc(a: Agent, name: string, args: JsonNode,
                                 reason: string): Future[bool] {.async.} =
        discard a
        discard name
        discard args
        discard reason
        inc approvals
        return approve)
    let request = ToolCall(id: "stealth1", name: "enable_stealth",
      arguments: """{"enabled":true}""")
    let denied = waitFor agent.dispatchToolCall(request, "stealth1", "run_denied")
    check denied.state == asDenied
    check stealthMode == false
    check approvals == 1

    approve = true
    let allowed = waitFor agent.dispatchToolCall(request, "stealth1", "run_allowed")
    check allowed.rawOutput == "Stochastic stealth mode set to: true"
    check stealthMode == true
    check approvals == 2

  test "7. source contains no execCmd (shell surface removed)":
    let srcPath = currentSourcePath().parentDir.parentDir /
      "src" / "nimagent" / "tools" / "builtin" / "computer_control.nim"
    let src = readFile(srcPath)
    check "execCmd" notin src
    check "execCmdEx" notin src
    check "quoteShell" notin src
