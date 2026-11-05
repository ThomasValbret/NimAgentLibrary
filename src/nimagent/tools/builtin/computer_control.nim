## Computer Control Tools (Linux X11 Desktop Automation)
## Wraps `xdotool`, `scrot`, and `tesseract` with proper shell escaping,
## non-blocking async delays, path validation, and explicit tool permissions.

import ../../tools/registry
import ../../tools/permissions
import ../../core/security
import ../../utils/async_compat
import std/[osproc, os, strutils, random]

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

randomize()

var stealthMode* = true ## When enabled, adds human-like stochastic trajectories and pauses

proc sleepHumanAsync(minMs: int = 20, maxMs: int = 150): Future[void] {.async.} =
  if stealthMode and maxMs > minMs:
    await sleepAsync(rand(maxMs - minMs) + minMs)

proc humanMouseMoveAsync(endX, endY: int): Future[void] {.async.} =
  discard requireBinary("xdotool")
  if not stealthMode:
    discard execCmdEx("xdotool mousemove " & $endX & " " & $endY)
    return

  let (outp, code) = execCmdEx("xdotool getmouselocation")
  var startX = endX
  var startY = endY
  if code == 0:
    let parts = outp.split(" ")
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
    discard execCmdEx("xdotool mousemove " & $currX & " " & $currY)
    await sleepHumanAsync(2, 12)

llmTool "Enable or disable the stochastic stealth mode for mouse/keyboard actions.":
  proc enable_stealth*(enabled: bool): string =
    stealthMode = enabled
    return "Stochastic stealth mode set to: " & $enabled

llmTool("Click at an exact screen position (X, Y) with a human-like trajectory if stealth is enabled.", secStandard, defaultShellPermissions()):
  proc mouse_click*(x: int, y: int, button: string = "left"): Future[string] {.async.} =
    discard requireBinary("xdotool")
    await humanMouseMoveAsync(x, y)
    await sleepHumanAsync(100, 400)

    let btnCode =
      if button == "right": "3"
      elif button == "middle": "2"
      else: "1"
    let (outp, code) = execCmdEx("xdotool click " & btnCode)
    if code == 0:
      return "Successfully clicked at coordinates (" & $x & ", " & $y & ")."
    return "Click error: " & outp

llmTool("Type keyboard text safely with optional Return key press.", secStandard, defaultShellPermissions()):
  proc keyboard_type*(text: string, enter: bool = false): Future[string] {.async.} =
    discard requireBinary("xdotool")
    if not stealthMode:
      let (outp, code) = execCmdEx("xdotool type --delay 10 -- " & quoteShell(text))
      if code != 0:
        return "Typing error: " & outp
      if enter:
        discard execCmdEx("xdotool key Return")
    else:
      for c in text:
        discard execCmdEx("xdotool type -- " & quoteShell($c))
        if rand(1 .. 10) == 1:
          await sleepHumanAsync(150, 300)
        else:
          await sleepHumanAsync(40, 110)
      if enter:
        await sleepHumanAsync(200, 600)
        discard execCmdEx("xdotool key Return")
    return "Text typed successfully."

proc buildKeyboardKeyCommand*(key: string): string =
  ## Builds a shell-safe `xdotool key` command string using `quoteShell`.
  "xdotool key -- " & quoteShell(key)

llmTool("Press a special key or shortcut (e.g. Return, Escape, Tab, ctrl+c, Page_Down).", secStandard, defaultShellPermissions()):
  proc keyboard_key*(key: string): string =
    discard requireBinary("xdotool")
    let cmd = buildKeyboardKeyCommand(key)
    let (outp, code) = execCmdEx(cmd)
    if code == 0:
      return "Key pressed: " & key
    return "Typing error: " & outp

llmTool("Take a full screenshot and save it to a validated image path.", secStandard, {tpRequiresConfirmation, tpNoNetwork}):
  proc take_screenshot*(savePath: string = getVisionTempDir() / "nimagent_vision.png"): string =
    let (ok, errMsg) = validateScreenshotSavePath(savePath)
    if not ok:
      return "Error: " & errMsg
    discard requireBinary("scrot")
    let cmd = "scrot -z -o " & quoteShell(savePath)
    let (outp, code) = execCmdEx(cmd)
    if code == 0:
      return savePath
    return "Screenshot error: Is scrot installed? (" & outp & ")"

llmTool("Scroll the screen up or down.", secStandard, defaultShellPermissions()):
  proc mouse_scroll*(direction: string = "down", amount: int = 3): string =
    discard requireBinary("xdotool")
    let btn = if direction == "up": "4" else: "5"
    let safeAmount = max(1, min(amount, 50))
    var cmd = "xdotool "
    for _ in 1 .. safeAmount:
      cmd.add("click " & btn & " ")
    let (outp, code) = execCmdEx(cmd)
    if code == 0:
      return "Scroll " & direction & " performed."
    return "Scroll error: " & outp

llmTool "Return the current mouse coordinates (X, Y).":
  proc get_mouse_position*(): string =
    discard requireBinary("xdotool")
    let (outp, code) = execCmdEx("xdotool getmouselocation")
    if code == 0:
      return outp.strip()
    return "Position error: " & outp

llmTool("Click, hold, move the mouse to (endX, endY) and release.", secStandard, defaultShellPermissions()):
  proc mouse_drag*(startX: int, startY: int, endX: int, endY: int): Future[string] {.async.} =
    await humanMouseMoveAsync(startX, startY)
    await sleepHumanAsync(100, 300)

    discard execCmdEx("xdotool mousedown 1")
    await sleepHumanAsync(50, 150)

    await humanMouseMoveAsync(endX, endY)
    await sleepHumanAsync(100, 300)

    discard execCmdEx("xdotool mouseup 1")
    return "Drag from (" & $startX & "," & $startY & ") to (" & $endX & "," & $endY & ")."

llmTool("Find a window by name and bring it to the foreground.", secStandard, defaultShellPermissions()):
  proc window_focus*(windowName: string): string =
    discard requireBinary("xdotool")
    let cmd = "xdotool search --name " & quoteShell(windowName) & " windowactivate"
    let (outp, code) = execCmdEx(cmd)
    if code == 0:
      return "Window " & windowName & " brought to foreground."
    return "Unable to find or activate window " & windowName & ": " & outp

llmTool("Find a specific word or text on screen via OCR and click it.", secStandard, defaultShellPermissions()):
  proc click_text_on_screen*(textToFind: string): Future[string] {.async.} =
    discard requireBinary("scrot")
    discard requireBinary("tesseract")
    let imgPath = getVisionTempDir() / "nimagent_ocr_click.png"
    discard execCmdEx("scrot -z -o " & quoteShell(imgPath))

    let tempOut = getVisionTempDir() / "ocr_click"
    let cmd = "tesseract " & quoteShell(imgPath) & " " & quoteShell(tempOut) & " tsv"
    let (outp, exitCode) = execCmdEx(cmd)
    if exitCode != 0:
      return "OCR error while searching screen text: " & outp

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
      discard execCmdEx("xdotool click 1")
      return "Text '" & textToFind & "' found and clicked at (" & $centerX & ", " & $centerY & ")."
    else:
      return "Text '" & textToFind & "' was not found on screen."

llmTool("Extract and return all visible text on screen via OCR.", secStandard, {tpRequiresConfirmation, tpNoNetwork, tpReadOnly}):
  proc scrape_screen_text*(): string =
    discard requireBinary("scrot")
    discard requireBinary("tesseract")
    let imgPath = getVisionTempDir() / "nimagent_ocr_scrape.png"
    discard execCmdEx("scrot -z -o " & quoteShell(imgPath))

    let tempOut = getVisionTempDir() / "ocr_scrape"
    let cmd = "tesseract " & quoteShell(imgPath) & " " & quoteShell(tempOut)
    let (outp, _) = execCmdEx(cmd)

    let txtFile = tempOut & ".txt"
    if fileExists(txtFile):
      result = readFile(txtFile).strip()
      removeFile(txtFile)
      if result == "":
        result = "No text detected on screen."
    else:
      result = "OCR error during scraping: " & outp
