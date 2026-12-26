## nimagent - Typed agent run outcomes (`RunResult`)
## =================================================
## Single source of truth for completed / partial / blocked / suspended / failed
## outcomes of the normal agent execution path (`run`, `chat`, `execute`,
## `runStream`, `runResult`). Distinct from procedural `TaskRunResult`.
##
## `RunResult.usage.isReported` is true when at least one adapter in the run
## supplied usage counters (including explicit zeros). Providers that omit usage
## leave `isReported = false`; do not treat absent usage as a reported zero.

import std/[strutils, json]
import ../messages

const
  RunCodeOutputTruncated* = "output_truncated"
  RunCodeSessionHookFailed* = "session_hook_failed"
  RunCodeInferenceBlocked* = "inference_blocked"
  RunCodeMaxSteps* = "max_steps_reached"
  RunCodeFinalizationToolCall* = "finalization_tool_call_refused"
  RunCodeReadStagnation* = "repeated_read_observations"
  RunCodeIndispensableBudget* = "indispensable_context_exceeds_budget"
  RunCodeProviderSendExhausted* = "provider_send_registry_exhausted"
  RunCodeProviderMissing* = "provider_missing"
  RunCodeProviderError* = "provider_error"
  RunCodeProviderUnavailable* = "provider_unavailable"
  RunCodeSessionBusy* = "session_busy"
  RunCodeRequestOptionsUnsupported* = "request_options_unsupported"

type
  RunStatus* = enum
    rsCompleted  ## Final protocol answer, not an attestation of goal or artifact success.
    rsPartial    ## Provider signaled truncated output (`finish_reason=length`)
    rsBlocked    ## Hook / policy refused inference before send
    rsSuspended  ## Recoverable stop: step limit, budget, send registry
    rsFailed     ## Provider missing/unavailable/error (StorageError still propagates)

  FinalObjectStatus* = enum
    fosNotRequested, fosValidated, fosNormalized, fosRefused
  FinalObjectPresentation* = object
    status*: FinalObjectStatus
    text*: string ## Only populated on successful validation.
    code*: string ## Stable refusal code, never the input text.
    level*, contract*: string
    receipts*: seq[JsonNode]

  RunResult* = object
    status*: RunStatus
    text*: string            ## Model text when any was received
    code*: string            ## Stable motive code (empty on plain success)
    message*: string         ## Diagnostic / legacy-facing message
    runId*: string
    manifestId*: string      ## Manifest of the phase that explains the outcome
    usage*: TokenUsage       ## Per-execution usage; `isReported` distinguishes absent vs zero
    checkpointId*: string    ## Set only when a checkpoint for this runId exists
    budgetReport*: bool     ## An explicit answer-only suspended report, not goal completion.
    finalObject*: FinalObjectPresentation ## Independent from protocol run status.

proc completedRun*(
  text: string,
  runId: string,
  manifestId: string = "",
  usage: TokenUsage = TokenUsage(),
  checkpointId: string = "",
  message: string = ""
): RunResult =
  RunResult(
    status: rsCompleted,
    text: text,
    code: "",
    message: (if message.len > 0: message else: text),
    runId: runId,
    manifestId: manifestId,
    usage: usage,
    checkpointId: checkpointId
  )

proc partialRun*(
  text: string,
  runId: string,
  manifestId: string = "",
  usage: TokenUsage = TokenUsage(),
  checkpointId: string = "",
  message: string = ""
): RunResult =
  RunResult(
    status: rsPartial,
    text: text,
    code: RunCodeOutputTruncated,
    message: (if message.len > 0: message else: "Output truncated by provider"),
    runId: runId,
    manifestId: manifestId,
    usage: usage,
    checkpointId: checkpointId
  )

proc blockedRun*(
  runId: string,
  code: string = RunCodeInferenceBlocked,
  message: string = "Inference blocked by hook",
  manifestId: string = "",
  usage: TokenUsage = TokenUsage(),
  checkpointId: string = ""
): RunResult =
  RunResult(
    status: rsBlocked,
    text: "",
    code: code,
    message: message,
    runId: runId,
    manifestId: manifestId,
    usage: usage,
    checkpointId: checkpointId
  )

proc suspendedRun*(
  code: string,
  message: string,
  runId: string,
  text: string = "",
  manifestId: string = "",
  usage: TokenUsage = TokenUsage(),
  checkpointId: string = ""
): RunResult =
  RunResult(
    status: rsSuspended,
    text: text,
    code: code,
    message: message,
    runId: runId,
    manifestId: manifestId,
    usage: usage,
    checkpointId: checkpointId
  )

proc failedRun*(
  code: string,
  message: string,
  runId: string,
  text: string = "",
  manifestId: string = "",
  usage: TokenUsage = TokenUsage(),
  checkpointId: string = ""
): RunResult =
  RunResult(
    status: rsFailed,
    text: text,
    code: code,
    message: message,
    runId: runId,
    manifestId: manifestId,
    usage: usage,
    checkpointId: checkpointId
  )

proc isTruncatedFinishReason*(finishReason: string): bool =
  finishReason.strip().toLowerAscii() in ["length", "max_tokens", "model_context_window_exceeded"]

proc isOpenAiStreamTurnComplete*(finishReason: string): bool =
  ## OpenAI Chat Completions SSE: a progressive turn is complete only when a
  ## non-empty finish_reason was observed (including tool_calls / stop).
  ## Transport EOF alone is not sufficient to authorize tool effects.
  finishReason.strip().len > 0

proc isProgressiveProtocolIncomplete*(protocol: string): bool =
  ## Adapter-authored incomplete markers. Prefer these over provider-name prefixes.
  case protocol.strip()
  of "openai_sse_incomplete", "anthropic_sse_incomplete", "gemini_sse_incomplete":
    true
  else:
    false

proc isIncompleteProgressiveTurn*(response: Message, streaming: bool): bool =
  ## Transport EOF is not a completed protocol turn. Adapters must mark incompleteness;
  ## the runtime withholds effects and definitive success when streaming and incomplete.
  if not streaming:
    return false
  if isProgressiveProtocolIncomplete(response.protocol):
    return true
  false

const RunCodeIncompleteStream* = "incomplete_stream"
const RunCodeStreamUnsupported* = "stream_unsupported"

proc presentedText*(r: RunResult): string =
  ## The historical model reply remains in r.text and session history.
  if r.status == rsCompleted and r.finalObject.status in {fosValidated, fosNormalized}:
    return r.finalObject.text
  r.text

proc finalObjectRefused*(r: RunResult): bool =
  r.status == rsCompleted and r.finalObject.status == fosRefused

proc runResultToLegacyString*(r: RunResult): string =
  ## Historical string adapters: success/partial text, empty blocked, Error:/limit prefixes.
  case r.status
  of rsCompleted:
    if r.finalObjectRefused:
      result = "Error: final object refused (" & r.finalObject.code & ")"
    else:
      result = r.presentedText
  of rsPartial:
    result = r.text
  of rsBlocked:
    result = ""
  of rsSuspended:
    if r.code == RunCodeMaxSteps:
      result = r.message
      if result.len == 0:
        result = "[Limit reached] " & r.text
    elif r.message.len > 0:
      result = r.message
    else:
      result = r.text
  of rsFailed:
    if r.message.startsWith("Error:"):
      result = r.message
    elif r.message.len > 0:
      result = "Error: " & r.message
    else:
      result = "Error: run failed"

proc outcomeAttribute*(status: RunStatus): string =
  case status
  of rsCompleted: "completed"
  of rsPartial: "partial"
  of rsBlocked: "blocked"
  of rsSuspended: "suspended"
  of rsFailed: "failed"
