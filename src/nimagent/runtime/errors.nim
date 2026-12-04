## nimagent - Runtime Errors
## Unified error handling for the framework.

import std/[strformat, strutils, json, locks]
import ../utils/async_compat

type
  ErrorKind* = enum
    ekNone
    ekIO              ## Input/output error
    ekNetwork         ## Network error
    ekTimeout         ## Request or execution timeout
    ekParse           ## Parsing error
    ekValidation      ## Schema or argument validation error
    ekSecurity        ## Security policy or HITL denial
    ekLLM             ## LLM provider error
    ekTool            ## Tool execution error
    ekConfig          ## Configuration error
    ekEmbedding       ## Embedding error
    ekSearch          ## Vector search error
    ekMemory               ## Memory management error
    ekStorage              ## Durable storage or artifact error
    ekProviderUnavailable  ## LLM provider unreachable, timed out, or 5xx unavailable
    ekCheckpoint           ## Incompatible or incomplete task checkpoint package
    ekUnknown

  StorageError* = object of IOError
    ## Raised explicitly when durable storage, locking, sync, or recovery fails.

  ToolOutcomeUnknownError* = object of CatchableError
    ## A request may have produced an effect; no completed/failed receipt exists.
    ## Preserve the journal's started-indeterminate action; never retry implicitly.

  ToolEffectNotStartedError* = object of CatchableError
    ## Trusted native adapter certifies the effect was never attempted.
    ## Only raise at a pre-mutation refusal; never translate a generic error.
    ## Prepared/verified contracts must still use their own skip/proof protocol.

  SessionHookError* = object of IOError
  RunCancelledError* = object of CatchableError
  ToolCallBudgetExhaustedError* = object of CatchableError

  ModelSuitabilityError* = object of ValueError
    ## Fail-fast preflight: model is unfit for the requested behaviour (0 tokens).
    reason*: string ## Stable machine code (tool_calling, context_window, unsupervised_jobs)

  RunCancellation* = ref object
    poll: proc():bool {.closure.}
    requested: bool
    lock: Lock

  ProviderUnavailableError* = object of IOError
    ## Raised when an LLM provider is unreachable, overloaded, or unavailable.
    providerName*: string
    statusCode*: int

  CheckpointErrorKind* = enum
    ckMalformedPackage
    ckUnsupportedVersion
    ckUnknownProcedure
    ckIncompatibleProcedureVersion
    ckMissingTool
    ckMissingArtifact
    ckInvalidArtifactPath
    ckInconsistentState
    ckSessionMismatch
    ckProjectedIncomplete ## Diagnostic-projected journal lacks fields required for operational resume

  CheckpointCompatibilityError* = object of ValueError
    ## Raised prior to any tool execution when importing an incompatible or incomplete checkpoint.
    kind*: CheckpointErrorKind

  AppError* = object
    kind*: ErrorKind
    message*: string
    context*: string
    sourceError*: string

const
  SqlProjectedIncompleteCode* = "sql_projected_incomplete"
  ## Raised when SQL journal events were written with `demMetadata` and cannot
  ## supply tool arguments / free-text needed for indeterminate-action resume.

proc newRunCancellation*(poll:proc():bool {.closure.} = nil): RunCancellation =
  new(result)
  result.poll = poll
  initLock(result.lock)

proc requestCancellation*(token: RunCancellation) =
  ## Request only. A running Future must drain before a caller confirms stopped.
  if token != nil:
    withLock token.lock: token.requested = true

proc cancellationRequested*(token: RunCancellation): bool =
  if token == nil: return false
  withLock token.lock: result = token.requested
  if not result and token.poll != nil: result = token.poll()

proc raiseIfCancelled*(token: RunCancellation) =
  if token.cancellationRequested():
    raise newException(RunCancelledError, "Runtime cancellation requested; no new inference or tool effect permitted.")

proc newAppError*(kind: ErrorKind, message: string, context: string = ""): AppError =
  AppError(kind: kind, message: message, context: context)

proc wrapException*(e: ref Exception, context: string, defaultKind: ErrorKind = ekUnknown): AppError =
  ## Converts a Nim exception into an AppError with category detection.
  let msg = e.msg
  let lower = msg.toLowerAscii()
  var kind = defaultKind

  if "timed out" in lower or "timeout" in lower:
    kind = ekTimeout
  elif "security" in lower or "forbidden" in lower or "traversal" in lower or "injection" in lower:
    kind = ekSecurity
  elif "json" in lower or "parse" in lower:
    kind = ekParse
  elif "http" in lower or "connection" in lower or "network" in lower:
    kind = ekNetwork
  elif "io" in lower or "file" in lower:
    kind = ekIO
  elif "embed" in lower:
    kind = ekEmbedding
  elif "llm" in lower or "api" in lower:
    kind = ekLLM

  AppError(kind: kind, message: fmt"Error in {context}", context: context, sourceError: msg)

proc formatError*(err: AppError): string =
  let ctx = if err.context.len > 0: fmt" [{err.context}]" else: ""
  let src = if err.sourceError.len > 0: fmt" : {err.sourceError}" else: ""
  fmt"{err.message}{ctx}{src}"

proc toJsonError*(err: AppError): JsonNode =
  %*{
    "error": true,
    "kind": $err.kind,
    "message": err.message,
    "context": err.context,
    "source": err.sourceError
  }

proc raiseConfigError*(message: string) =
  raise newException(ValueError, "Configuration: " & message)

proc raiseStorageError*(message: string) {.noreturn.} =
  raise newException(StorageError, message)

proc raiseProviderUnavailable*(
  message: string,
  providerName: string = "",
  statusCode: int = 503
) {.noreturn.} =
  var err = newException(ProviderUnavailableError, message)
  err.providerName = providerName
  err.statusCode = statusCode
  raise err

proc raiseCheckpointError*(kind: CheckpointErrorKind, message: string) {.noreturn.} =
  var err = newException(CheckpointCompatibilityError, message)
  err.kind = kind
  raise err

proc isProviderUnavailable*(e: ref Exception): bool =
  ## Identifies genuine LLM provider unavailability (distinct from StorageError,
  ## security/permission denials, argument validation errors, or tool errors).
  if e == nil or (e of StorageError) or (e of CheckpointCompatibilityError):
    return false
  if e of ProviderUnavailableError:
    return true
  let lower = e.msg.toLowerAscii()
  for marker in [
    "provider unavailable",
    "service unavailable",
    "connection refused",
    "network unreachable",
    "timed out",
    "timeout",
    "502 bad gateway",
    "503 ",
    "504 gateway",
    "529 ",
    "overloaded"
  ]:
    if marker in lower:
      return true
  return false

# ── Async-safe wrappers ──

proc catchAsync*(context: string, body: proc(): Future[string] {.async.}): Future[string] {.async.} =
  try:
    return await body()
  except Exception as e:
    let err = wrapException(e, context)
    return "Error: " & formatError(err)

proc wrapToolAction*(context: string, impl: proc(): Future[string] {.async.}): Future[string] {.async.} =
  try:
    return await impl()
  except Exception as e:
    return "Error executing '" & context & "': " & e.msg
