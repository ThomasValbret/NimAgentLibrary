## Presentation only. No theme ever changes a control policy or a provider.
import std/[os, strutils, terminal]

type
  VisualTheme* = enum
    vtDune = "dune", vtIndigo = "indigo", vtPaper = "papier"
  Ink* = enum
    inkGold, inkBlue, inkQuiet, inkOk, inkWarn, inkMark

const
  ThemePreference* = "appearance.theme"
  ThemeNames* = ["dune", "indigo", "papier"]
  ThemeLabels* = ["Dune", "Indigo", "Papier"]

proc visualTheme*(name = ""): VisualTheme =
  let key = if name.len == 0: getEnv("NIMAGENT_THEME") else: name
  parseEnum[VisualTheme](key.toLowerAscii, vtDune)

proc supportsPaint*(): bool =
  stdout.isatty() and not existsEnv("NO_COLOR") and getEnv("TERM") notin ["", "dumb"]

proc paint*(theme: VisualTheme, ink: Ink, text: string, enabled: bool): string =
  ## Callers sanitize variable text before styling. Never pass terminal escapes
  ## through a tool result, the embedded port, a secret prompt or a journal.
  if not enabled: return text
  const rich = [
    ["1;38;5;222", "1;38;5;147", "38;5;146", "38;5;115", "1;38;5;210", "1;38;5;235;48;5;222"],
    ["1;38;5;189", "1;38;5;117", "38;5;146", "38;5;122", "1;38;5;215", "1;38;5;234;48;5;147"],
    ["1;38;5;130", "1;38;5;61", "38;5;66", "38;5;29", "1;38;5;124", "1;38;5;231;48;5;60"]]
  const basic = [
    ["1;33", "1;36", "39", "1;32", "1;31", "30;43"],
    ["1;35", "1;36", "39", "1;32", "1;33", "30;46"],
    ["33", "34", "39", "32", "31", "37;44"]]
  let palette = if "256color" in getEnv("TERM") or getEnv("COLORTERM").len > 0: rich else: basic
  "\e[" & palette[ord(theme)][ord(ink)] & "m" & text & "\e[0m"
