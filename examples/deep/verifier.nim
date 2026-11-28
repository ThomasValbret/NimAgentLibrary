## Application-specific checks for the example's questions, findings and rendered report.
import std/[strutils, tables]
import nimagent/context/[corpus, evidence]
import ./types
export corpus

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

proc verifyDeepSynthesisReport*(
  report: DeepSynthesisReport,
  corpusDir: string,
  expectedTruths: openArray[DeepExpectedQuestionTruth] = []
): DeepVerificationVerdict =
  result = DeepVerificationVerdict(passed: true, checkedFindings: 0, verifiedCitations: 0, errors: @[])

  let rootRes = resolveAuthorizedCorpusRoot(corpusDir)
  if not rootRes.ok:
    result.passed = false
    result.errors.add(rootRes.reason)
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
      let check = verifyCorpusCitation(corpusDir,
        EvidenceDependency(fragmentId: cit.fragmentId, sourceUri: cit.sourceUri, requiredRevision: cit.revision),
        cit.supportingExcerpt, ["*"])
      if not check.ok:
        result.errors.add("Finding '" & f.questionId & "' rejected (" & check.code & "): " & check.reason)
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
