## Small pixel illustrations inspired by the library's crowned lynx.
## Shared by the two native renderers and the fleet console. No file or font lookup.
import std/strutils

type PixelArt* = seq[string]

const
  Night* = 0x151d2b
  Palette = [
    ('.', Night), ('n', 0x101722), ('v', 0x242c43), ('b', 0x3a4161),
    ('m', 0x565578), ('p', 0x83707b), ('s', 0xb08974), ('o', 0xd6a571),
    ('a', 0xeabd7d), ('y', 0xf0ca86), ('l', 0xffe1a1), ('*', 0xfff1cf),
    ('i', 0x2d3a53), ('h', 0x505c88), ('g', 0x7c86a5), ('u', 0xa7b2ce),
    ('f', 0xe8dabe), ('t', 0x222e43), ('e', 0xd9994b), ('r', 0x995136),
    ('w', 0xeab784), ('c', 0xffebc7), ('k', 0x272338), ('j', 0x9094dd)]
  Crest* = @[
    "..........................",
    "............yy............",
    "........y...yy...y........",
    "........yy.yyyy.yy........",
    "...n....yyyyyyyyyy....n...",
    "...nn....eeeeeeee....nn...",
    "...nwnn..yyyyyyyy..nnwn...",
    "...nweenn........nneewn...",
    "...nweereeeeeeeeeereewn...",
    "...neeekreeeeeeeerkeeen...",
    "...neerreeereereeerreen...",
    "....rerweeerreeseewrer....",
    "....eewwwweeeeeewwwwee....",
    "...eewwkkwweeeewwkkwwee...",
    "..wwwck**kwweewwk**kcwww..",
    "....wckkkkwwwwwwkkkkcw....",
    "..wwccckkccckkccckkcccww..",
    "...rwwcccccckkccccccwwr...",
    "....rrwcccckcckccccwrr....",
    "......rrwccccccccwrr......",
    ".....jjhrrwwwwwwrrhjj.....",
    "....hjhhjjhhhhhhjjhhjh....",
    "...ihhhhhhjyyyyjhhhhhhi...",
    "...yyyyhhhyelleyhhhyyyy...",
    "..iihhhyyyyeeeeyyyyhhhii..",
    "..iiiiihhhiyyyyihhhiiiii.."]
  VistaWidth* = 156
  VistaHeight* = 36

proc rgb*(code: char): int =
  for (symbol, color) in Palette:
    if code == symbol: return color
  raise newException(ValueError, "Unknown illustration color")

func landscape(): PixelArt =
  const sky = "....vvvvvvbbbbmmmmppppsssoooaaayyyyy"
  for y in 0..<VistaHeight: result.add(repeat('.', VistaWidth))
  # A stepped twilight gradient opens from the solid title bar on the left.
  for x in 0..<VistaWidth:
    for y in 0..<VistaHeight:
      let edge = max(0, 76 - x)
      let k = clamp(y + 4 - edge * edge div 100, 0, sky.high)
      result[y][x] = sky[k]
      let dx = x - 103
      let dy = y - 16
      if dx*dx + dy*dy <= 86:
        result[y][x] = if y < 16: 'l' else: 'y'
  for (x,y) in [(7,13),(15,29),(26,4),(30,17),(39,10),(49,19),(53,5),
                (67,7),(76,11),(88,3),(93,9),(116,5),(132,2),(149,5)]:
    result[y][x] = if x mod 3 == 0: 'u' else: 'l'
    if x in [30,67,116]:
      result[y-1][x] = 'g'
      result[y+1][x] = 'g'
      result[y][x-1] = 'u'
      result[y][x+1] = 'u'
      result[y][x] = '*'
  for (x,y,w,c) in [(48,15,12,'m'), (57,14,7,'m'), (70,20,18,'o'),
      (89,18,11,'a'),(97,21,19,'a'), (107,16,10,'y'), (113,15,13,'o'),
      (134,10,12,'p'), (142,9,8,'p')]:
    for j in x..<x+w: result[y][j] = c
  # Each summit has a sunlit face, a shaded face and an irregular snow line.
  for (peak,top,lit,shade,snow) in [(92,22,'s','p',0),(113,19,'o','s',0),
      (74,14,'o','m',3),(146,12,'h','p',2),(50,19,'m','b',0),
      (124,10,'p','b',6),(62,8,'g','h',6),(81,20,'g','h',2),
      (139,16,'h','i',3),(43,23,'b','i',0)]:
    for y in top..<VistaHeight:
      let height = y-top
      let shift = (height*7 + peak) mod 5 div 2
      let radius = (height*5 div 4) + shift
      for x in max(0,peak-radius)..min(VistaWidth-1,peak+radius):
        let face = (x > peak + height div 4 - shift) == (peak < 103)
        let cap = snow > 0 and height < snow - (x*7 + peak) mod 4 + abs(x-peak) div 3
        result[y][x] = if cap: (if face: 'f' else: 'u')
                       elif face: lit else: shade
  for x in 0..<VistaWidth:
    let valley = max(0, 17-abs(x-99) div 2)
    let ridge = 22 + valley div 2 + abs(x mod 26 - 13) div 3 + max(0,62-x) div 3
    for y in ridge..<VistaHeight: result[y][x] = 'i'
    let ground = 27 + valley div 2 + abs(x mod 40 - 20) div 4 + max(0,50-x) div 3
    for y in ground..<VistaHeight: result[y][x] = 't'
  for x in 23..<VistaWidth:
    let base = 30 + min(6, max(0,27-abs(x-94)) div 4) + max(0,53-x) div 5
    for y in base..<VistaHeight: result[y][x] = 'n'
    if x mod 3 == 0 and base < 36:
      let size = 2 + (x*7 mod 5) + (if x in [42,51,126,150]: 5 else: 0)
      for j in 0..size:
        let w = min(3, (j+1) div 3) - ord(j mod 3 == 0 and j > 0)
        for i in max(0,x-w)..min(VistaWidth-1,x+w):
          result[base-size+j][i] = 'n'

const Vista* = landscape()

proc packedRgb*(art: PixelArt, bgr = false): string =
  ## Top-down RGB24 for GTK, DWORD-aligned BGR24 for Win32.
  let stride = (art[0].len * 3 + 3) and not 3
  result = newString(art.len * stride)
  for y,row in art:
    for x,symbol in row:
      let color = rgb(symbol)
      for i in 0..2:
        let offset = (if bgr: i else: 2-i) * 8
        result[y*stride+x*3+i] = char((color shr offset) and 255)

proc inlineSvg*(art: PixelArt): string {.compileTime.} =
  ## Only fixed, repository-owned drawings enter the HTML template.
  result = "<svg aria-hidden=\"true\" shape-rendering=\"crispEdges\" viewBox=\"0 0 " &
    $art[0].len & " " & $art.len & "\" xmlns=\"http://www.w3.org/2000/svg\">"
  for (symbol,color) in Palette:
    var path: string
    for y, row in art:
      var i = 0
      while i < row.len:
        let start = i
        inc i
        while i < row.len and row[i] == row[start]: inc i
        if row[start] == symbol:
          path.add("M" & $start & " " & $y & "h" & $(i-start) & "v1H" & $start & "z")
    if path.len > 0: result.add("<path fill=\"#" & toHex(color,6) & "\" d=\"" & path & "\"/>")
  result.add("</svg>")

static:
  for row in Crest:
    doAssert row.len == Crest.len
    for color in row: discard rgb(color)
  for row in Vista:
    doAssert row.len == VistaWidth
    for color in row: discard rgb(color)

# 9 × 9 strokes for conversation, pulse, layers, ledger, adjustments, folder and terminal.
const TabSymbols* = [
  [254,257,257,341,257,257,126,12,4],
  [0,32,32,40,427,80,64,64,0],
  [16,108,387,108,273,198,313,198,56],
  [126,130,258,314,258,378,258,314,254],
  [0,64,511,64,0,8,511,8,0],
  [0,14,18,510,258,258,258,254,0],
  [0,0,2,4,8,4,482,0,0]]

import ../cli/terminal_style

type Tone* = enum
  bg, panel, well, control, edge, fg, note, accent, onAccent, tint, active, muted, accent2, good, danger
const Tones* = [
  [0x192230,0x202b3b,0x101722,0x263345,0x425169,0xf1e7d6,0xc1ccdc,0xedc47e,0x161d2a,0x40486f,0x3a4161,0x929eb3,0xb7bafa,0x95d3bd,0xffac98],
  [0x16182b,0x21243b,0x111222,0x2a2e4a,0x505678,0xf1edff,0xc8caeb,0xbfc4ff,0x1b1935,0x45478a,0x403e76,0x989eca,0x8ddbef,0x91e1da,0xffb495],
  [0xe8e3d8,0xfffbf2,0xf6f1e7,0xfaf6ee,0xb6b0a7,0x252c3b,0x465468,0x414977,0xfffbf2,0xd9d8ec,0xd7d8ec,0x686e7c,0x855509,0x176553,0x992d21]]

func tone*(theme: VisualTheme, key: Tone): int =
  Tones[ord(theme)][ord(key)]

func webColor*(color: int): string = "#" & toHex(color,6)

func symbolSvg*(index:int):string {.compileTime.} =
  var path = ""
  for y,bits in TabSymbols[index]:
    for x in 0..8:
      if (bits and (1 shl x)) != 0:
        path.add("M" & $x & " " & $y & "h1v1h-1z")
  "<svg class=\"symbol\" aria-hidden=\"true\" viewBox=\"0 0 9 9\" fill=\"currentColor\">" &
    "<path d=\"" & path & "\"/></svg>"

func themeCss*():string {.compileTime.} =
  for theme in VisualTheme:
    result.add(if theme == vtDune: ":root{" else: ":root[data-theme=" & $theme & "]{")
    for key in Tone:
      result.add("--" & $key & ":" & webColor(theme.tone(key)) & ";")
    result.add("}\n")
