## A host-defined, reusable child configuration. Each assignment is a separate
## bounded delegation. Only its compact reply crosses into the host tool history.
import std/[json, strutils, unicode]
import ../agent
import ../core/[runtime, run_result]
import ../context/[task_assembler, selection, store_contract]
import ../controls/declarations
import ../memory/session
import ../tools/registry
import ./bounded

const MaxQuestionBytes = 4096

type
  Subagent* = ref object
    controller: Delegator
    session: Session
    spec: DelegationChildSpec
    model: string
    replyBytes: int

  SubagentReply* = object
    requestId*: string
    status*: RunStatus
    control*: DelegationControl
    code*, text*: string
    totalBytes*: int
    truncated*: bool
    budgetReport*: bool ## Explicit stopped report; never means completion.

proc validKey(value: string): bool =
  value.len in 1..64 and value.allCharsInSet(IdentChars + {'-'})

proc newSubagent*(controller: Delegator, spec: DelegationChildSpec,
                  model = "", replyBytes = 768): Subagent =
  ## Advanced form. spec.prompt is fixed host guidance. spec.provider may be nil
  ## to use the parent's active provider. The model cannot edit this contract.
  let parent = controller.parentAgent()
  if not validKey(spec.id) or replyBytes notin 4..65536:
    raise newException(ValueError, "Expected a tool-compatible name and a reply bound of 4..65536 bytes")
  if spec.context.store == nil or spec.context.allowedScopes.len == 0 or spec.context.maxContextTokens <= 0:
    raise newException(ValueError, "A subagent requires an explicitly scoped, bounded context")
  if model.len > 0: validateModelId(model)
  result = Subagent(controller: controller, session: parent.session, spec: spec,
    model: model, replyBytes: replyBytes)
  if spec.prompt.len > 0:
    result.spec.context.systemRoleInstruction.add("\n" & spec.prompt)
  # A reusable configuration should retain neither supplied history nor an old question.
  result.spec.context.conversation = default(typeof(spec.context.conversation))
  result.spec.prompt = ""

proc newSubagent*(controller: Delegator, name: string, context: DecisionContextRequest,
                  provider: LLMProvider = nil, model = "", replyBytes = 768): Subagent =
  ## One analysis send, one POST, no child tools. More involved missions can
  ## supply their own ordinary DelegationChildSpec to the overload above.
  newSubagent(controller, DelegationChildSpec(id: name, context: context, provider: provider,
    maxInferences: 1, maxPosts: 1, maxSteps: 1, maxToolCalls: 0), model, replyBytes)

proc assignmentId(worker: Subagent, requestId: string): string =
  if worker == nil or worker.controller.parentAgent().session != worker.session:
    raise newException(ValueError, "Subagent belongs to a different parent session")
  if not validKey(requestId):
    raise newException(ValueError, "Use 1..64 letters, digits, underscores or hyphens for the request ID")
  "subagent:" & worker.spec.id & ":" & requestId

proc start*(worker: Subagent, requestId, question: string): DelegationHandle =
  ## Reusing a request id is rejected by the durable delegation journal, even
  ## after restart. Keep the handle to request cancellation or await actual stop.
  let id = worker.assignmentId(requestId)
  if question.len > MaxQuestionBytes or strutils.strip(question).len == 0 or validateUtf8(question) >= 0:
    raise newException(ValueError, "Expected a nonempty UTF-8 question of at most 4096 bytes")
  var spec = worker.spec
  if spec.provider == nil: spec.provider = worker.controller.parentAgent().provider
  if spec.provider == nil: raise newException(ValueError, "Configure a parent or child provider")
  if worker.model.len > 0 and worker.model != spec.provider.resolvedModel():
    if spec.provider.lockModel: raise newException(ValueError, "The selected provider locks its model")
    spec.provider = spec.provider.copyWithModel(worker.model)
  spec.prompt = question
  if spec.context.searchQuery.lexicalTerms.len == 0: spec.context.searchQuery.lexicalTerms = question
  if spec.context.continuity.goal.len == 0: spec.context.continuity.goal = question
  worker.controller.startDelegation(id, [spec])

proc resume*(worker: Subagent, requestId: string): DelegationHandle =
  ## Trusted host inspection of the complete existing journal result. Never sends.
  worker.controller.resumeDelegation(worker.assignmentId(requestId))

proc ask*(worker: Subagent, requestId, question: string): Future[SubagentReply] {.async.} =
  let handle = worker.start(requestId, question)
  let state = await handle.awaitDelegation()
  let child = state.children[0]
  result = SubagentReply(requestId: requestId, status: child.outcome.status,
    control: child.control, code: child.outcome.code)
  if child.control != dcStoppedConfirmed:
    result.status = rsSuspended
    result.code = state.code
    return
  result.budgetReport = child.outcome.status == rsSuspended and child.outcome.budgetReport
  if child.outcome.status notin {rsCompleted, rsPartial} and not result.budgetReport: return
  let output = child.outcome.text
  result.totalBytes = output.len
  if validateUtf8(output) >= 0:
    result.status = rsFailed
    result.budgetReport = false
    result.code = "invalid_child_reply_encoding"
    return
  var stop = min(output.len, worker.replyBytes)
  result.truncated = stop < output.len
  if result.truncated:
    while stop > 0 and (ord(output[stop]) and 0xC0) == 0x80: dec stop
  result.text = output[0..<stop]

proc installTool*(worker: Subagent, description: string) =
  ## The parent model supplies only the assignment id and question. Model,
  ## scopes, private child tools and budgets are selected by trusted host code.
  if worker == nil: raise newException(ValueError, "Subagent required")
  let parent = worker.controller.parentAgent()
  parent.requireModuleIdle()
  if parent.session != worker.session or parent.tools.hasTool(worker.spec.id) or strutils.strip(description).len == 0:
    raise newException(ValueError, "Expected the bound session, a free tool name and a description")
  let guidance = if worker.spec.effortComponents == {}: "" else:
    " Per assignment: at most " & $worker.spec.maxInferences & " inference turns and " &
    $worker.spec.maxToolCalls & " read-tool calls; ask a narrow question that fits. " &
    "A budgetReport is an incomplete observation, not verified completion."
  parent.tools.register(Tool(name: worker.spec.id, owner: "delegation", delegationBound: true,
    delegationParentProvider: worker.spec.provider == nil,
    description: description & " Use a unique requestId. The child receives only the question and its scoped evidence. " &
      "The reply is a bounded child observation. Check its status and truncated flag." & guidance,
    securityLevel: secStandard, permissions: {tpReadOnly, tpNetwork},
    schema: %*{"type":"object", "required":["requestId","question"], "additionalProperties":false,
      "properties":{"requestId":{"type":"string","minLength":1,"maxLength":64},
        "question":{"type":"string","minLength":1,"maxLength":MaxQuestionBytes}}},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let reply = await worker.ask(args["requestId"].getStr, args["question"].getStr)
      var resultNode = %*{"requestId":reply.requestId, "status": $reply.status, "control": $reply.control,
        "code":reply.code, "reply":reply.text, "totalBytes":reply.totalBytes, "truncated":reply.truncated}
      if worker.spec.effortComponents != {} or reply.budgetReport:
        resultNode["budgetReport"] = %reply.budgetReport
      return $resultNode))

proc subagentModule*(spec: DelegationChildSpec, description: string,
                     maxToolCalls: int, model = "", replyBytes = 768): ControlModule =
  ## Explicit declaration; each constructed host gets a fresh bounded controller.
  ## Child scope, budget and provider remain host-owned, not model parameters.
  operatorModule(proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      let controller = newDelegator(agent, maxToolCalls)
      controller.newSubagent(spec, model, replyBytes).installTool(description))

proc subagentModule*(name: string, description: string, toolNames: seq[string],
                     maxToolCalls: int, maxChildInferences = 2,
                     maxChildToolCalls = 1, timeoutMs = 120_000,
                     model = "", replyBytes = 768,
                     effortComponents: set[EffortComponent] = {}): ControlModule =
  ## A scoped analysis helper. Only the explicit question and host-authorized
  ## local read tools can supply workspace facts; no inherited conversation.
  ## The advanced overload remains available for an explicit document store.
  let store = newAutonomousContextStore()
  let context = store.contextRequest("", 8192, 1024, allowedScopes = @["delegated"])
  subagentModule(DelegationChildSpec(id: name, context: context,
    toolNames: toolNames, maxInferences: maxChildInferences,
    maxPosts: maxChildInferences, maxSteps: maxChildInferences,
    maxToolCalls: maxChildToolCalls, timeoutMs: timeoutMs, effortComponents: effortComponents),
    description, maxToolCalls, model, replyBytes)
