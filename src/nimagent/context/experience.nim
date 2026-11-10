## nimagent - Flat Experience Cards (variant C) and read-only handoff
## =================================================================
## A card records ONE verified trial: the repository identity, the base revision, the symptom as
## observed by the runtime (failing test output), the trial (compact diff summary + hash), the
## verified outcome and the applicability conditions (revision of every file and digest of every
## validation command the verdict depended on). Cards are derived from verifiable traces only -
## never from agent hypotheses - and live as ordinary fragments (scope `experience`) in an
## `AutonomousContextStore` backed by a repo-level `StorageBackend`, so they are versioned,
## scope-checked and rebuildable like any other fragment.
##
## Visibility (right to see a card) is strictly separated from applicability (right to rely on its
## prior verdict):
##   - Visibility: every source file referenced by the card (`files_at_trial`, diff headers, and
##     diagnostic text) must be verifiable and authorized by the recipient's current mandate
##     (`modifiableFiles`, `readableFiles`, `readablePrefixes`). Unverifiable or out-of-mandate
##     cards are discarded before context assembly or handoff delivery.
##   - Applicability: computed live by the runtime at each decision projection against the CURRENT
##     checkout, dependencies, and validation commands:
##       APPLICABLE            same repository, every recorded file revision and validation command
##                             digest is unchanged and verified
##       OBSOLETE_REVALIDATE   same repository, but a file, dependency, or validation command
##                             changed (or cannot be verified with certainty)
##       FOREIGN_REPO          another repository (never shown)

import std/[algorithm, json, options, os, sets, strutils, tables]
import ../storage/backend
import ./evidence
import ./store_contract

const
  ExperienceScope* = "experience"
  ExperienceSchemaVersion* = 1
  ExperienceSessionId* = "experience_cards"
  MaxCardAttemptLines* = 24
  MaxCardFieldChars* = 400

type
  CardFileRef* = object
    path*: string
    revision*: string

  CardCommandRef* = object
    commandId*: string
    digest*: string

  ExperienceCard* = object
    cardId*: string
    repoId*: string
    baseCommit*: string
    sessionId*: string
    symptom*: string               ## failing-output headline observed by the runtime (mandate-sanitized)
    errorSignals*: seq[string]     ## exact markers (e.g. expected failure marker of the targeted test)
    files*: seq[CardFileRef]       ## file revision applicability conditions (mandate-authorized)
    commands*: seq[CardCommandRef] ## validation command digests the verdict depended on
    attemptSummary*: string        ## compact `---`/`+++`/`+`/`-` lines of the rejected diff
    attemptSha256*: string
    result*: string                ## verified outcome, e.g. "FAILED validation (targeted=false, suite=true): ..."
    testedFingerprint*: string
    createdAtMs*: int64

  CardApplicability* = enum
    caApplicable = "APPLICABLE"
    caObsolete = "OBSOLETE_REVALIDATE"
    caForeignRepo = "FOREIGN_REPO"

  CardAssessment* = object
    status*: CardApplicability
    reasons*: seq[string]

  ExperienceStore* = ref object
    dir*: string
    backend*: StorageBackend
    store*: AutonomousContextStore
    repoId*: string

  RetrievedCard* = object
    card*: ExperienceCard
    assessment*: CardAssessment
    score*: float
    matchReason*: string

proc bounded(s: string, n: int): string =
  let t = s.strip().replace("\n", " ")
  if t.len > n: t[0 ..< n] & "..." else: t

proc normalizeCardRelPath*(raw: string): string =
  var s = raw.strip().replace('\\', '/')
  while s.startsWith("./"):
    s = s[2 .. ^1]
  while s.len > 1 and s.endsWith("/"):
    s = s[0 ..< s.len - 1]
  var parts: seq[string] = @[]
  for p in s.split('/'):
    if p.len == 0 or p == ".":
      continue
    parts.add(p)
  parts.join("/")

proc hasUnsafeCardRelPath*(raw: string): bool =
  let s = raw.strip().replace('\\', '/')
  if s.len == 0 or s.startsWith("/"):
    return true
  for p in s.split('/'):
    if p == "..":
      return true
  false

proc isPathAllowedByMandate*(
  relPath: string,
  allowedFiles: openArray[string],
  allowedPrefixes: openArray[string] = []
): bool =
  if hasUnsafeCardRelPath(relPath):
    return false
  let norm = normalizeCardRelPath(relPath)
  if norm.len == 0:
    return false
  for af in allowedFiles:
    if normalizeCardRelPath(af) == norm:
      return true
  for ap in allowedPrefixes:
    let np = normalizeCardRelPath(ap)
    if np == "." or norm == np or norm.startsWith(np & "/"):
      return true
  false

proc extractPathTokensFromText(text: string): seq[string] =
  for rawTok in text.splitWhitespace():
    var tok = rawTok.strip(chars = {'\'', '"', '`', ',', ';', ':', '[', ']', '{', '}'})
    let paren = tok.find('(')
    if paren > 0:
      tok = tok[0 ..< paren]
    if tok.startsWith("a/") or tok.startsWith("b/"):
      tok = tok[2 .. ^1]
    if tok.endsWith(".nim") or tok.endsWith(".nims") or tok.endsWith(".cfg"):
      if tok notin result:
        result.add(tok)

proc extractCardReferencedPaths*(c: ExperienceCard): tuple[verifiable: bool, paths: seq[string]] =
  ## Extracts every file path associated with a card (`files_at_trial`, diff headers in
  ## `attempt_summary`, and source path tokens in `symptom`/`result`).
  ## If the card has no recorded files or contains unverifiable/unsafe path references,
  ## returns `verifiable = false` so the caller discards the card.
  if c.files.len == 0 or c.attemptSummary.strip().len == 0:
    return (false, @[])
  var paths: seq[string] = @[]
  for f in c.files:
    if f.revision.strip().len == 0 or hasUnsafeCardRelPath(f.path):
      return (false, @[])
    let norm = normalizeCardRelPath(f.path)
    if norm.len == 0:
      return (false, @[])
    if norm notin paths:
      paths.add(norm)

  for ln in c.attemptSummary.splitLines():
    let s = ln.strip()
    var rawHeader = ""
    if s.startsWith("--- "):
      rawHeader = s[4 .. ^1].strip()
    elif s.startsWith("+++ "):
      rawHeader = s[4 .. ^1].strip()
    if rawHeader.len > 0:
      let tabIdx = rawHeader.find('\t')
      if tabIdx > 0:
        rawHeader = rawHeader[0 ..< tabIdx].strip()
      if rawHeader == "/dev/null":
        continue
      if rawHeader.startsWith("a/") or rawHeader.startsWith("b/"):
        rawHeader = rawHeader[2 .. ^1]
      if hasUnsafeCardRelPath(rawHeader):
        return (false, @[])
      let normH = normalizeCardRelPath(rawHeader)
      if normH.len == 0:
        return (false, @[])
      if normH notin paths:
        paths.add(normH)

  for tok in extractPathTokensFromText(c.symptom & "\n" & c.result & "\n" & c.attemptSummary):
    if tok.startsWith("/"):
      # Absolute host paths in symptom/result are unverifiable unless their suffix matches a declared card file
      var matchedDeclared = false
      for kp in paths:
        if tok.endsWith("/" & kp):
          matchedDeclared = true
          break
      if not matchedDeclared:
        return (false, @[])
    else:
      if hasUnsafeCardRelPath(tok):
        return (false, @[])
      let normTok = normalizeCardRelPath(tok)
      var matchedDeclared = false
      for kp in paths:
        if kp == normTok or kp.endsWith("/" & normTok):
          matchedDeclared = true
          break
      if not matchedDeclared:
        paths.add(normTok)

  (true, paths)

proc isCardAuthorizedForMandate*(
  c: ExperienceCard,
  allowedFiles: openArray[string] = [],
  allowedPrefixes: openArray[string] = [],
  enforceMandate: bool = false
): bool =
  ## Separates the right to SEE a card from the right to rely on its verdict.
  ## A card may enter a decision context or handoff only if its sources are verifiable and every
  ## file it references is authorized by the recipient's mandate (`allowedFiles` / `allowedPrefixes`).
  let (verifiable, paths) = extractCardReferencedPaths(c)
  if not verifiable or paths.len == 0:
    return false
  if enforceMandate or allowedFiles.len > 0 or allowedPrefixes.len > 0:
    for p in paths:
      if not isPathAllowedByMandate(p, allowedFiles, allowedPrefixes):
        return false
  true

proc experienceRepoId*(canonicalRepoPath: string): string =
  ## Stable repository identity used to scope cards (hash of the canonical repository path).
  computeContentSha256("repo:" & canonicalRepoPath.strip())[0 ..< 16]

proc newCardId*(repoId, baseCommit, attemptSha256, testedFingerprint: string): string =
  ## Deterministic: the same trial recorded twice yields the same card (idempotent).
  "xp_" & computeContentSha256(repoId & "|" & baseCommit & "|" & attemptSha256 & "|" & testedFingerprint)[0 ..< 12]

proc cardToText*(c: ExperienceCard): string =
  var lines: seq[string] = @[
    "EXPERIENCE CARD " & c.cardId,
    "origin: runtime-observed trace of session " & c.sessionId &
      "; outcome verified by test execution; this is NOT an agent hypothesis",
    "repo: " & c.repoId,
    "base_commit: " & c.baseCommit,
    "symptom: " & bounded(c.symptom, MaxCardFieldChars),
    "error_signals: " & c.errorSignals.join(" ; "),
    "files_at_trial:"
  ]
  for f in c.files:
    lines.add("  - " & f.path & " revision=" & f.revision)
  if c.commands.len > 0:
    lines.add("validation_commands:")
    for cmd in c.commands:
      lines.add("  - " & cmd.commandId & " digest=" & cmd.digest)
  lines.add("attempt_sha256: " & c.attemptSha256)
  lines.add("attempt_summary:")
  var n = 0
  for ln in c.attemptSummary.splitLines():
    if ln.strip().len == 0: continue
    lines.add("  | " & bounded(ln, 200))
    inc n
    if n >= MaxCardAttemptLines: break
  lines.add("result: " & bounded(c.result, MaxCardFieldChars))
  lines.add("tested_fingerprint: " & c.testedFingerprint)
  lines.add("created_at_ms: " & $c.createdAtMs)
  lines.add("applicability: valid only while every file and validation command listed above keeps its listed revision/digest")
  lines.join("\n") & "\n"

proc cardFromText*(text: string): Option[ExperienceCard] =
  var c = ExperienceCard()
  var inFiles = false
  var inCommands = false
  var inAttempt = false
  var attempt: seq[string] = @[]
  for raw in text.splitLines():
    if raw.startsWith("EXPERIENCE CARD "):
      c.cardId = raw["EXPERIENCE CARD ".len .. ^1].strip()
    elif raw.startsWith("origin: runtime-observed trace of session "):
      let rest = raw["origin: runtime-observed trace of session ".len .. ^1]
      let semi = rest.find(';')
      c.sessionId = (if semi > 0: rest[0 ..< semi] else: rest).strip()
    elif raw.startsWith("repo: "):
      c.repoId = raw[6 .. ^1].strip()
      inFiles = false
      inCommands = false
      inAttempt = false
    elif raw.startsWith("base_commit: "): c.baseCommit = raw[13 .. ^1].strip()
    elif raw.startsWith("symptom: "): c.symptom = raw[9 .. ^1].strip()
    elif raw.startsWith("error_signals: "):
      for p in raw[15 .. ^1].split(';'):
        if p.strip().len > 0: c.errorSignals.add(p.strip())
    elif raw.startsWith("files_at_trial:"):
      inFiles = true
      inCommands = false
      inAttempt = false
    elif raw.startsWith("validation_commands:"):
      inCommands = true
      inFiles = false
      inAttempt = false
    elif raw.startsWith("attempt_sha256: "):
      c.attemptSha256 = raw[16 .. ^1].strip()
      inFiles = false
      inCommands = false
    elif raw.startsWith("attempt_summary:"):
      inAttempt = true
      inFiles = false
      inCommands = false
    elif raw.startsWith("result: "):
      c.result = raw[8 .. ^1].strip()
      inAttempt = false
      inFiles = false
      inCommands = false
    elif raw.startsWith("tested_fingerprint: "): c.testedFingerprint = raw[20 .. ^1].strip()
    elif raw.startsWith("created_at_ms: "):
      try: c.createdAtMs = parseBiggestInt(raw[15 .. ^1].strip())
      except ValueError: discard
    elif inFiles and raw.startsWith("  - "):
      let body = raw[4 .. ^1]
      let rp = body.rfind(" revision=")
      if rp > 0:
        c.files.add(CardFileRef(path: body[0 ..< rp].strip(), revision: body[rp + 10 .. ^1].strip()))
    elif inCommands and raw.startsWith("  - "):
      let body = raw[4 .. ^1]
      let dp = body.rfind(" digest=")
      if dp > 0:
        c.commands.add(CardCommandRef(commandId: body[0 ..< dp].strip(), digest: body[dp + 8 .. ^1].strip()))
    elif inAttempt and raw.startsWith("  | "):
      attempt.add(raw[4 .. ^1])
  c.attemptSummary = attempt.join("\n")
  if c.cardId.len == 0 or c.repoId.len == 0:
    return none(ExperienceCard)
  some(c)

proc assessCard*(
  c: ExperienceCard,
  repoId: string,
  currentFiles: Table[string, string],   # path -> current revision in the CURRENT checkout
  currentCommands: Table[string, string] = initTable[string, string]() # commandId -> current validation digest
): CardAssessment =
  ## Evaluates whether a card's prior verdict is still applicable or must be revalidated.
  ## If any file dependency, validation command, or source revision is missing, changed, or
  ## uncertain, returns `caObsolete` (`OBSOLETE_REVALIDATE`).
  if c.repoId != repoId:
    return CardAssessment(status: caForeignRepo, reasons: @["card belongs to another repository"])
  if c.files.len == 0:
    return CardAssessment(
      status: caObsolete,
      reasons: @["card records no file revisions; applicability uncertain"]
    )
  var changed: seq[string] = @[]
  for f in c.files:
    if f.path.strip().len == 0 or f.revision.strip().len == 0 or not currentFiles.hasKey(f.path) or
       currentFiles[f.path].strip().len == 0:
      changed.add(f.path & " (missing now; card revision " & f.revision & ")")
    elif currentFiles[f.path] != f.revision:
      changed.add(f.path & " (card revision " & f.revision & ", current " & currentFiles[f.path] & ")")

  var cmdChanged: seq[string] = @[]
  if c.commands.len > 0 or currentCommands.len > 0:
    if c.commands.len > 0 and currentCommands.len == 0:
      cmdChanged.add("current validation commands not provided; cannot verify " & $c.commands.len & " recorded command(s)")
    elif c.commands.len == 0 and currentCommands.len > 0:
      cmdChanged.add("card records no validation command digests while current mandate defines " & $currentCommands.len)
    else:
      for cmd in c.commands:
        if cmd.commandId.strip().len == 0 or cmd.digest.strip().len == 0 or
           not currentCommands.hasKey(cmd.commandId):
          cmdChanged.add(cmd.commandId & " (missing now; card digest " & cmd.digest & ")")
        elif currentCommands[cmd.commandId] != cmd.digest:
          cmdChanged.add(cmd.commandId & " (card digest " & cmd.digest & ", current " & currentCommands[cmd.commandId] & ")")
      for curId in currentCommands.keys:
        var found = false
        for cmd in c.commands:
          if cmd.commandId == curId:
            found = true
            break
        if not found:
          cmdChanged.add(curId & " (new validation command not present at trial)")

  if changed.len > 0 or cmdChanged.len > 0:
    var reasons: seq[string] = @[]
    if changed.len > 0:
      reasons.add("file(s) the verdict depended on changed: " & changed.join("; "))
    if cmdChanged.len > 0:
      reasons.add("validation command(s) changed: " & cmdChanged.join("; "))
    return CardAssessment(status: caObsolete, reasons: reasons)

  var okReasons = @["all " & $c.files.len & " recorded file revision(s) unchanged"]
  if c.commands.len > 0:
    okReasons.add("all " & $c.commands.len & " validation command digest(s) unchanged")
  CardAssessment(status: caApplicable, reasons: okReasons)

# ── Store ───────────────────────────────────────────────────────────────────────

proc openExperienceStore*(dir, repoId: string): ExperienceStore =
  createDir(dir)
  let backend: StorageBackend = newFileStorageBackend(dir, sessionId = ExperienceSessionId)
  let store = newAutonomousContextStore(storage = backend, defaultSessionId = ExperienceSessionId)
  store.rebuildIndex()
  ExperienceStore(dir: dir, backend: backend, store: store, repoId: repoId)

proc closeExperienceStore*(es: ExperienceStore) =
  ## Releases the repo-level single-writer lock (open -> operate -> close, never held across calls).
  if es != nil and es.backend != nil:
    es.backend.close()

proc recordExperienceCard*(es: ExperienceStore, card: ExperienceCard): EvidenceFragmentMeta =
  ## Idempotent for an identical card; the fragment revision is the content hash.
  let text = cardToText(card)
  let rev = computeContentSha256(text)[0 ..< 16]
  es.store.putFragment(
    fragmentId = "exp:" & card.cardId, sourceUri = "experience/" & card.cardId,
    revision = rev, scope = ExperienceScope, content = text, sourceKind = eskDocument,
    sessionId = ExperienceSessionId
  )

proc listExperienceCards*(es: ExperienceStore): seq[ExperienceCard] =
  for meta in es.store.listAllFragments():
    if not meta.fragmentId.startsWith("exp:"): continue
    let rd = es.store.getFragment(
      fragmentId = meta.fragmentId, revision = meta.revision, allowedScopes = @[ExperienceScope]
    )
    if rd.status == frsOk:
      let c = cardFromText(rd.content)
      if c.isSome: result.add(c.get())

proc retrieveExperience*(
  es: ExperienceStore,
  repoId: string,
  exactPaths: seq[string],
  errorSignals: seq[string],
  lexicalTerms: string,
  currentFiles: Table[string, string],
  limit: int = 3,
  currentCommands: Table[string, string] = initTable[string, string](),
  allowedFiles: seq[string] = @[],
  allowedPrefixes: seq[string] = @[],
  enforceMandate: bool = false
): seq[RetrievedCard] =
  ## Exact signals (error markers, file paths) and lexical terms select cards; the runtime then
  ## verifies mandate visibility (`isCardAuthorizedForMandate`) and assesses applicability live
  ## against the current checkout and validation commands. Foreign-repo, unverifiable, and
  ## out-of-mandate cards are dropped before returning.
  let hits = es.store.searchCandidates(
    query = ContextSearchQuery(
      exactPaths: @[], errorSignals: errorSignals, symbols: exactPaths,
      lexicalTerms: lexicalTerms, limit: 0
    ),
    allowedScopes = @[ExperienceScope]
  )
  for h in hits:
    if not h.meta.fragmentId.startsWith("exp:"): continue
    let rd = es.store.getFragment(
      fragmentId = h.meta.fragmentId, revision = h.meta.revision, allowedScopes = @[ExperienceScope]
    )
    if rd.status != frsOk: continue
    let cOpt = cardFromText(rd.content)
    if cOpt.isNone: continue
    let card = cOpt.get()
    if not isCardAuthorizedForMandate(card, allowedFiles, allowedPrefixes, enforceMandate):
      continue
    let a = assessCard(card, repoId, currentFiles, currentCommands)
    if a.status == caForeignRepo: continue
    result.add(RetrievedCard(card: card, assessment: a, score: h.score, matchReason: h.matchReason))
  result.sort(proc(a, b: RetrievedCard): int =
    # applicable first, then by score
    let sa = if a.assessment.status == caApplicable: 0 else: 1
    let sb = if b.assessment.status == caApplicable: 0 else: 1
    if sa != sb: return cmp(sa, sb)
    let sc = cmp(b.score, a.score)
    if sc != 0: return sc
    cmp(a.card.cardId, b.card.cardId)
  )
  if limit > 0 and result.len > limit:
    result.setLen(limit)

proc renderCardForContext*(r: RetrievedCard): string =
  ## Session-scoped text of a card WITH the runtime-computed status (never part of the stored card).
  var lines: seq[string] = @[
    "[EXPERIENCE CARD STATUS: " & $r.assessment.status & " - computed by the runtime against the current checkout]"
  ]
  for reason in r.assessment.reasons:
    lines.add("[status basis: " & reason & "]")
  case r.assessment.status
  of caApplicable:
    lines.add("[use: this trial already FAILED under these exact file revisions; do not repeat it unchanged]")
  of caObsolete:
    lines.add("[use: NOT reliable - revalidate before relying on it; the recorded trial may behave differently now]")
  of caForeignRepo:
    discard
  lines.add(cardToText(r.card))
  lines.join("\n")

# ── Read-only handoff (bounded + versioned) ─────────────────────────────────────

proc exportExperienceHandoff*(
  es: ExperienceStore,
  cardIds: seq[string],
  maxCards: int = 5,
  maxBytes: int = 12_000,
  allowedFiles: seq[string] = @[],
  allowedPrefixes: seq[string] = @[],
  enforceMandate: bool = false
): JsonNode =
  ## Versioned, bounded, read-only snapshot. Contains only verifiable card text + hashes; no store handles.
  var arr = newJArray()
  var total = 0
  var wanted = initHashSet[string]()
  for id in cardIds: wanted.incl(id)
  for c in es.listExperienceCards():
    if wanted.len > 0 and c.cardId notin wanted: continue
    if not isCardAuthorizedForMandate(c, allowedFiles, allowedPrefixes, enforceMandate):
      continue
    let text = cardToText(c)
    if arr.len >= maxCards or total + text.len > maxBytes: break
    total += text.len
    arr.add(%*{"cardId": c.cardId, "contentSha256": computeContentSha256(text), "text": text})
  var bundleBasis = ""
  for it in arr: bundleBasis.add(it["contentSha256"].getStr())
  %*{
    "schemaVersion": ExperienceSchemaVersion, "kind": "experience_handoff", "readOnly": true,
    "repoId": es.repoId, "cards": arr, "bytes": total, "bundleSha256": computeContentSha256(bundleBasis)
  }

proc readExperienceHandoff*(
  bundle: JsonNode,
  recipientScopes: seq[string],
  recipientRepoId: string,
  currentFiles: Table[string, string],
  currentCommands: Table[string, string] = initTable[string, string](),
  allowedFiles: seq[string] = @[],
  allowedPrefixes: seq[string] = @[],
  enforceMandate: bool = false
): tuple[ok: bool, error: string, cards: seq[RetrievedCard]] =
  ## The recipient reads under ITS OWN rights: without the `experience` scope nothing is returned;
  ## hashes are verified; cards with unverifiable or out-of-mandate sources are discarded;
  ## applicability is re-assessed on the recipient's checkout and validation commands.
  if bundle == nil or bundle.kind != JObject or bundle{"schemaVersion"}.getInt(0) != ExperienceSchemaVersion or
     bundle{"kind"}.getStr("") != "experience_handoff":
    return (false, "unsupported handoff schema/kind", @[])
  var allowed = false
  for sc in recipientScopes:
    if sc == "*" or sc == ExperienceScope: allowed = true
  if not allowed:
    return (false, "recipient has no `experience` scope", @[])
  var basis = ""
  for it in bundle{"cards"}:
    let text = it{"text"}.getStr("")
    if computeContentSha256(text) != it{"contentSha256"}.getStr(""):
      return (false, "content hash mismatch for card " & it{"cardId"}.getStr(""), @[])
    basis.add(it{"contentSha256"}.getStr())
  if computeContentSha256(basis) != bundle{"bundleSha256"}.getStr(""):
    return (false, "bundle hash mismatch", @[])
  var cards: seq[RetrievedCard] = @[]
  for it in bundle{"cards"}:
    let cOpt = cardFromText(it{"text"}.getStr(""))
    if cOpt.isNone: continue
    let card = cOpt.get()
    if not isCardAuthorizedForMandate(card, allowedFiles, allowedPrefixes, enforceMandate):
      continue
    let a = assessCard(card, recipientRepoId, currentFiles, currentCommands)
    if a.status == caForeignRepo: continue
    cards.add(RetrievedCard(card: card, assessment: a, matchReason: "handoff"))
  (true, "", cards)
