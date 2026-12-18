proc buildManifestJournalAttributes*(manifest: ContextManifest, stepName: string = ""): JsonNode =
  ## Builds a safe metadata-only JSON payload for `ExecutionJournal` (`jekContextBuilt` /
  ## `jekInferenceCompleted`) containing exact fragment refs, revisions, ranges, reasons,
  ## and token budgets WITHOUT copying raw prompts, file contents, or sensitive logs.
  var incSummary = newJArray()
  for f in manifest.includedFragments:
    incSummary.add(%*{
      "contributorId": f.contributorId,
      "fragmentId": f.fragmentId,
      "sourceUri": f.sourceUri,
      "revision": f.revision,
      "scope": f.scope,
      "lines": $f.startLine & ".." & $f.endLine & "/" & $f.totalLines,
      "artifactId": f.artifactId,
      "reason": f.selectionReason,
      "estimatedTokens": f.estimatedTokens,
      "isContradiction": f.isContradiction
    })
  var omSummary = newJArray()
  for o in manifest.omittedFragments:
    omSummary.add(%*{
      "contributorId": o.contributorId,
      "fragmentId": o.fragmentId,
      "sourceUri": o.sourceUri,
      "revision": o.revision,
      "scope": o.scope,
      "reason": o.omissionReason,
      "estimatedTokens": o.estimatedTokens
    })
  %*{
    "stepName": stepName,
    "roleId": manifest.roleId, "roleRevision": manifest.roleRevision,
    "catalogueLayout": (if manifest.catalogueLayout == nil: newJNull() else: manifest.catalogueLayout),
    "cognition": (if manifest.cognition == nil: newJNull() else: manifest.cognition),
    "decisionId": manifest.decisionId,
    "decisionPurpose": manifest.decisionPurpose,
    "decisionMode": manifest.decisionMode,
    "inferenceActionId": manifest.inferenceActionId,
    "policyId": manifest.policyId,
    "indispensableTokens": manifest.indispensableTokens,
    "toolsSchemaTokens": manifest.toolsSchemaTokens,
    "estimatedPromptTokens": manifest.estimatedPromptTokens,
    "usableInputBudget": manifest.usableInputBudget,
    "reservedOutputTokens": manifest.reservedOutputTokens,
    "budgetFailureCode": manifest.budgetFailureCode,
    "selectedTools": manifest.selectedToolNames,
    "omittedTools": manifest.omittedToolNames,
    "includedFragments": incSummary,
    "omittedFragments": omSummary,
    "openContradictionIds": manifest.openContradictionIds,
    "staleConclusionIds": manifest.staleConclusionIds,
    "artifactRefs": manifest.artifactRefs
  }
