## nimagent - Targeted Passage Selection (variant B)
## ================================================
## Chooses, inside one already-authorised fragment revision, the line window that contains the
## evidence for a decision, from the signals the request already carries:
##   - exact signals: `errorSignals`, `symbols` (case-insensitive substring match),
##   - lexical signals: `lexicalTerms` (+ optional extra terms), weighted by a document-local
##     inverse line frequency so that rare terms dominate common ones.
## Pure and deterministic: no I/O, no index, no model. It never reads content the caller has not
## already obtained through `ContextFragmentStore.getFragment` (scope / data-subject / revision
## checks stay in the assembler).
##
## Also exposes `contradictionRelevance`, used to rank open contradictions by their link with the
## current decision (relevant sides first, off-topic ones demoted).

import std/[math, sets, strutils]
import ./store_contract

type
  ContextSelectionPolicy* = enum
    cspHeadWindow = "head_window"            ## Legacy: window starts at the requested line (default 1)
    cspTargetedPassages = "targeted_passages" ## Window placed on the best-matching passage

  PassageSelection* = object
    found*: bool
    startLine*: int      ## 1-based first line of the selected window
    lineCount*: int
    anchorLine*: int     ## best-scoring line inside the window
    score*: float
    matched*: seq[string] ## distinct signals present in the window
    reason*: string

const
  PassageStopWords = [
    "the", "and", "for", "are", "was", "were", "with", "this", "that", "from", "has", "have",
    "not", "but", "any", "all", "can", "may", "its", "our", "your", "their", "what", "which",
    "when", "where", "who", "how", "why", "does", "did", "into", "than", "then", "there",
    "les", "des", "est", "une", "dans", "pour", "que", "qui", "sur", "par", "pas", "aux", "ces"
  ]
  ## Exact signals dominate lexical ones (lexicographic tiers): a window holding an exact identifier,
  ## symbol or error signal always outranks any window that only repeats common query words.
  ExactSignalWeight = 1000.0

proc passageStopWordSet(): HashSet[string] =
  result = initHashSet[string]()
  for w in PassageStopWords:
    result.incl(w)

proc contentTerms*(text: string): seq[string] =
  ## Lexical tokens usable as evidence terms (stop words and 1-2 character tokens removed).
  let stop = passageStopWordSet()
  for t in tokenizeLexical(text):
    if t.len >= 3 and t notin stop:
      result.add(t)

proc identifierSignals*(text: string): seq[string] =
  ## Identifier-like tokens found in free text, usable as EXACT signals: snake/screaming-case
  ## (`AUDIT_LOG_RETENTION_DAYS`), camelCase (`allowBurstRequest`) and dotted names are kept
  ## verbatim (lower-cased); plain words are not identifiers.
  var seen = initHashSet[string]()
  var cur = ""
  proc flush(cur: var string, acc: var seq[string], seen: var HashSet[string]) =
    if cur.len >= 5:
      var hasUnderscore = false
      var innerUpper = false
      var hasLower = false
      var digitMix = false
      var hasDigit = false
      for i, ch in cur:
        if ch == '_': hasUnderscore = true
        if ch in {'A' .. 'Z'} and i > 0 and cur[i - 1] in {'a' .. 'z'}: innerUpper = true
        if ch in {'a' .. 'z'}: hasLower = true
        if ch in {'0' .. '9'}: hasDigit = true
      digitMix = hasDigit and (hasLower or cur.toUpperAscii() == cur)
      let core = cur.strip(chars = {'_'})
      if core.len >= 5 and (hasUnderscore or innerUpper or digitMix):
        let low = core.toLowerAscii()
        if low notin seen:
          seen.incl(low)
          acc.add(low)
    cur.setLen(0)
  for ch in text:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'}:
      cur.add(ch)
    else:
      flush(cur, result, seen)
  flush(cur, result, seen)

proc selectBestPassage*(
  text: string,
  query: ContextSearchQuery,
  windowLines: int,
  extraTerms: openArray[string] = [],
  contextBefore: int = 4
): PassageSelection =
  ## Returns the `windowLines`-line window with the best evidence coverage, or `found=false` when
  ## no signal matches (caller keeps its default window).
  let lines = splitNormalizedLines(text)
  let total = lines.len
  let win = max(4, windowLines)
  if total == 0:
    return PassageSelection(found: false)

  var exactSignals: seq[string] = @[]
  var seenExact = initHashSet[string]()
  for s in query.errorSignals:
    let c = s.strip().toLowerAscii()
    if c.len > 0 and c notin seenExact:
      seenExact.incl(c)
      exactSignals.add(c)
  for s in query.symbols:
    let c = s.strip().toLowerAscii()
    if c.len > 0 and c notin seenExact:
      seenExact.incl(c)
      exactSignals.add(c)

  # Identifier-like tokens of the query text are exact signals too (they name what to look for).
  var queryTexts: seq[string] = @[query.lexicalTerms]
  for ex in extraTerms: queryTexts.add(ex)
  for qt in queryTexts:
    for ident in identifierSignals(qt):
      if ident notin seenExact:
        seenExact.incl(ident)
        exactSignals.add(ident)

  var lexTerms: seq[string] = @[]
  var seenLex = initHashSet[string]()
  for t in contentTerms(query.lexicalTerms):
    if t notin seenLex:
      seenLex.incl(t)
      lexTerms.add(t)
  for ex in extraTerms:
    for t in contentTerms(ex):
      if t notin seenLex:
        seenLex.incl(t)
        lexTerms.add(t)

  if exactSignals.len == 0 and lexTerms.len == 0:
    return PassageSelection(found: false)

  # Per-line presence of each signal.
  var lineLex = newSeq[seq[int]](total)   # indices into lexTerms present on the line
  var lineExact = newSeq[seq[int]](total) # indices into exactSignals present on the line
  var df = newSeq[int](lexTerms.len)
  for i, ln in lines:
    let low = ln.toLowerAscii()
    var toks = initHashSet[string]()
    for t in tokenizeLexical(ln):
      toks.incl(t)
    for ti, term in lexTerms:
      if term in toks:
        lineLex[i].add(ti)
        inc df[ti]
    for ei, sig in exactSignals:
      if low.contains(sig):
        lineExact[i].add(ei)

  var idf = newSeq[float](lexTerms.len)
  for ti in 0 ..< lexTerms.len:
    idf[ti] = if df[ti] > 0: ln(1.0 + float(total) / float(df[ti])) else: 0.0

  var lineScore = newSeq[float](total)
  var anyHit = false
  for i in 0 ..< total:
    for ti in lineLex[i]:
      lineScore[i] += idf[ti]
    lineScore[i] += float(lineExact[i].len) * ExactSignalWeight
    if lineLex[i].len > 0 or lineExact[i].len > 0:
      anyHit = true
  if not anyHit:
    return PassageSelection(found: false)

  # Best window by distinct-term coverage (max idf per term) + exact signals + tiny density term.
  let effWin = min(win, total)
  var bestStart = 0
  var bestScore = -1.0
  for s in 0 .. (total - effWin):
    var lexBest = newSeq[float](lexTerms.len)
    var exactIn = newSeq[bool](exactSignals.len)
    var density = 0
    for j in s ..< s + effWin:
      if lineLex[j].len > 0 or lineExact[j].len > 0:
        inc density
      for ti in lineLex[j]:
        if idf[ti] > lexBest[ti]: lexBest[ti] = idf[ti]
      for ei in lineExact[j]:
        exactIn[ei] = true
    var sc = 0.0
    for v in lexBest: sc += v
    for e in exactIn:
      if e: sc += ExactSignalWeight
    sc += 0.01 * float(density)
    if sc > bestScore + 1e-9:
      bestScore = sc
      bestStart = s
  if bestScore <= 0.0:
    return PassageSelection(found: false)

  # Anchor = best line inside the window; shift the window so context precedes the evidence while
  # every matching line of the best window remains inside it.
  var anchor = bestStart
  var anchorScore = -1.0
  var firstHit = -1
  var lastHit = -1
  for j in bestStart ..< bestStart + effWin:
    if lineLex[j].len > 0 or lineExact[j].len > 0:
      if firstHit < 0: firstHit = j
      lastHit = j
    if lineScore[j] > anchorScore + 1e-9:
      anchorScore = lineScore[j]
      anchor = j
  var start = bestStart
  if firstHit >= 0:
    let desired = max(0, firstHit - max(0, contextBefore))
    if desired + effWin - 1 >= lastHit and desired <= firstHit:
      start = desired
    elif firstHit - bestStart > contextBefore:
      start = min(bestStart, max(0, lastHit - effWin + 1))
  start = clamp(start, 0, max(0, total - effWin))

  var matched: seq[string] = @[]
  var matchedSeen = initHashSet[string]()
  for j in start ..< min(total, start + effWin):
    for ti in lineLex[j]:
      if lexTerms[ti] notin matchedSeen:
        matchedSeen.incl(lexTerms[ti])
        matched.add(lexTerms[ti])
    for ei in lineExact[j]:
      if exactSignals[ei] notin matchedSeen:
        matchedSeen.incl(exactSignals[ei])
        matched.add(exactSignals[ei])

  return PassageSelection(
    found: true,
    startLine: start + 1,
    lineCount: effWin,
    anchorLine: anchor + 1,
    score: bestScore,
    matched: matched,
    reason: "targeted_passage"
  )

proc contradictionRelevance*(
  topicAndSummary: string,
  query: ContextSearchQuery,
  extraTerms: openArray[string] = []
): int =
  ## Number of distinct decision terms found in the contradiction's topic/summary.
  ## 0 means the contradiction has no lexical link with the current decision.
  var decisionTerms = initHashSet[string]()
  for t in contentTerms(query.lexicalTerms): decisionTerms.incl(t)
  for s in query.symbols:
    for t in contentTerms(s): decisionTerms.incl(t)
  for s in query.errorSignals:
    for t in contentTerms(s): decisionTerms.incl(t)
  for p in query.exactPaths:
    for t in contentTerms(p): decisionTerms.incl(t)
  for ex in extraTerms:
    for t in contentTerms(ex): decisionTerms.incl(t)
  if decisionTerms.len == 0:
    return 0
  var seen = initHashSet[string]()
  for t in contentTerms(topicAndSummary):
    if t in decisionTerms and t notin seen:
      seen.incl(t)
  return seen.len
