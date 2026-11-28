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

import std/[os, options, strutils, tempfiles]
import nimagent/workspace/[types, fingerprint, patch_guard]

block appliedPatchObservation:
  let root = createTempDir("confirmed-patch-", "")
  defer: removeDir(root)
  let repo = root / "repo"
  createDir(repo)
  doAssert runGit(repo, ["init", "-q"]).exitCode == 0
  writeFile(repo / "count", "40\n")
  doAssert runGit(repo, ["add", "count"]).exitCode == 0
  doAssert runGit(repo, ["-c", "user.name=fixture", "-c", "user.email=fixture@example.invalid",
    "commit", "-qm", "fixture"]).exitCode == 0
  let mandate = WorkspaceMandate(repoPath: repo, worktreePath: repo,
    baseCommit: runGit(repo, ["rev-parse", "HEAD"]).output.strip,
    buildRootPath: root / "build", modifiableFiles: @["count"])
  let patch = "diff --git a/count b/count\n--- a/count\n+++ b/count\n@@ -1 +1 @@\n-40\n+42\n"
  let inspected = inspectUnifiedPatch(patch, repo, mandate.baseCommit, mandate.modifiableFiles)
  doAssert inspected.verdict == pvkValid
  let preview = computeExpectedPostPatchFingerprint(mandate, patch)
  doAssert preview.ok, preview.error
  doAssert confirmAppliedPatch(mandate, patch, inspected.patchSha256, preview.fingerprint).isNone
  doAssert runGit(repo, ["apply", "-"], stdinData = patch).exitCode == 0
  let observed = confirmAppliedPatch(mandate, patch, inspected.patchSha256, preview.fingerprint)
  doAssert observed.isSome and observed.get.touchedPaths == @["count"]
  doAssert confirmAppliedPatch(mandate, patch & "\n", inspected.patchSha256, preview.fingerprint).isNone
  writeFile(repo / "count", "43\n")
  doAssert confirmAppliedPatch(mandate, patch, inspected.patchSha256, preview.fingerprint).isNone
  doAssert readFile(repo / "count") == "43\n"
