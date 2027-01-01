## Small Win32/WebView2 host. The SDK and all model calls stay in Nim.
import std/os
{.compile: "webview_host.c".}
{.passL: "-luser32 -lcomdlg32 -lole32 -luuid -lcredui".}
proc initialize(): cint {.importc: "na_init", cdecl.}
proc message(text: WideCString) {.importc: "na_message", cdecl.}
proc file(buf: WideCString, size: cint): cint {.importc: "na_file", cdecl.}
proc token(label, buf: WideCString, size: cint): cint {.importc: "na_password", cdecl.}
proc open(url, script, cache: WideCString): cint {.importc: "na_open", cdecl.}
proc pump(): cint {.importc: "na_pump", cdecl.}

proc init*() =
  if initialize() == 0: raise newException(IOError, "Win32")
proc alert*(text: string) = message(newWideCString(text))
proc selectFile*(): string =
  let buf = newWideCString(32768)
  if file(buf,32768) != 0: result = $buf
proc password*(label: string): string =
  var buf = newWideCString(257)
  defer:
    for i in 0..256: buf[i] = Utf16Char(0)
  if token(newWideCString(label),buf,257) != 0: result = $buf
proc openView*(url, script: string) =
  let cache = getCacheDir() / "NimAgent" / "Desktop"
  createDir(cache)
  if open(newWideCString(url),newWideCString(script),newWideCString(cache)) == 0:
    raise newException(IOError, "WebView2")
proc processEvents*(): bool = pump() != 0
