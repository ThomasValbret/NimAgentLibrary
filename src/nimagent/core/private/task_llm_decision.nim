proc looksLikeBareDiffOrCodeBlock(raw: string): bool =
  if raw.contains("diff --git ") or
     (raw.contains("--- a/") and raw.contains("+++ b/")) or
     raw.startsWith("@@ ") or raw.contains("\n@@ ") or
     raw.contains("```diff") or raw.contains("```patch") or raw.contains("```nim"):
    return true
  return false

proc makeBoundedFormatSuspend(
  kind: LlmDecisionDecodeKind,
  shortReason: string,
  resp: Message,
  defaultStepName: string,
  policyId: string
): PolicyDecision =
  var preview = resp.content.strip().replace("\n", " ")
  if preview.len > 160:
    preview = preview[0 ..< 160] & "..."
  let reasonMsg =
    "LLM response did not contain a valid tool call or structured decision [" &
    $kind & ": " & shortReason & "]" &
    (if preview.len > 0: " (preview: " & preview & ")" else: "")
  let dataNode = %*{
    "decisionDecodeKind": $kind,
    "decisionDecodeReason": shortReason,
    "finishReason": resp.finishReason,
    "stepName": defaultStepName
  }
  decideSuspend(
    code = "uninterpretable_llm_decision",
    reason = reasonMsg,
    stepName = defaultStepName,
    data = dataNode,
    policyId = policyId,
    source = dsLLM
  )

proc decodeLlmDecisionPayload*(
  procedure: Procedure,
  view: TaskStateView,
  resp: Message,
  defaultStepName: string,
  policyId: string,
  normalization = defaultConfig().normalizationSettings
): LlmDecisionDecodeResult =
  let isTruncatedByLength = isTruncatedFinishReason(resp.finishReason)
  let recoverEnvelopes = normalization.enabled and normalization.level == nlEnvelope
  if isTruncatedByLength:
    let sr = "Provider truncated the structured decision; effects withheld"
    return LlmDecisionDecodeResult(kind: lddkTruncatedOutput, recoverableFormatError: true,
      shortReason: sr, decision: makeBoundedFormatSuspend(lddkTruncatedOutput, sr,
        resp,defaultStepName,policyId))
  if resp.content.len > normalization.maxBytes or
      (resp.toolCalls.len == 1 and resp.toolCalls[0].arguments.len > normalization.maxBytes):
    let sr = "Structured decision exceeds the configured byte ceiling"
    return LlmDecisionDecodeResult(kind: lddkInvalidJson, recoverableFormatError: true,
      shortReason: sr, decision: makeBoundedFormatSuspend(lddkInvalidJson, sr,
        resp,defaultStepName,policyId))

  proc parseDecisionArguments(raw: string): JsonNode =
    # The decoder knows only the object representation. Dispatch still checks the
    # actual selected tool schema, authority and guards before an effect.
    var rules = defaultFinalNormalization(normalization.level)
    rules.maxBytes = normalization.maxBytes
    let normalized = normalizeFinalObject(raw, %*{"type":"object"}, rules)
    if normalized.refusal.len > 0:
      raise newException(ValueError, normalized.refusal)
    parseStrictObject(normalized.text)

  # 1. Native tool-calling response from provider
  if resp.toolCalls.len > 0:
    if resp.toolCalls.len > 1:
      let sr = "Multiple native tool calls (" & $resp.toolCalls.len & ") returned for a single-action decision"
      return LlmDecisionDecodeResult(
        kind: lddkAmbiguousDecision,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
      )

    let tc = resp.toolCalls[0]
    let cleanToolName = tc.name.strip()
    if cleanToolName.len == 0:
      let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidToolArguments
      let sr =
        if isTruncatedByLength: "Native tool call truncated before tool name completed"
        else: "Native tool call missing non-empty tool name"
      return LlmDecisionDecodeResult(
        kind: fk,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
      )

    var argsNode = newJObject()
    if tc.arguments.strip().len > 0:
      try:
        argsNode = parseDecisionArguments(tc.arguments)
      except CatchableError as e:
        if isTruncatedByLength:
          let sr = "Native tool call arguments truncated at output token limit (finish_reason=length)"
          return LlmDecisionDecodeResult(
            kind: lddkTruncatedOutput,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkTruncatedOutput, sr, resp, defaultStepName, policyId)
          )
        let sr = "Invalid JSON arguments in LLM tool call '" & cleanToolName & "'"
        return LlmDecisionDecodeResult(
          kind: lddkInvalidToolArguments,
          recoverableFormatError: true,
          shortReason: sr,
          decision: decideFail(
            ekValidation,
            sr & ": " & e.msg,
            stepName = defaultStepName,
            policyId = policyId,
            source = dsLLM
          )
        )
      if argsNode == nil or argsNode.kind != JObject:
        let sr = "Arguments for native tool call '" & cleanToolName & "' must be a JSON object"
        return LlmDecisionDecodeResult(
          kind: lddkInvalidToolArguments,
          recoverableFormatError: true,
          shortReason: sr,
          decision: makeBoundedFormatSuspend(lddkInvalidToolArguments, sr, resp, defaultStepName, policyId)
        )

    let matchedStep = resolveApplicableStepForTool(procedure, view, cleanToolName, defaultStepName)
    return LlmDecisionDecodeResult(
      kind: lddkValid,
      recoverableFormatError: false,
      shortReason: "",
      decision: decideExecuteTool(
        ProposedToolAction(
          stepName: matchedStep,
          toolName: cleanToolName,
          arguments: argsNode,
          rationale: resp.content
        ),
        policyId = policyId,
        source = dsLLM
      )
    )

  # 2. Text / JSON / `<tool_call>` payload in `resp.content`
  let rawTrimmed = resp.content.strip()
  if rawTrimmed.len == 0:
    let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkEmptyResponse
    let sr =
      if isTruncatedByLength: "Assistant output truncated with empty content (finish_reason=length)"
      else: "Assistant returned an empty response"
    return LlmDecisionDecodeResult(
      kind: fk,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
    )

  let tagOpen = if recoverEnvelopes: rawTrimmed.find("<tool_call>") else: -1
  let tagClose = if tagOpen >= 0: rawTrimmed.find("</tool_call>", tagOpen + 11) else: -1
  if tagOpen >= 0 and tagClose < 0:
    let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidJson
    let sr =
      if isTruncatedByLength: "Unclosed <tool_call> block truncated at output token limit"
      else: "Unclosed <tool_call> tag without matching </tool_call>"
    return LlmDecisionDecodeResult(
      kind: fk,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
    )
  if tagClose > tagOpen and rawTrimmed.find("<tool_call>", tagClose + 12) >= 0:
    let sr = "Multiple <tool_call> blocks returned for a single-action decision"
    return LlmDecisionDecodeResult(
      kind: lddkAmbiguousDecision,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
    )

  var candidatePayloads: seq[string] = @[]
  if tagOpen >= 0 and tagClose > tagOpen:
    candidatePayloads.add(stripJsonCodeFence(rawTrimmed[tagOpen + 11 ..< tagClose]))
  let cleaned = if recoverEnvelopes: stripJsonCodeFence(rawTrimmed) else: rawTrimmed
  if recoverEnvelopes and cleaned.startsWith("["):
    try:
      let arrNode = parseStrictValue(cleaned)
      if arrNode.kind == JArray:
        if arrNode.len > 1:
          let sr = "Multiple actions (" & $arrNode.len & ") in JSON array for a single-action decision"
          return LlmDecisionDecodeResult(
            kind: lddkAmbiguousDecision,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
          )
        elif arrNode.len == 1 and arrNode[0].kind == JObject:
          candidatePayloads.add($arrNode[0])
        else:
          let sr = "JSON array does not contain a valid single tool-call object"
          return LlmDecisionDecodeResult(
            kind: lddkAmbiguousDecision,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
          )
    except CatchableError:
      let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidJson
      let sr =
        if isTruncatedByLength: "JSON array truncated at output token limit"
        else: "Malformed JSON array in assistant decision"
      return LlmDecisionDecodeResult(
        kind: fk,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
      )

  if cleaned.len > 0:
    candidatePayloads.add(cleaned)
  if recoverEnvelopes and not cleaned.startsWith("{") and not looksLikeBareDiffOrCodeBlock(rawTrimmed):
    let firstBrace = rawTrimmed.find('{')
    let lastBrace = rawTrimmed.rfind('}')
    if firstBrace >= 0 and lastBrace > firstBrace:
      candidatePayloads.add(rawTrimmed[firstBrace .. lastBrace])

  var sawJsonCandidate = false
  var specificKind = lddkProseOnly
  var specificReason = ""

  proc parseArgsObject(rawField: JsonNode, tName: string): tuple[ok: bool, node: JsonNode, reason: string] =
    if rawField == nil or rawField.kind == JNull:
      return (true, newJObject(), "")
    elif rawField.kind == JObject:
      return (true, rawField, "")
    elif rawField.kind == JString:
      let s = rawField.getStr().strip()
      if s.len == 0:
        return (true, newJObject(), "")
      try:
        let p = parseDecisionArguments(s)
        if p != nil and p.kind == JObject:
          return (true, p, "")
        return (false, nil, "Field 'arguments' for tool '" & tName & "' must decode to a JSON object")
      except CatchableError:
        return (false, nil, "Malformed JSON string in 'arguments' for tool '" & tName & "'")
    else:
      return (false, nil, "Field 'arguments' for tool '" & tName & "' must be a JSON object, got " & $rawField.kind)

  for cand in candidatePayloads:
    if not cand.startsWith("{"):
      continue
    sawJsonCandidate = true
    try:
      let node = parseStrictValue(cand)
      if node.kind != JObject:
        continue

      # 2a. Explicit task-runtime decision envelope (`{"decision": "execute_tool", ...}`)
      if node.hasKey("decision"):
        let decStr = node{"decision"}.getStr("").strip().toLowerAscii()
        let stepStr = node{"step"}.getStr(defaultStepName)
        case decStr
        of "execute_tool", "tool":
          let tName = node{"tool"}.getStr(node{"name"}.getStr("")).strip()
          if tName.len == 0:
            specificKind = lddkInvalidToolArguments
            specificReason = "Missing non-empty 'tool' name in execute_tool decision"
            continue
          var tArgs = newJObject()
          if node.hasKey("arguments"):
            let argChk = parseArgsObject(node["arguments"], tName)
            if not argChk.ok:
              specificKind = lddkInvalidToolArguments
              specificReason = argChk.reason
              continue
            tArgs = argChk.node
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideExecuteTool(
              ProposedToolAction(
                stepName: stepStr,
                toolName: tName,
                arguments: tArgs,
                rationale: node{"reason"}.getStr("")
              ),
              policyId = policyId,
              source = dsLLM
            )
          )
        of "verify", "verify_result":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideVerifyResult(stepStr, policyId = policyId, source = dsLLM)
          )
        of "complete", "propose_complete":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideProposeComplete(
              summary = node{"reason"}.getStr("Completed via LLM policy"),
              primaryArtifactRef = view.getObservationStr("report_ref", ""),
              policyId = policyId,
              source = dsLLM
            )
          )
        of "suspend":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideSuspend(
              code = node{"code"}.getStr("llm_suspended"),
              reason = node{"reason"}.getStr("Suspended by LLM policy"),
              stepName = stepStr,
              policyId = policyId,
              source = dsLLM
            )
          )
        else:
          specificKind = lddkAmbiguousDecision
          specificReason = "Unrecognized 'decision' value '" & decStr & "'"
          continue

      # 2b. Hermes / Qwen / Ollama inline JSON tool call (`{"name": "tool", "arguments": {...}}` or `{"tool_calls": [...]}`)
      var inlineNode = node
      if node.hasKey("tool_calls"):
        if node["tool_calls"].kind != JArray or node["tool_calls"].len == 0:
          specificKind = lddkAmbiguousDecision
          specificReason = "Field 'tool_calls' does not contain a valid tool call entry"
          continue
        if node["tool_calls"].len > 1:
          specificKind = lddkAmbiguousDecision
          specificReason = "Multiple tool_calls entries (" & $node["tool_calls"].len & ") returned for a single-action decision"
          continue
        let firstTc = node["tool_calls"][0]
        if firstTc.kind == JObject:
          inlineNode = if firstTc.hasKey("function") and firstTc["function"].kind == JObject: firstTc["function"] else: firstTc
      elif node.hasKey("function") and node["function"].kind == JObject and not node.hasKey("name"):
        inlineNode = node["function"]

      let inlineToolName = inlineNode{"name"}.getStr(inlineNode{"tool"}.getStr("")).strip()
      let hasArgsKey = inlineNode.hasKey("arguments") or inlineNode.hasKey("parameters")
      if inlineToolName.len > 0 and (hasArgsKey or isKnownProcedureTool(procedure, inlineToolName)):
        var parsedArgs = newJObject()
        if hasArgsKey:
          let rawArgsField =
            if inlineNode.hasKey("arguments"): inlineNode["arguments"]
            else: inlineNode["parameters"]
          let argChk = parseArgsObject(rawArgsField, inlineToolName)
          if not argChk.ok:
            specificKind = lddkInvalidToolArguments
            specificReason = argChk.reason
            continue
          parsedArgs = argChk.node

        let matchedStep = resolveApplicableStepForTool(procedure, view, inlineToolName, defaultStepName)
        return LlmDecisionDecodeResult(
          kind: lddkValid,
          recoverableFormatError: false,
          shortReason: "",
          decision: decideExecuteTool(
            ProposedToolAction(
              stepName: matchedStep,
              toolName: inlineToolName,
              arguments: parsedArgs,
              rationale: ""
            ),
            policyId = policyId,
            source = dsLLM
          )
        )

      specificKind = lddkAmbiguousDecision
      specificReason = "JSON object lacks a valid structured tool call ('name' + 'arguments') or decision envelope"
    except CatchableError:
      if isTruncatedByLength:
        specificKind = lddkTruncatedOutput
        specificReason = "JSON decision truncated at output token limit (finish_reason=length)"
      elif specificKind == lddkProseOnly:
        specificKind = lddkInvalidJson
        specificReason = "Malformed or incomplete JSON decision payload"

  var finalKind = specificKind
  var finalReason = specificReason
  if finalKind in {lddkAmbiguousDecision, lddkInvalidToolArguments, lddkTruncatedOutput}:
    discard
  elif isTruncatedByLength:
    finalKind = lddkTruncatedOutput
    finalReason = "Assistant output truncated at token limit before structured decision completed"
  elif looksLikeBareDiffOrCodeBlock(rawTrimmed) and not rawTrimmed.startsWith("{") and tagOpen < 0:
    finalKind = lddkBareDiff
    finalReason = "Assistant returned a bare diff or fenced code block instead of a structured tool call"
  elif sawJsonCandidate or rawTrimmed.startsWith("{") or tagOpen >= 0:
    finalKind = lddkInvalidJson
    if finalReason.len == 0:
      finalReason = "Malformed or incomplete JSON decision payload"
  else:
    finalKind = lddkProseOnly
    finalReason = "Assistant returned natural-language prose without any structured tool call"

  return LlmDecisionDecodeResult(
    kind: finalKind,
    recoverableFormatError: true,
    shortReason: finalReason,
    decision: makeBoundedFormatSuspend(finalKind, finalReason, resp, defaultStepName, policyId)
  )

proc parseLlmDecisionPayload*(
  procedure: Procedure,
  view: TaskStateView,
  resp: Message,
  defaultStepName: string,
  policyId: string
): PolicyDecision =
  decodeLlmDecisionPayload(procedure, view, resp, defaultStepName, policyId).decision

const
  ## Durable lifecycle of the single decision-format reformulation (`decision_format_retry_state`):
  ##   planned  - scheduled after an invalid response; NO reservation established, nothing sent
  ##   reserved - reservation persisted together with the global inference reservation, BEFORE `generate`
  ##   answered - the provider returned and receipt was persisted; the decode outcome is NOT yet persisted
  ##              (the response body is never stored, so it cannot be recovered after a crash)
  ##   decoded  - the response was decoded in this process; its outcome is persisted by the branch taken
  ##   consumed - the operator explicitly relaunched after an unresolved reformulation (right consumed)
  FormatRetryStatePlanned* = "planned"
  FormatRetryStateReserved* = "reserved"
  FormatRetryStateAnswered* = "answered"
  FormatRetryStateDecoded* = "decoded"
  FormatRetryStateConsumed* = "consumed"
  FormatRetryUnresolvedCode* = "format_retry_reservation_unresolved"
  FormatRetryResponseUnrecoverableCode* = "format_retry_response_unrecoverable"

proc formatRetryDecisionKey*(stepName: string, toolCallsUsed: int): string =
  ## Stable logical identity of a decision across invalid responses, reformulations and resumes.
  ## Unlike the per-attempt manifest `decisionId`, it only changes once a tool action
  ## (executed or refused) has been recorded, i.e. for a later independent decision.
  stepName & "@tc" & $toolCallsUsed

proc formatRetryUnresolvedReason(view: TaskStateView, toolCallsUsed: int): string =
  ## Non-empty when a previous process may have sent the reformulation without its outcome being
  ## persisted, so that sending it again could duplicate it:
  ##   "reservation_without_response"  - durable reservation, no recorded response
  ##   "response_received_not_decoded" - response receipt persisted but its decode outcome was not
  ##                                     (the body is not stored: unrecoverable)
  ##   "legacy_active_retry"           - pre-reservation state with an active retry (sent or not: unknown)
  ## A stale reservation followed by later tool actions belongs to an older decision: not unresolved.
  let st = view.getObservationStr("decision_format_retry_state", "")
  if st == FormatRetryStateReserved or st == FormatRetryStateAnswered:
    let reservation = view.getObservation("decision_format_retry_reservation")
    let sameDecision =
      reservation.kind != JObject or not reservation.hasKey("toolCallsUsed") or
      reservation{"toolCallsUsed"}.getInt(-1) == toolCallsUsed
    if sameDecision:
      return (if st == FormatRetryStateAnswered: "response_received_not_decoded"
              else: "reservation_without_response")
    return ""
  if st.len == 0 and view.getObservationBool("decision_format_retry_active", false):
    return "legacy_active_retry"
  ""

