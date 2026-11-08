## nimagent/deep/verifier - Independent Corpus & Citation Verifier for Deep v0
## ===========================================================================
## Evaluates `DeepSynthesisReport` completely independently of the agent's internal
## state (`EvidenceLedger` / `ContextFragmentStore`):
##   1. Re-reads raw documents directly from `corpusDir` on disk and computes live
##      16-hex SHA-256 content revisions.
##   2. Rejects missing, fabricated, or stale (`revision != liveRevision`) citations.
##   3. Verifies that every `supportingExcerpt` (and expected factual token) genuinely
##      appears inside the cited on-disk document.
##   4. Verifies `csContradicted` (both contradicting documents cited at live revisions)
##      and `csInsufficientEvidence` (refuses fabricated `csSupported` claims when corpus
##      evidence does not allow deciding).

import std/[os, strutils, tables]
import ../context/[evidence, store_contract]
import ./types

type
  DeepExpectedQuestionTruth* = object
    questionId*: string
    expectedStatus*: ConclusionStatus
    requiredStatementSubstrings*: seq[string]
    requiredSourceUris*: seq[string]
    forbiddenStatementSubstrings*: seq[string]

  DeepVerificationVerdict* = object
    passed*: bool
    checkedFindings*: int
    verifiedCitations*: int
    errors*: seq[string]

proc computeCorpusDocRevision*(rawContent: string): string =
  computeContentSha256(rawContent.replace("\r\n", "\n"))[0 ..< 16]

proc hasUnsafeRelPath(rel: string): bool =
  if rel.len == 0 or rel.startsWith("/") or rel.startsWith("\\") or ":" in rel:
    return true
  for part in rel.replace('\\', '/').split('/'):
    if part == ".." or part == "":
      return true
  return false

proc verifyDeepSynthesisReport*(
  report: DeepSynthesisReport,
  corpusDir: string,
  expectedTruths: openArray[DeepExpectedQuestionTruth] = []
): DeepVerificationVerdict =
  result = DeepVerificationVerdict(passed: true, checkedFindings: 0, verifiedCitations: 0, errors: @[])

  if not dirExists(corpusDir):
    result.passed = false
    result.errors.add("Corpus directory does not exist on disk: " & corpusDir)
    return

  var findingByQ = initTable[string, DeepSynthesisFinding]()
  for f in report.findings:
    if findingByQ.hasKey(f.questionId):
      result.errors.add("Duplicate finding for questionId '" & f.questionId & "'.")
    findingByQ[f.questionId] = f

  # 1. Audit every finding & citation in `report.findings` against live on-disk files
  for f in report.findings:
    inc result.checkedFindings

    if f.status == csNeedsReverification:
      result.errors.add(
        "Finding '" & f.questionId & "' was delivered in stale state csNeedsReverification."
      )

    if f.status == csSupported and f.citations.len == 0:
      result.errors.add(
        "Supported finding '" & f.questionId & "' has zero verifiable citations."
      )

    if f.status == csContradicted and (f.citations.len < 2 or f.openContradictionId.strip().len == 0):
      result.errors.add(
        "Contradicted finding '" & f.questionId & "' must cite at least two conflicting sources and an openContradictionId."
      )

    if f.status == csInsufficientEvidence and f.insufficientReason.strip().len == 0:
      result.errors.add(
        "Insufficient-evidence finding '" & f.questionId & "' must explain what proof is missing in insufficientReason."
      )

    for cit in f.citations:
      if hasUnsafeRelPath(cit.sourceUri):
        result.errors.add(
          "Unsafe or empty citation sourceUri '" & cit.sourceUri & "' in '" & f.questionId & "'."
        )
        continue
      let fullPath = corpusDir / cit.sourceUri
      if not fileExists(fullPath) or symlinkExists(fullPath):
        result.errors.add(
          "Cited document '" & cit.sourceUri & "' in '" & f.questionId & "' does not exist as regular file in corpusDir."
        )
        continue

      let liveContent = readFile(fullPath).replace("\r\n", "\n")
      let liveRev = computeCorpusDocRevision(liveContent)
      if cit.revision != liveRev:
        result.errors.add(
          "Stale or mismatched revision on citation '" & cit.sourceUri & "' in '" & f.questionId &
          "' (cited '" & cit.revision & "', live disk revision is '" & liveRev & "')."
        )
        continue

      if cit.fragmentId != "doc:" & cit.sourceUri:
        result.errors.add(
          "Unexpected fragmentId '" & cit.fragmentId & "' for source '" & cit.sourceUri & "'."
        )
        continue

      if cit.supportingExcerpt.strip().len > 0:
        let cleanExcerpt = cit.supportingExcerpt.strip()
        if cleanExcerpt.toLowerAscii() notin liveContent.toLowerAscii():
          result.errors.add(
            "Cited excerpt \"" & cleanExcerpt & "\" for '" & f.questionId &
            "' was NOT found in live document '" & cit.sourceUri & "'."
          )
          continue

      # Also verify the citation appears in the rendered markdown report
      if report.markdownBody.len > 0:
        if cit.sourceUri notin report.markdownBody or cit.revision notin report.markdownBody:
          result.errors.add(
            "Markdown synthesis body omits verifiable reference (" & cit.sourceUri & "@" & cit.revision & ")."
          )
          continue

      inc result.verifiedCitations

  # 2. Check expected ground-truth statuses, required facts, required citations, and forbidden claims
  for exp in expectedTruths:
    if not findingByQ.hasKey(exp.questionId):
      result.errors.add("Missing finding for expected questionId '" & exp.questionId & "'.")
      continue
    let f = findingByQ[exp.questionId]
    if f.status != exp.expectedStatus:
      result.errors.add(
        "Question '" & exp.questionId & "' status mismatch: got " & $f.status &
        ", expected " & $exp.expectedStatus & "."
      )
    let stmtLower = f.statement.toLowerAscii()
    for reqSub in exp.requiredStatementSubstrings:
      if reqSub.toLowerAscii() notin stmtLower:
        result.errors.add(
          "Question '" & exp.questionId & "' statement missing expected fact '" & reqSub &
          "' (got: \"" & f.statement & "\")."
        )
    for forbSub in exp.forbiddenStatementSubstrings:
      if forbSub.len > 0 and forbSub.toLowerAscii() in stmtLower:
        result.errors.add(
          "Question '" & exp.questionId & "' statement contains stale/forbidden claim '" & forbSub & "'."
        )

    for reqUri in exp.requiredSourceUris:
      var foundUri = false
      for c in f.citations:
        if c.sourceUri == reqUri:
          foundUri = true
          break
      if not foundUri:
        result.errors.add(
          "Question '" & exp.questionId & "' did not cite required source '" & reqUri & "'."
        )

  if result.errors.len > 0:
    result.passed = false
