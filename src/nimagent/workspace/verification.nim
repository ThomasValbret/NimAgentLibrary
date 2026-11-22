## Evidence for a public reproduce/edit/check workflow, supplied by work tools.
import std/json

type RevisionChecks* = object
  initial*, current*, red*, green*: string
  edited*: bool
  broken: bool

proc recordEdit*(checks: var RevisionChecks, event: JsonNode) =
  if not event{"applied"}.getBool: return
  if event{"preSourceFingerprint"}.getStr != checks.current: checks.broken = true
  checks.edited = true
  checks.green = ""
  checks.current = event{"postSourceFingerprint"}.getStr

proc recordCheck*(checks: var RevisionChecks, event: JsonNode) =
  let rev = event{"postSourceFingerprint"}.getStr
  if rev.len == 0 or rev != checks.current or rev != event{"preSourceFingerprint"}.getStr or
      not event{"worktreeExclusiveVerified"}.getBool: return
  checks.green = ""
  case event{"status"}.getStr
  of "failed":
    if event{"exitCode"}.getInt(-1) == 1 and not checks.edited and rev == checks.initial:
      checks.red = rev
  of "ok":
    if checks.edited and event{"exitCode"}.getInt(-1) == 0: checks.green = rev
  else: discard

proc verifiedRevision*(checks: RevisionChecks, finalRevision: string): bool =
  finalRevision.len > 0 and not checks.broken and checks.edited and
    checks.red.len > 0 and checks.red == checks.initial and checks.green == finalRevision and
    checks.current == finalRevision
