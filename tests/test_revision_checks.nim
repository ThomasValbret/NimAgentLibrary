import std/json
import nimagent/workspace/verification

proc check(rev: string, passed: bool): JsonNode =
  %*{"preSourceFingerprint":rev,"postSourceFingerprint":rev,"worktreeExclusiveVerified":true,
    "status":(if passed: "ok" else: "failed"),"exitCode":(if passed: 0 else: 1)}

proc change(a,b: string): JsonNode =
  %*{"applied":true,"preSourceFingerprint":a,"postSourceFingerprint":b}

var s = RevisionChecks(initial:"A", current:"A")
s.recordCheck(check("A",false))
s.recordEdit(change("A","B"))
s.recordCheck(check("B",true))
doAssert s.verifiedRevision("B")
s.recordEdit(change("B","C"))
doAssert not s.verifiedRevision("C")
s.recordCheck(check("B",true))
doAssert not s.verifiedRevision("C")
var late = RevisionChecks(initial:"A",current:"A")
late.recordEdit(change("A","B"))
late.recordCheck(check("B",false))
late.recordCheck(check("B",true))
doAssert not late.verifiedRevision("B")
