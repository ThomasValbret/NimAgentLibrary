## Body-free export for hosts that enable agent.recordProviderAttempts.
import std/[json, options, tables]
import ./journal
import ../messages

proc providerAttemptReceipts*(journal: ExecutionJournal): seq[JsonNode] =
  ## Upsert by (sessionId, attemptId). Unfinished reservations remain uncertain.
  type Action = tuple[run, action: string]
  var rows = initOrderedTable[string, JsonNode]()
  var responses = initTable[Action, seq[string]]()
  var actionEvents = initTable[Action, JournalEventKind]()
  for ev in journal.events:
    let key: Action = (ev.runId, ev.actionId)
    if ev.kind in {jekInferenceCompleted, jekInferenceFailed, jekCompactionCompleted, jekCompactionFallback}:
      actionEvents[key] = ev.kind
    if ev.kind == jekProviderAttempt:
      let a = ev.attributes
      let id = a["attemptId"].getStr
      if not rows.hasKey(id):
        rows[id] = %*{"sessionId": journal.sessionId, "runId": ev.runId, "actionId": ev.actionId,
          "attemptId": id, "source": a{"source"}.getStr("http_transport"), "reservationId": a["reservationId"], "retry": a["retry"],
          "provider": a["provider"], "purpose": a["purpose"], "reserved": false,
          "outcome": "indeterminate", "httpCode": nil, "usage": nil}
      let row = rows[id]
      case a["phase"].getStr
      of "apReserved": row["reserved"] = %true
      of "apNotSent": row["outcome"] = %"not_sent"
      of "apResponse":
        let code = a["httpCode"].getInt
        row["outcome"] = %"http_response"
        row["httpCode"] = %code
        if code in 200..299: responses.mgetOrPut(key, @[]).add(id)
      else: discard
    elif ev.kind in {jekInferenceCompleted, jekCompactionCompleted}:
      let ids = responses.getOrDefault(key)
      if ids.len == 1:
        var usage = newJObject()
        for (counter, value) in [(ucInput, ev.usage.promptTokens), (ucOutput, ev.usage.completionTokens),
            (ucTotal, ev.usage.totalTokens), (ucCache, ev.usage.cacheTokens), (ucReasoning, ev.usage.reasoningTokens)]:
          if ev.usage.hasCounter(counter) and (ev.usage.counterPresence.isSome or value != 0):
            usage[$counter] = %value
        if usage.len > 0: rows[ids[0]]["usage"] = usage
  for row in rows.values:
    let key: Action = (row["runId"].getStr, row["actionId"].getStr)
    row["actionEvent"] = if key in actionEvents: %($actionEvents[key]) else: newJNull()
    result.add(row)
