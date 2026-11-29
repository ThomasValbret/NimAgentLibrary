## Host-owned attachment to a logical session. Journal before callbacks, close only after success.
import std/json
import ./errors
import ../core/runtime
import ../tools/composition_contract
import ../storage/backend
import ../utils/[async_compat, provider_send_registry]

type
  SessionBoundaryDispatch* = proc(input: HookInput, tool: string, args: JsonNode): Future[ChildResult] {.closure.}

proc hasSessionHooks*(agent: Agent): bool =
  agent.hooks.sessionCalls.len > 0

proc previousOpening(agent: Agent): tuple[id: string, phase: SessionPhase] =
  # Read the actual backing journal, including when the host supplied its own Session.
  let records = agent.storage.listRecords({srkJournalEvent})
  for i in countdown(records.high, 0):
    let ev = records[i].payload
    if ev{"sessionId"}.getStr != agent.session.sessionId: continue
    let kind = ev{"kind"}.getStr
    if kind in [$jekSessionOpened, $jekSessionClosing, $jekSessionClosed]:
      return (ev{"attributes","openingId"}.getStr,
        SessionPhase(if kind == $jekSessionClosed: sessionResume else: sessionRecover))
  if agent.session.recoveredStoredState or agent.session.entries.len > 0:
    return ("", SessionPhase(sessionResume))
  return ("", SessionPhase(sessionStart))

proc sessionBoundary*(agent: Agent, closing: bool, dispatch: SessionBoundaryDispatch,
                      lockOwner = "", taskId = ""): Future[bool] {.async.} =
  ## Returns true only to the caller that performed this transition.
  if not agent.hasSessionHooks and agent.sessionOpening.len == 0: return false
  if agent.storage.sessionTransition: raise newException(ValueError, "Session hook already in progress")
  if closing and agent.sessionOpening.len == 0: return false
  if not closing and agent.sessionOpening.len > 0: return false
  if agent.storage.closed or agent.journal.storage != agent.storage or
      agent.session.storage != agent.storage or agent.journal.sessionId != agent.session.sessionId:
    raise newException(ValueError, "Session hooks require the active session journal and open storage")
  let lockId = if lockOwner.len > 0: lockOwner else: newProviderSendId("session-boundary")
  if not agent.session.tryAcquireSessionRun(lockId): raise newException(ValueError, "Session is busy")
  defer: agent.session.releaseSessionRun(lockId)
  if closing and (agent.storage.activeSessionDispatches > 0 or agent.session.advancingGoal):
    raise newException(ValueError, "Session is busy")
  if agent.storage.liveSessionOpening != agent.sessionOpening:
    raise newException(ValueError, "Another host owns this session opening")

  agent.storage.sessionTransition = true
  defer: agent.storage.sessionTransition = false
  let previous = if closing: ("", SessionPhase(sessionEnd)) else: agent.previousOpening()
  let (prior, phase) = previous
  let opening = if closing: agent.sessionOpening else: newProviderSendId("session")
  let attrs = %*{"phase": $phase,"openingId":opening,"previousOpeningId":prior}
  let action = agent.journal.newActionId("boundary")
  let input = HookInput(phase: phase, sessionId: agent.session.sessionId,
    openingId: opening, previousOpeningId: prior, taskId: taskId, runId: opening,
    actionId: action, indeterminateActions: agent.journal.indeterminateActions.len)
  agent.storage.liveSessionOpening = opening
  var finished = false
  defer:
    if closing or not finished:
      agent.sessionOpening = ""
      agent.storage.liveSessionOpening = ""
    agent.sessionHookFailed = not finished
  discard agent.journal.emitEvent(if closing: jekSessionClosing else: jekSessionOpened,
    runId = opening, actionId = action, attributes = attrs)
  let hooks = agent.hooks.sessionCalls
  for hook in hooks:
    if hook.phase != phase: continue
    try:
      if hook.enabled != nil and not hook.enabled(input): continue
      if hook.utility != nil: hook.utility(input)
      else:
        let child = await dispatch(input, hook.tool, hook.arguments(input))
        if not child.ok or (hook.accepts != nil and not hook.accepts(child.output)):
          raise newException(SessionHookError, "Session tool did not complete: " & hook.tool)
    except StorageError, ToolOutcomeUnknownError, RunCancelledError, SessionHookError:
      raise
    except CatchableError as err:
      raise newException(SessionHookError, "Session hook failed during " & $phase & ": " & err.msg)
  if closing:
    discard agent.journal.emitEvent(jekSessionClosed, runId = opening, actionId = action, attributes = attrs)
  else:
    agent.sessionOpening = opening
  finished = true
  return true
