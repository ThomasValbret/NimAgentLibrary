## Optional PCRE dependency. A single anchored capture between escaped literals.
import std/re
import ../normalization

proc regexEnvelopeRule*(id, version, opening, closing: string, tool = ""): NormalizationRule =
  let pattern = re("(?s)\\A" & escapeRe(opening) & "(.*)" & escapeRe(closing) & "\\z")
  envelopeRule(id,version,opening,closing,tool,proc(input: string): string =
    var captures: array[1,string]
    if input.match(pattern,captures): captures[0] else: "")
