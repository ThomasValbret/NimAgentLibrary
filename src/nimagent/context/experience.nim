## nimagent - Flat Experience Cards (variant C) and read-only handoff
## =================================================================
## A card records ONE verified trial: the repository identity, the base revision, the symptom as
## observed by the runtime (failing test output), the trial (compact diff summary + hash), the
## verified outcome and the applicability conditions (revision of every file the verdict depended
## on). Cards are derived from verifiable traces only - never from agent hypotheses - and live as
## ordinary fragments (scope `experience`) in an `AutonomousContextStore` backed by a repo-level
## `StorageBackend`, so they are versioned, scope-checked and rebuildable like any other fragment.
##
## Applicability is computed by the runtime at read time against the CURRENT checkout:
##   APPLICABLE            same repository, every file revision recorded in the card is unchanged
##   OBSOLETE_REVALIDATE   same repository but a file the verdict depended on changed
##   FOREIGN_REPO          another repository (never shown)
## A card tells where to look and what already failed; the proof stays the test result it cites.
##
## Handoff: a bounded, versioned (schema + content hashes), read-only bundle of cards; the recipient
## re-reads it under ITS OWN scopes and re-assesses applicability on ITS checkout.

import std/[algorithm, json, options, os, sets, strutils, tables, times]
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

  ExperienceCard* = object
    cardId*: string
    repoId*: string
    baseCommit*: string
    sessionId*: string
    symptom*: string            ## failing-output headline observed by the runtime
    errorSignals*: seq[string]  ## exact markers (e.g. expected failure marker of the targeted test)
    files*: seq[CardFileRef]    ## applicability conditions
    attemptSummary*: string     ## compact `---`/`+++`/`+`/`-` lines of the rejected diff
    attemptSha256*: string
    result*: string             ## verified outcome, e.g. "FAILED validation (targeted=false, suite=true): ..."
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
  lines.add("applicability: valid only while every file listed above keeps its listed revision")
  lines.join("\n") & "\n"

proc cardFromText*(text: string): Option[ExperienceCard] =
  var c = ExperienceCard()
  var inFiles = false
  var inAttempt = false
  var attempt: seq[string] = @[]
  for raw in text.splitLines():
    if raw.startsWith("EXPERIENCE CARD "):
      c.cardId = raw["EXPERIENCE CARD ".len .. ^1].strip()
    elif raw.startsWith("origin: runtime-observed trace of session "):
      let rest = raw["origin: runtime-observed trace of session ".len .. ^1]
      let semi = rest.find(';')
      c.sessionId = (if semi > 0: rest[0 ..< semi] else: rest).strip()
    elif raw.startsWith("repo: "): c.repoId = raw[6 .. ^1].strip(); inFiles = false; inAttempt = false
    elif raw.startsWith("base_commit: "): c.baseCommit = raw[13 .. ^1].strip()
    elif raw.startsWith("symptom: "): c.symptom = raw[9 .. ^1].strip()
    elif raw.startsWith("error_signals: "):
      for p in raw[15 .. ^1].split(';'):
        if p.strip().len > 0: c.errorSignals.add(p.strip())
    elif raw.startsWith("files_at_trial:"): inFiles = true; inAttempt = false
    elif raw.startsWith("attempt_sha256: "):
      c.attemptSha256 = raw[16 .. ^1].strip(); inFiles = false
    elif raw.startsWith("attempt_summary:"): inAttempt = true; inFiles = false
    elif raw.startsWith("result: "): c.result = raw[8 .. ^1].strip(); inAttempt = false
    elif raw.startsWith("tested_fingerprint: "): c.testedFingerprint = raw[20 .. ^1].strip()
    elif raw.startsWith("created_at_ms: "):
      try: c.createdAtMs = parseBiggestInt(raw[15 .. ^1].strip())
      except ValueError: discard
    elif inFiles and raw.startsWith("  - "):
      let body = raw[4 .. ^1]
      let rp = body.rfind(" revision=")
      if rp > 0:
        c.files.add(CardFileRef(path: body[0 ..< rp].strip(), revision: body[rp + 10 .. ^1].strip()))
    elif inAttempt and raw.startsWith("  | "):
      attempt.add(raw[4 .. ^1])
  c.attemptSummary = attempt.join("\n")
  if c.cardId.len == 0 or c.repoId.len == 0:
    return none(ExperienceCard)
  some(c)

proc assessCard*(
  c: ExperienceCard,
  repoId: string,
  currentFiles: Table[string, string]   # path -> current revision in the CURRENT checkout
): CardAssessment =
  if c.repoId != repoId:
    return CardAssessment(status: caForeignRepo, reasons: @["card belongs to another repository"])
  var changed: seq[string] = @[]
  for f in c.files:
    if not currentFiles.hasKey(f.path):
      changed.add(f.path & " (missing now; card revision " & f.revision & ")")
    elif currentFiles[f.path] != f.revision:
      changed.add(f.path & " (card revision " & f.revision & ", current " & currentFiles[f.path] & ")")
  if changed.len > 0:
    return CardAssessment(status: caObsolete, reasons: @["file(s) the verdict depended on changed: " & changed.join("; ")])
  CardAssessment(status: caApplicable, reasons: @["all " & $c.files.len & " recorded file revision(s) unchanged"])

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
  limit: int = 3
): seq[RetrievedCard] =
  ## Exact signals (error markers, file paths) and lexical terms select cards; the runtime then
  ## assesses each one against the current checkout. Foreign-repository cards are dropped.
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
    let a = assessCard(cOpt.get(), repoId, currentFiles)
    if a.status == caForeignRepo: continue
    result.add(RetrievedCard(card: cOpt.get(), assessment: a, score: h.score, matchReason: h.matchReason))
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
  maxBytes: int = 12_000
): JsonNode =
  ## Versioned, bounded, read-only snapshot. Contains only card text + hashes; no store handles.
  var arr = newJArray()
  var total = 0
  var wanted = initHashSet[string]()
  for id in cardIds: wanted.incl(id)
  for c in es.listExperienceCards():
    if wanted.len > 0 and c.cardId notin wanted: continue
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
  currentFiles: Table[string, string]
): tuple[ok: bool, error: string, cards: seq[RetrievedCard]] =
  ## The recipient reads under ITS OWN rights: without the `experience` scope nothing is returned;
  ## hashes are verified; applicability is re-assessed on the recipient's checkout.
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
    let a = assessCard(cOpt.get(), recipientRepoId, currentFiles)
    if a.status == caForeignRepo: continue
    cards.add(RetrievedCard(card: cOpt.get(), assessment: a, matchReason: "handoff"))
  (true, "", cards)
