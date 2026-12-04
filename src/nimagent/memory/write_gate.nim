## Heuristic classify + evaluate for memory write candidates.
## Adapted from origine memory_write_gate; no assistant mission import.
import std/strutils
import ./candidate

proc classifyMemoryCandidate*(text: string): MemoryCandidate =
  ## Lightweight keyword heuristics. Production hosts may replace this.
  let lowerText = text.toLowerAscii()
  var kind = mckPreference
  var scope = csPersonal
  var sensitivity = 0

  if lowerText.contains("sk-") or lowerText.contains("api key") or
     lowerText.contains("password") or lowerText.contains("secret") or
     lowerText.contains("mot de passe"):
    kind = mckSecret
    sensitivity = 10
  elif lowerText.contains("préfère") or lowerText.contains("prefere") or
       lowerText.contains("goût") or lowerText.contains("gout") or
       lowerText.contains("habitude"):
    if lowerText.contains("habitude"): kind = mckHabit
    else: kind = mckPreference
  elif lowerText.contains("projet") or lowerText.contains("dans ce dossier"):
    kind = mckProjectFact
    scope = csProject
  elif lowerText.contains("technique") or lowerText.contains("architecture"):
    kind = mckTechnicalDecision
    scope = csTechnical
  elif lowerText.contains("aujourd'hui") or lowerText.contains("hier") or
       lowerText.contains("en ce moment"):
    kind = mckEpisodic
    scope = csSession
  elif lowerText.contains("fais ça") or lowerText.contains("fais ca") or
       lowerText.contains("instruction"):
    kind = mckUserInstruction
  else:
    kind = mckUnknown

  MemoryCandidate(
    kind: kind,
    scope: scope,
    content: text,
    sourcePrompt: text,
    confidence: 0.9,
    sensitivity: sensitivity,
    tags: @[]
  )

proc containsPotentialMemorySecret*(candidate: MemoryCandidate): bool =
  ## Defense in depth, including metadata that a backend may persist.
  var fields = @[candidate.content,candidate.sourcePrompt,candidate.rationale,candidate.expiryHint]
  fields.add(candidate.tags)
  for field in fields:
    let lower = field.toLowerAscii()
    for marker in ["api_key","api key","sk-","password","mot de passe","secret"]:
      if marker in lower: return true

proc evaluateMemoryCandidate*(candidate: MemoryCandidate,
    policy: MemoryWritePolicy = defaultMemoryWritePolicy()): MemoryWriteGateResult =
  var decision = mwdAskUser
  var warnings: seq[string] = @[]
  var reason = ""

  if not policy.allowMemoryWriteCandidate:
    return MemoryWriteGateResult(
      decision: mwdDeny,
      candidate: candidate,
      warnings: @["Policy forbids memory write"],
      reason: "Host policy explicitly disabled memory write candidate"
    )

  if candidate.kind == mckSecret or candidate.sensitivity >= 8:
    return MemoryWriteGateResult(
      decision: mwdDeny,
      candidate: candidate,
      warnings: @["Contains potential secret or high sensitivity data"],
      reason: "Secrets cannot be stored in memory"
    )

  if containsPotentialMemorySecret(candidate):
    return MemoryWriteGateResult(
      decision: mwdDeny,
      candidate: candidate,
      warnings: @["Hardcoded secret detected"],
      reason: "Secrets cannot be stored in memory"
    )

  if candidate.kind == mckSensitive or
     (candidate.sensitivity >= 4 and candidate.sensitivity < 8):
    return MemoryWriteGateResult(
      decision: mwdAskUser,
      candidate: candidate,
      warnings: @["Data is sensitive"],
      reason: "Requires explicit user confirmation for sensitive info"
    )

  if candidate.kind == mckProjectFact:
    if candidate.scope notin {csProject, csGlobal, csTechnical}:
      warnings.add("Project fact should not have personal scope")
      decision = mwdAskUser
      reason = "Scope mismatch, asking user to confirm project fact"
    else:
      decision = mwdAllow
      reason = "Valid project fact"
  elif candidate.kind == mckTechnicalDecision:
    if candidate.scope == csPersonal:
      warnings.add("Technical decision stored as personal instead of technical/project")
      decision = mwdAskUser
      reason = "Scope mismatch"
    else:
      decision = mwdAllow
      reason = "Valid technical decision"
  elif candidate.kind in {mckPreference, mckHabit}:
    if candidate.confidence > 0.8:
      decision = mwdAllow
      reason = "High confidence user preference/habit"
    else:
      decision = mwdAskUser
      reason = "Low confidence user preference, needs confirmation"
  elif candidate.kind == mckEpisodic:
    decision = mwdEphemeralOnly
    reason = "Episodic facts are ephemeral by default"
  else:
    decision = mwdAskUser
    reason = "Unknown or ambiguous intent"

  MemoryWriteGateResult(
    decision: decision,
    candidate: candidate,
    warnings: warnings,
    reason: reason
  )
