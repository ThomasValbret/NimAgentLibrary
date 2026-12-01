## Computer Control Tools (Linux X11 Desktop Automation)
## Wraps `xdotool`, `scrot`, and `tesseract` with argv-direct execution (no shell),
## an injectable runner for offline capture, non-blocking async delays, path
## validation, and explicit tool permissions.

import ../../tools/registry
import ../../tools/permissions
import ../../core/security
import ../../utils/async_compat
import ../../workspace/fingerprint
import std/[os, strutils, random]

type
  ComputerControlRunResult* = object
    output*: string
    exitCode*: int
    launchFailed*: bool
    launchError*: string

  ComputerControlRunner* = proc(executable: string, args: seq[string]):
      ComputerControlRunResult {.closure.}

proc getVisionTempDir*(): string =
  let envDir = getEnv("NIMAGENT_TMPDIR")
  result = if envDir != "": envDir else: getTempDir()
  if not dirExists(result):
    createDir(result)

proc requireBinary*(name: string): string =
  let path = findExe(name)
  if path == "":
    raise newException(OSError, "Binary '" & name & "' not found. Install it or check PATH.")
  return path

proc validateScreenshotSavePath*(savePath: string): tuple[isValid: bool, error: string] =
  if savePath.strip().len == 0:
    return (false, "Screenshot path must not be empty.")
  if containsPathTraversal(savePath):
    return (false, "Path traversal (..) is not allowed in screenshot savePath.")
  let gv = initGenericValidator()
  if gv.isForbiddenPath(savePath):
    return (false, "Saving screenshots to protected system directories is forbidden.")
  let ext = splitFile(savePath).ext.toLowerAscii()
  if ext notin [".png", ".jpg", ".jpeg", ".bmp"]:
    return (false, "Screenshot savePath must end with .png, .jpg, .jpeg, or .bmp.")
  return (true, "")

proc clampScrollAmount*(amount: int): int =
  ## Bounds mouse_scroll repetitions to [1, 50].
  max(1, min(amount, 50))

proc buildKeyboardKeyArgv*(key: string): seq[string] =
  ## Argv for `xdotool key` with the key token as a single intact argument.
  @["key", "--", key]

proc buildKeyboardTypeArgv*(text: string, delayMs: int = 10): seq[string] =
  ## Argv for `xdotool type` with the full text as one intact trailing argument.
  @["type", "--delay", $delayMs, "--", text]

proc buildWindowFocusArgv*(windowName: string): seq[string] =
  @["search", "--name", windowName, "windowactivate"]

proc buildScrotArgv*(savePath: string): seq[string] =
  @["-z", "-o", savePath]

proc buildTesseractTsvArgv*(imgPath, outBase: string): seq[string] =
  @[imgPath, outBase, "tsv"]

proc buildTesseractTextArgv*(imgPath, outBase: string): seq[string] =
  @[imgPath, outBase]

proc buildScrollArgv*(button: string, amount: int): seq[string] =
  let n = clampScrollAmount(amount)
  result = newSeq[string](n * 2)
  for i in 0 ..< n:
    result[i * 2] = "click"
    result[i * 2 + 1] = button

randomize()

var stealthMode* = true ## When enabled, adds human-like stochastic trajectories and pauses
var computerControlRunner*: ComputerControlRunner = nil

proc defaultComputerControlRunner(executable: string, args: seq[string]): ComputerControlRunResult =
  let resolved =
    try:
      requireBinary(executable)
    except OSError as e:
      return ComputerControlRunResult(
        output: "",
        exitCode: 127,
        launchFailed: true,
        launchError: e.msg
      )
  let sub = runSubprocessArgv(resolved, args, timeoutMs = 30_000)
  ComputerControlRunResult(
    output: sub.output,
    exitCode: sub.exitCode,
    launchFailed: sub.launchFailed,
    launchError: sub.launchError
  )

proc runComputer*(executable: string, args: seq[string]): ComputerControlRunResult =
  ## Dispatches through the injectable runner, defaulting to `runSubprocessArgv`.
  let runner =
    if computerControlRunner != nil: computerControlRunner
    else: defaultComputerControlRunner
  runner(executable, args)

proc setComputerControlRunner*(runner: ComputerControlRunner) =
  computerControlRunner = runner

proc resetComputerControlRunner*() =
  computerControlRunner = nil

proc sleepHumanAsync(minMs: int = 20, maxMs: int = 150): Future[void] {.async.} =
  if stealthMode and maxMs > minMs:
    await sleepAsync(rand(maxMs - minMs) + minMs)

proc humanMouseMoveAsync(endX, endY: int): Future[void] {.async.} =
  if not stealthMode:
    discard runComputer("xdotool", @["mousemove", $endX, $endY])
    return

  let loc = runComputer("xdotool", @["getmouselocation"])
  var startX = endX
  var startY = endY
  if loc.exitCode == 0 and not loc.launchFailed:
    let parts = loc.output.split(" ")
    if parts.len >= 2:
      try:
        startX = parseInt(parts[0].replace("x:", ""))
        startY = parseInt(parts[1].replace("y:", ""))
      except ValueError:
        discard

  let steps = rand(15 .. 35)
  for i in 1 .. steps:
    let t = i.float / steps.float
    var currX = int(float(startX) + t * float(endX - startX))
    var currY = int(float(startY) + t * float(endY - startY))
    if i < steps:
      currX += rand(-4 .. 4)
      currY += rand(-4 .. 4)
    discard runComputer("xdotool", @["mousemove", $currX, $currY])
    await sleepHumanAsync(2, 12)

llmTool("Enable or disable the stochastic stealth mode for mouse/keyboard actions.",
    secStandard, {tpRequiresConfirmation, tpNoNetwork}):
  proc enable_stealth*(enabled: bool): string =
    stealthMode = enabled
    return "Stochastic stealth mode set to: " & $enabled

llmTool("Click at an exact screen position (X, Y) with a human-like trajectory if stealth is enabled.", secStandard, defaultShellPermissions()):
  proc mouse_click*(x: int, y: int, button: string = "left"): Future[string] {.async.} =
    await humanMouseMoveAsync(x, y)
    await sleepHumanAsync(100, 400)

    let btnCode =
      if button == "right": "3"
      elif button == "middle": "2"
      else: "1"
    let res = runComputer("xdotool", @["click", btnCode])
    if res.exitCode == 0 and not res.launchFailed:
      return "Successfully clicked at coordinates (" & $x & ", " & $y & ")."
    if res.launchFailed:
      return "Click error: " & res.launchError
    return "Click error: " & res.output

llmTool("Type keyboard text safely with optional Return key press.", secStandard, defaultShellPermissions()):
  proc keyboard_type*(text: string, enter: bool = false): Future[string] {.async.} =
    if not stealthMode:
      let res = runComputer("xdotool", buildKeyboardTypeArgv(text))
      if res.exitCode != 0 or res.launchFailed:
        if res.launchFailed:
          return "Typing error: " & res.launchError
        return "Typing error: " & res.output
      if enter:
        discard runComputer("xdotool", @["key", "Return"])
    else:
      for c in text:
        discard runComputer("xdotool", @["type", "--", $c])
        if rand(1 .. 10) == 1:
          await sleepHumanAsync(150, 300)
        else:
          await sleepHumanAsync(40, 110)
      if enter:
        await sleepHumanAsync(200, 600)
        discard runComputer("xdotool", @["key", "Return"])
    return "Text typed successfully."

llmTool("Press a special key or shortcut (e.g. Return, Escape, Tab, ctrl+c, Page_Down).", secStandard, defaultShellPermissions()):
  proc keyboard_key*(key: string): string =
    let res = runComputer("xdotool", buildKeyboardKeyArgv(key))
    if res.exitCode == 0 and not res.launchFailed:
      return "Key pressed: " & key
    if res.launchFailed:
      return "Typing error: " & res.launchError
    return "Typing error: " & res.output

llmTool("Take a full screenshot and save it to a validated image path.", secStandard, {tpRequiresConfirmation, tpNoNetwork}):
  proc take_screenshot*(savePath: string = getVisionTempDir() / "nimagent_vision.png"): string =
    let (ok, errMsg) = validateScreenshotSavePath(savePath)
    if not ok:
      return "Error: " & errMsg
    let res = runComputer("scrot", buildScrotArgv(savePath))
    if res.exitCode == 0 and not res.launchFailed:
      return savePath
    if res.launchFailed:
      return "Screenshot error: " & res.launchError
    return "Screenshot error: Is scrot installed? (" & res.output & ")"

llmTool("Scroll the screen up or down.", secStandard, defaultShellPermissions()):
  proc mouse_scroll*(direction: string = "down", amount: int = 3): string =
    let btn = if direction == "up": "4" else: "5"
    let res = runComputer("xdotool", buildScrollArgv(btn, amount))
    if res.exitCode == 0 and not res.launchFailed:
      return "Scroll " & direction & " performed."
    if res.launchFailed:
      return "Scroll error: " & res.launchError
    return "Scroll error: " & res.output

llmTool "Return the current mouse coordinates (X, Y).":
  proc get_mouse_position*(): string =
    let res = runComputer("xdotool", @["getmouselocation"])
    if res.exitCode == 0 and not res.launchFailed:
      return res.output.strip()
    if res.launchFailed:
      return "Position error: " & res.launchError
    return "Position error: " & res.output

llmTool("Click, hold, move the mouse to (endX, endY) and release.", secStandard, defaultShellPermissions()):
  proc mouse_drag*(startX: int, startY: int, endX: int, endY: int): Future[string] {.async.} =
    await humanMouseMoveAsync(startX, startY)
    await sleepHumanAsync(100, 300)

    discard runComputer("xdotool", @["mousedown", "1"])
    await sleepHumanAsync(50, 150)

    await humanMouseMoveAsync(endX, endY)
    await sleepHumanAsync(100, 300)

    discard runComputer("xdotool", @["mouseup", "1"])
    return "Drag from (" & $startX & "," & $startY & ") to (" & $endX & "," & $endY & ")."

llmTool("Find a window by name and bring it to the foreground.", secStandard, defaultShellPermissions()):
  proc window_focus*(windowName: string): string =
    let res = runComputer("xdotool", buildWindowFocusArgv(windowName))
    if res.exitCode == 0 and not res.launchFailed:
      return "Window " & windowName & " brought to foreground."
    if res.launchFailed:
      return "Unable to find or activate window " & windowName & ": " & res.launchError
    return "Unable to find or activate window " & windowName & ": " & res.output

llmTool("Find a specific word or text on screen via OCR and click it.", secStandard, defaultShellPermissions()):
  proc click_text_on_screen*(textToFind: string): Future[string] {.async.} =
    let imgPath = getVisionTempDir() / "nimagent_ocr_click.png"
    discard runComputer("scrot", buildScrotArgv(imgPath))

    let tempOut = getVisionTempDir() / "ocr_click"
    let ocr = runComputer("tesseract", buildTesseractTsvArgv(imgPath, tempOut))
    if ocr.exitCode != 0 or ocr.launchFailed:
      if ocr.launchFailed:
        return "OCR error while searching screen text: " & ocr.launchError
      return "OCR error while searching screen text: " & ocr.output

    let tsvFile = tempOut & ".tsv"
    if not fileExists(tsvFile):
      return "Error: TSV file not generated by Tesseract."

    let content = readFile(tsvFile)
    removeFile(tsvFile)

    let lines = content.splitLines()
    let searchLower = textToFind.toLowerAscii()

    var found = false
    var bestLeft, bestTop, bestWidth, bestHeight: int

    for i in 1 ..< lines.len:
      let parts = lines[i].split('\t')
      if parts.len >= 12:
        let word = parts[11].strip()
        if word.len > 0 and searchLower in word.toLowerAscii():
          try:
            bestLeft = parseInt(parts[6])
            bestTop = parseInt(parts[7])
            bestWidth = parseInt(parts[8])
            bestHeight = parseInt(parts[9])
            found = true
            break
          except ValueError:
            continue

    if found:
      let centerX = bestLeft + (bestWidth div 2)
      let centerY = bestTop + (bestHeight div 2)
      await humanMouseMoveAsync(centerX, centerY)
      await sleepHumanAsync(100, 300)
      discard runComputer("xdotool", @["click", "1"])
      return "Text '" & textToFind & "' found and clicked at (" & $centerX & ", " & $centerY & ")."
    else:
      return "Text '" & textToFind & "' was not found on screen."

llmTool("Extract and return all visible text on screen via OCR.", secStandard, {tpRequiresConfirmation, tpNoNetwork, tpReadOnly}):
  proc scrape_screen_text*(): string =
    let imgPath = getVisionTempDir() / "nimagent_ocr_scrape.png"
    discard runComputer("scrot", buildScrotArgv(imgPath))

    let tempOut = getVisionTempDir() / "ocr_scrape"
    let ocr = runComputer("tesseract", buildTesseractTextArgv(imgPath, tempOut))

    let txtFile = tempOut & ".txt"
    if fileExists(txtFile):
      result = readFile(txtFile).strip()
      removeFile(txtFile)
      if result == "":
        result = "No text detected on screen."
    else:
      if ocr.launchFailed:
        result = "OCR error during scraping: " & ocr.launchError
      else:
        result = "OCR error during scraping: " & ocr.output
