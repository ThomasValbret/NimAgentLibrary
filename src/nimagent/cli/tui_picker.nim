## Idle settings picker. It can only select a row. The existing typed editor
## handles the value, the permission check and the receipt after TTY restoration.
import std/[strutils, terminal]
from std/unicode import runeLen, toLower, validateUtf8
import ../utils/platform
import ../controls/declarations
import ./[terminal_style, tool_preview]

const
  UseMenu* = -2
  Cancel = -1
  Previous = 256
  Next = 257

proc matchesSetting*(item: SettingInfo, query: string):bool =
  proc fold(s:string):string =
    if validateUtf8(s) != -1: return ""
    toLower(s).multiReplace(("è","e"),("é","e"),("ê","e"),("à","a"),("î","i"),("ô","o"))
  fold(query.strip(chars={'/'})) in fold(item.id & " " & item.label)

when NimAgentPlatformPosix:
  import std/posix
  import posix/termios
  proc key():int =
    proc one(timeout:cint):int =
      var fd = TPollfd(fd:STDIN_FILENO, events:POLLIN)
      var c: char
      if poll(addr fd,1,timeout) > 0 and posix.read(fd.fd,addr c,1) == 1: return ord(c)
      Cancel
    result = one(-1)
    if result == 27 and one(70) in [ord('['),ord('O')]:
      case one(70)
      of ord('A'): result = Previous
      of ord('B'): result = Next
      else: discard
elif NimAgentPlatformWindows:
  proc consoleChar():cint {.importc:"_getch",header:"<conio.h>".}
  proc key():int =
    result = consoleChar()
    if result in [0,224]:
      case consoleChar()
      of 72: result = Previous
      of 80: result = Next
      else: result = 0

proc lineText(text:string, width:int):string =
  let clean = printableOutput(text).replace('\n',' ').replace('\t',' ')
  # Count UTF-8 bytes conservatively, including wide glyphs. Do not wrap a row.
  if clean.len <= width: return clean
  var cut = width-3
  while cut > 0 and (ord(clean[cut]) and 0xc0) == 0x80: dec cut
  clean[0..<cut] & "…"

proc liveSetting*(theme:VisualTheme, items:seq[SettingInfo], filter: var string):int =
  when not (NimAgentPlatformPosix or NimAgentPlatformWindows):
    return UseMenu
  else:
    let rows = min(min(8,max(3,items.len)),terminalHeight()-6)
    if not stdin.isatty or rows < 3 or terminalWidth() < 60: return UseMenu
    when NimAgentPlatformPosix:
      var saved: Termios
      if tcGetAttr(STDIN_FILENO,addr saved) != 0: return UseMenu
      var raw = saved
      raw.c_lflag = raw.c_lflag and not (ICANON or ECHO or ISIG or IEXTEN)
      raw.c_cc[VMIN] = char(1)
      raw.c_cc[VTIME] = char(0)
      if tcSetAttr(STDIN_FILENO,TCSANOW,addr raw) != 0: return UseMenu
      defer:
        if tcSetAttr(STDIN_FILENO,TCSANOW,addr saved) != 0:
          raise newException(IOError,"Cannot restore terminal input")
    var cursor = 0
    var drawn = false
    let rewind = "\r\e[" & $(rows+2) & "A"
    defer:
      if drawn: stdout.write(rewind & "\e[J")
      stdout.flushFile()
    while true:
      let width = min(92,terminalWidth()-2)
      if width < 58 or terminalHeight() < rows+4: return UseMenu
      var visible: seq[int]
      for i,item in items:
        if item.matchesSetting(filter): visible.add(i)
      let count = visible.len
      cursor = clamp(cursor,0,max(0,count-1))
      let first = max(0,cursor-rows+1)
      template ink(kind:Ink, text:string):string = theme.paint(kind,text,true)
      var frame = if drawn: rewind else: ""
      frame.add("\e[2K" & ink(inkGold, "╭─ RÉGLAGES") & "   " & ink(inkQuiet,
        "↑ ↓  choisir   Entrée  ouvrir   Échap  retour") & "\n")
      for offset in 0..<rows:
        let k = first+offset
        frame.add("\e[2K" & ink(inkQuiet,"│ "))
        if k < count:
          let item = items[visible[k]]
          let name = lineText(item.label, min(32,width-24))
          let label = " " & lineText(name & repeat(' ',max(2,30-runeLen(name))) & "/" & item.id,width-7) & " "
          if cursor == k: frame.add(ink(inkGold,"▸ ") & ink(inkMark,label))
          else: frame.add("  " & label)
        elif k == 0: frame.add("  Aucun réglage à ce niveau.")
        frame.add("\n")
      frame.add("\e[2K" & ink(inkQuiet,"│ ") & ink(inkBlue,
        if count == 0: "Ctrl-U  Effacer le filtre"
        else: lineText("  Valeur actuelle   " & items[visible[cursor]].value, width-4)) & "\n")
      frame.add("\e[2K" & ink(inkGold,"╰─ Filtrer ") & ink(inkQuiet,"[" & $count & "]  ") & lineText(filter,width-23))
      stdout.write(frame)
      stdout.flushFile()
      drawn = true
      let code = key()
      case code
      of Cancel,3,4,27: return Cancel
      of Previous,16:
        if count > 0: cursor = (cursor+count-1) mod count
      of Next,9,14:
        if count > 0: cursor = (cursor+1) mod count
      of 10,13:
        if count > 0: return visible[cursor]
      of 8,127:
        if filter.len > 0:
          var i = filter.high
          while i > 0 and (ord(filter[i]) and 0xc0) == 0x80: dec i
          filter.setLen(i)
          cursor = 0
      of 21:
        filter.setLen(0)
        cursor = 0
      of 32..126,128..255:
        if filter.len < 120:
          filter.add(char(code))
          cursor = 0
      else: discard
