## Calibrated token estimation contract (lot C2).
## Decision stability for budget/compaction — not exact provider billing tokens.
## Default estimator is content-class based and deliberately over-conservative.
## External tokenizers are host-injected only; never active by default; no network.

import std/strutils
import ../messages

type
  TokenEstimator* = object
    ## Injectable estimator used wherever `countTokens` / budget estimates run.
    id*: string ## Versioned estimator id (e.g. content-class-v1).
    estimateString*: proc(text: string): int {.closure.}
    ## Floor used only when converting a remaining-token clip into a char cap.
    ## Never used as a budget/compaction decision metric.
    charsPerTokenFloor*: int

const
  ContentClassEstimatorId* = "content-class-v1"
  LegacyCharDiv4EstimatorId* = "legacy-char-div4-v1"
  ExternalEstimatorIdPrefix* = "external:"

proc isReady*(est: TokenEstimator): bool =
  est.estimateString != nil and est.id.len > 0

proc estimateString*(est: TokenEstimator, text: string): int =
  if not est.isReady:
    raise newException(ValueError, "TokenEstimator requires id and estimateString")
  est.estimateString(text)

proc estimateMessage*(
  est: TokenEstimator,
  msg: Message,
  imageTokenEstimate: int = 765
): int =
  ## Message overhead mirrors the historical budget counters (fixed + toolCalls + images).
  result = 4 + (if msg.content.len == 0: 0 else: max(1, est.estimateString(msg.content)))
  for tc in msg.toolCalls:
    result += 6
    if tc.name.len > 0:
      result += max(1, est.estimateString(tc.name))
    if tc.arguments.len > 0:
      result += max(1, est.estimateString(tc.arguments))
  if msg.images.len > 0:
    result += msg.images.len * max(64, imageTokenEstimate)

proc clipCharCap*(est: TokenEstimator, remainingTokens: int): int =
  ## Truncation helper only: tokens → max UTF-8 bytes under a conservative floor.
  let floor = if est.charsPerTokenFloor > 0: est.charsPerTokenFloor else: 2
  max(0, remainingTokens) * floor

# ── Content-class default (over-conservative) ───────────────────────────────

proc isIdentStart(c: char): bool =
  c.isAlphaAscii or c == '_'

proc isIdentBody(c: char): bool =
  c.isAlphaNumeric or c == '_'

proc looksLikeIdentifier(run: string): bool =
  ## Underscore, digit, or internal uppercase after a lowercase → code-ish id.
  if run.len == 0:
    return false
  var seenLower = false
  for i, c in run:
    if c == '_' or c.isDigit:
      return true
    if c.isLowerAscii:
      seenLower = true
    elif c.isUpperAscii and seenLower and i > 0:
      return true
  false

proc estimateIdentifierRun(run: string): int =
  ## ~3 chars/token — still above len/4; denser code is segmented as identifiers.
  max(1, (run.len + 2) div 3)

proc estimateLiteralRun(run: string): int =
  ## Quoted/numeric literals at ~3 chars/token (JSON-heavy tool schemas).
  max(1, (run.len + 2) div 3)

proc estimateProseWord(run: string): int =
  ## ~3 chars/token per word (over-conservative vs typical English BPE / len/4).
  max(1, (run.len + 2) div 3)

proc estimatePunctPool(punctCount: int): int =
  ## Structural punctuation pooled across the string at ~3 chars/token.
  ## Per-glyph counting broke JSON tool schemas in previously valid 4096-token
  ## offline windows; pooling stays over-conservative vs len/4 without that cliff.
  if punctCount <= 0: 0 else: max(1, (punctCount + 2) div 3)

proc estimateContentClassTokens(text: string): int =
  if text.len == 0:
    return 0
  var total = 0
  var punctCount = 0
  var i = 0
  while i < text.len:
    let c = text[i]
    if c in {' ', '\t', '\n', '\r', '\f', '\v'}:
      inc i
      continue
    if c == '"' or c == '\'':
      let quote = c
      var j = i + 1
      while j < text.len:
        if text[j] == '\\' and j + 1 < text.len:
          j += 2
          continue
        if text[j] == quote:
          inc j
          break
        inc j
      total += estimateLiteralRun(text[i ..< j])
      i = j
      continue
    if c.isDigit:
      var j = i + 1
      while j < text.len and (text[j].isDigit or text[j] in {'.', '_', 'x', 'X', 'b', 'B', 'o', 'O', 'a'..'f', 'A'..'F'}):
        inc j
      total += estimateLiteralRun(text[i ..< j])
      i = j
      continue
    if isIdentStart(c):
      var j = i + 1
      while j < text.len and isIdentBody(text[j]):
        inc j
      let run = text[i ..< j]
      if looksLikeIdentifier(run):
        total += estimateIdentifierRun(run)
      else:
        total += estimateProseWord(run)
      i = j
      continue
    # Punctuation / operators — accumulate; settle once at end (see estimatePunctPool).
    inc punctCount
    inc i
  total + estimatePunctPool(punctCount)

proc newContentClassTokenEstimator*(): TokenEstimator =
  ## Default embedded estimator. Over-conservative content-class counting.
  TokenEstimator(
    id: ContentClassEstimatorId,
    estimateString: estimateContentClassTokens,
    charsPerTokenFloor: 2
  )

proc defaultTokenEstimator*(): TokenEstimator =
  newContentClassTokenEstimator()

# ── Named legacy fallback (never silent default) ────────────────────────────

proc estimateLegacyCharDiv4(text: string): int =
  text.len div 4

proc newLegacyCharDiv4TokenEstimator*(): TokenEstimator =
  ## Explicit named fallback for hosts that still want len/4.
  ## Not used by budget/compaction decision paths unless injected.
  TokenEstimator(
    id: LegacyCharDiv4EstimatorId,
    estimateString: estimateLegacyCharDiv4,
    charsPerTokenFloor: 4
  )

# ── External tokenizer injection ────────────────────────────────────────────

proc newExternalTokenEstimator*(
  id: string,
  estimateString: proc(text: string): int {.closure.},
  charsPerTokenFloor: int = 2
): TokenEstimator =
  ## Host-supplied tokenizer wrapper. No network; never installed by default.
  ## `id` should be a stable local name; stored as `external:<id>`.
  if estimateString == nil:
    raise newException(ValueError, "external TokenEstimator requires estimateString")
  let bare = id.strip()
  if bare.len == 0:
    raise newException(ValueError, "external TokenEstimator requires a non-empty id")
  let fullId =
    if bare.startsWith(ExternalEstimatorIdPrefix): bare
    else: ExternalEstimatorIdPrefix & bare
  TokenEstimator(
    id: fullId,
    estimateString: estimateString,
    charsPerTokenFloor: max(1, charsPerTokenFloor)
  )

proc resolveTokenEstimator*(preferred: TokenEstimator): TokenEstimator =
  ## Ready preferred estimator, else the embedded content-class default.
  if preferred.isReady:
    preferred
  else:
    defaultTokenEstimator()
