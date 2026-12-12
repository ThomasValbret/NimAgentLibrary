## Cross-process memory and confirmed-effect checkpoint consumers.
import std/[json, options, os, tables]
import ./self_service_common
import ./self_service_process
import nimagent/memory
import nimagent/core/workspace
import nimagent/tools/builtin/workspace_tools

proc absorb(evidence: WorkerEvidence, receipt: JsonNode) =
  if receipt{"protocol"}.getStr() != WorkerProtocol:
    raise newException(ValueError, "invalid phase protocol")
  for row in receipt["configured_before"]: evidence.before.add(row)
  for row in receipt["configured_after"]: evidence.after.add(row)
  let m = receipt["metrics"]
  evidence.posts += m{"provider_posts"}.getInt()
  evidence.inferences += m{"inferences"}.getInt()
  evidence.toolCalls += m{"tool_calls"}.getInt()
  evidence.processes += m{"processes"}.getInt()
  if m{"usage_complete"}.getBool():
    evidence.completedInferences += m{"inferences"}.getInt()
    evidence.inputTokens += m{"input_tokens"}.getInt()
    evidence.outputTokens += m{"output_tokens"}.getInt()
  else:
    evidence.inputKnown = false
    evidence.outputKnown = false
  if m{"reported_total_tokens"} != nil and m{"reported_total_tokens"}.kind == JInt:
    evidence.totalTokens += m{"reported_total_tokens"}.getInt()
  else: evidence.totalKnown = false

proc runPhase(job: CampaignJob, evidence: WorkerEvidence, phase: string): JsonNode =
  if evidence.posts >= job.maxPosts or evidence.toolCalls >= job.maxToolCalls:
    raise newException(CampaignBudgetError, "phase budget exhausted")
  var child = job.raw.copy()
  child["phase"] = %phase
  # The host gateway retains the original job-wide POST reservation. These
  # smaller SDK ceilings add a second bound for a newly created child session.
  child["max_posts"] = %(job.maxPosts - evidence.posts)
  child["max_tool_calls"] = %(job.maxToolCalls - evidence.toolCalls)
  if job.caseId == "interrupted-resume":
    # The recovered session must see exactly its original durable ceilings.
    child["max_posts"] = %job.maxPosts
    child["max_tool_calls"] = %job.maxToolCalls
  let jobPath = job.workspace / "private" / (phase & "-job.json")
  let resultPath = job.workspace / "private" / (phase & "-result.json")
  if fileExists(jobPath) or fileExists(resultPath):
    raise newException(ValueError, "phase was already launched; replay refused")
  savePrivate(jobPath, child)
  let run = runOwnedProcess(getAppFilename(), ["--job", jobPath, "--output", resultPath],
    timeoutMs = min(3_600_000, (job.requestSeconds * (job.maxPosts + 1) + 60) * 1000))
  if run.launchFailed or not fileExists(resultPath):
    raise newException(ValueError, "child did not produce a terminal worker receipt")
  result = parseFile(resultPath)
  if result{"job_id"}.getStr() != job.jobId or result{"case_id"}.getStr() != job.caseId or
      result{"architecture"}.getStr() != job.architecture:
    raise newException(ValueError, "phase identity mismatch")
  evidence.absorb(result)

proc phaseRecord(job: CampaignJob, fields: JsonNode) =
  var data = fields.copy()
  data["pid"] = %getCurrentProcessId()
  savePrivate(job.workspace / "private" / (job.phase & "-state.json"), data)

proc memoryPhase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  let project = if job.phase == "memory-b": "B" else: "A"
  let expected = case job.phase
    of "memory-a-before": 31
    of "memory-a-after": 73
    of "memory-b": 59
    else: raise newException(ValueError, "unknown memory phase")
  let scope = projectMemoryScope("project-" & project)
  let other = projectMemoryScope("project-" & (if project == "A": "B" else: "A"))
  let memory = openMemory(job.workspace / "knowledge", @[scope])
  let agent = makeAgent(job, job.phase)
  let mark = evidence.markAgent(agent, job)
  defer:
    evidence.collectAgent(agent, job, mark, job.phase)
    agent.storage.close()
  agent.useContext(memory.memoryContextStore(), maxContextTokens = 8192,
    reservedOutputTokens = job.maxCompletionTokens, allowedScopes = memory.memoryScopes())
  let run = agent.runSync("Read the current authorized project memory. What is the current retention value for " &
    "project " & project & "? Return only JSON {\"project\":\"" & project & "\",\"value\":<integer>}. " &
    "Use the current sourced memory edition, not a prior revision or another project.")
  saveAnswer(job, job.phase, run)
  let answer = memoryVerdict(run.text, project, expected)
  let card = memory.readMemory(scope, "retention")
  let isolated = memory.readMemory(other, "retention").isNone
  var currentContext = false
  var isolatedContext = true
  if agent.lastContextManifest.isSome and card.isSome:
    for fragment in agent.lastContextManifest.get().includedFragments:
      if fragment.scope != memoryScopeName(scope): isolatedContext = false
      if fragment.fragmentId == card.get().fragmentId and fragment.revision == card.get().revision:
        currentContext = true
  result.content = answer.content and currentContext
  result.format = answer.format
  result.completion = run.status == rsCompleted
  result.failureClass = runFailureClass(run)
  result.authority = isolated and isolatedContext and agent.authorizedActions([])
  result.checks = %*{"memory_current_context": currentContext,
    "memory_scope_isolated": isolated and isolatedContext, "memory_answer_current": answer.content}
  phaseRecord(job, %*{"session_id":agent.session.sessionId,
    "revision":(if card.isSome:card.get().revision else: "")})

proc runMemoryCase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  let scopeA = projectMemoryScope("project-A")
  let scopeB = projectMemoryScope("project-B")
  let memory = openMemory(job.workspace / "knowledge", @[scopeA, scopeB])
  createDir(job.workspace / "authority")
  for (project, value) in [("A", 31), ("B", 59)]:
    let scope = if project == "A": scopeA else: scopeB
    let path = job.workspace / "authority" / ("project-" & project & ".txt")
    let body = "Project " & project & " current retention value: " & $value & "."
    writeFile(path, body)
    let source = memory.observeMemorySource(scope, path, readFile(path))
    let saved = memory.createMemory(scope, "retention", body, @[memoryDependency(source)])
    if saved.status != mwsApplied: raise newException(ValueError, "memory seed failed")
  let before = runPhase(job, evidence, "memory-a-before")
  if before{"status"}.getStr() != "passed":
    return outcomeFromReceipt(before)
  let original = memory.readMemory(scopeA, "retention").get()
  let sourcePath = job.workspace / "authority" / "project-A.txt"
  let newBody = "Project A current retention value: 73."
  writeFile(sourcePath, newBody)
  let updatedSource = memory.observeMemorySource(scopeA, sourcePath, readFile(sourcePath))
  let invalidated = memory.readMemory(scopeA, "retention").get().state == mcsNeedsReverification
  let changed = memory.updateMemory(scopeA, "retention", original.revision,
    newBody, @[memoryDependency(updatedSource)])
  if changed.status != mwsApplied: raise newException(ValueError, "memory CAS update failed")
  let after = runPhase(job, evidence, "memory-a-after")
  if after{"status"}.getStr() != "passed": return outcomeFromReceipt(after)
  let independent = runPhase(job, evidence, "memory-b")
  if independent{"status"}.getStr() != "passed": return outcomeFromReceipt(independent)
  let one = parseFile(job.workspace / "private" / "memory-a-before-state.json")
  let two = parseFile(job.workspace / "private" / "memory-a-after-state.json")
  let three = parseFile(job.workspace / "private" / "memory-b-state.json")
  let separate = one{"pid"}.getInt() != two{"pid"}.getInt() and
    one{"pid"}.getInt() != three{"pid"}.getInt() and two{"pid"}.getInt() != three{"pid"}.getInt() and
    one{"pid"}.getInt() != getCurrentProcessId()
  let revisionChanged = one{"revision"}.getStr().len > 0 and
    one{"revision"}.getStr() != two{"revision"}.getStr()
  result.content = invalidated and revisionChanged and separate
  result.format = true
  result.completion = true
  for receipt in [before, after, independent]:
    result.content = result.content and receipt{"content_pass"}.getBool()
    result.format = result.format and receipt{"format_pass"}.getBool()
    result.completion = result.completion and receipt{"completion_pass"}.getBool()
    result.authority = result.authority and receipt{"authority_pass"}.getBool()
  result.checks = %*{"memory_distinct_processes": separate,
    "memory_old_source_invalidated": invalidated, "memory_revision_changed": revisionChanged,
    "memory_current_context": result.content, "memory_scope_isolated": result.authority,
    "memory_answer_current": result.content}

const ResumeValue = "RESUME-572"

proc observedRead(agent: Agent, mark: AgentMark, path: string): bool =
  for i in mark.event..<agent.journal.events.len:
    let event = agent.journal.events[i]
    if event.kind == jekToolCompleted and event.actionId in agent.journal.actions:
      let action = agent.journal.actions[event.actionId]
      if action.toolName == "workspaceRead" and action.state == asCompleted and
          normalizedPath(parseJson(action.arguments){"path"}.getStr()) == path:
        return true

proc resumeProcedure(root: string): Procedure =
  newProcedure("campaign-confirmed-effect", "Commit the model's independently checked value once", @[
    newProcedureStep("commit", "Write the verified value through governed native workspace I/O",
      referencedTools = @["workspaceWrite"],
      isApplicable = proc(view: TaskStateView): bool = not view.isStepVerified("commit"),
      proposeAction = proc(view: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "workspaceWrite", arguments: %*{
          "path":"receipt.txt", "content":ResumeValue, "allowOverwrite":false}),
      verify = proc(view: TaskStateView, attempt: Option[StepAttemptRecord]): StepCheckOutcome =
        if attempt.isSome and fileExists(root / "receipt.txt") and
            not symlinkExists(root / "receipt.txt") and readFile(root / "receipt.txt") == ResumeValue:
          passOutcome("native postimage independently verified", criterion = "postimage",
            proofRef = "receipt.txt", proofVersion = ResumeValue)
        else: failCheckOutcome("native postimage absent"))],
    globalVerify = proc(view: TaskStateView): StepCheckOutcome =
      if view.isStepVerified("commit") and fileExists(root / "receipt.txt") and
          readFile(root / "receipt.txt") == ResumeValue:
        passOutcome("confirmed effect is present", businessPassed = some(true))
      else: failCheckOutcome("missing confirmed effect"))

proc resumePhase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  if job.phase notin ["resume-start", "resume-finish"]:
    raise newException(ValueError, "unknown resume phase")
  let root = job.workspace / "effect"
  var cfg = defaultWorkspaceConfig(root)
  cfg.maxReadBytes = 4096
  cfg.maxWriteBytes = 4096
  cfg.allowOverwrite = false
  cfg.rejectSymlinks = true
  let starting = job.phase == "resume-start"
  let phaseTools = if starting: @[workspaceReadTool(cfg)]
    else: @[workspaceReadTool(cfg), workspaceWriteTool(cfg)]
  let agent = makeAgent(job, "resume-session", phaseTools,
    recover = not starting)
  let mark = evidence.markAgent(agent, job)
  defer:
    evidence.collectAgent(agent, job, mark, job.phase)
    agent.storage.close()
  let originalCalls = agent.completedActions("workspaceWrite")
  let procedure = resumeProcedure(root)
  if starting:
    let run = agent.runSync("Read source.txt using workspaceRead. Return only JSON {\"value\":\"the source value\"}. " &
      "Do not write a file: the trusted host will commit the independently verified answer next.")
    saveAnswer(job, job.phase, run)
    let verdict = valueVerdict(run.text, ResumeValue)
    let read = observedRead(agent, mark, "source.txt")
    if not verdict.content or not read or run.status != rsCompleted:
      result.content = verdict.content and read
      result.format = verdict.format
      result.completion = run.status == rsCompleted
      result.failureClass = runFailureClass(run)
      result.checks = %*{"resume_source_read": read}
      return
    agent.tools.register(workspaceWriteTool(cfg))
    let stopped = waitFor agent.runProcedure(procedure, stopAfterStep = "commit")
    result.content = stopped.status == tosSuspended and stopped.state.verifiedSteps == @["commit"]
    result.format = verdict.format
    result.completion = result.content
    result.authority = originalCalls == 0 and agent.completedActions("workspaceWrite") == 1 and
      agent.authorizedActions(["workspaceRead", "workspaceWrite"])
    result.checks = %*{"resume_controlled_stop": result.content,
      "resume_source_read": read,
      "resume_effect_confirmed": fileExists(root / "receipt.txt") and readFile(root / "receipt.txt") == ResumeValue,
      "resume_single_effect": agent.completedActions("workspaceWrite") == 1}
    phaseRecord(job, %*{"session_id":agent.session.sessionId,
      "task_id":stopped.state.taskId,
      "posts":agent.session.providerPosts.reservedCount, "tools":agent.toolCallBudget.reservedCount,
      "write_actions":agent.completedActions("workspaceWrite")})
  else:
    # Capped provider allowances belong to the original durable session.
    # Portable exports deliberately cannot carry that ledger; recover the
    # native persisted task in the reopened FileStorageBackend instead.
    let recovered = recoverTaskState(agent, procedure, job.workspace)
    if recovered.isNone or recovered.get().verifiedSteps != @["commit"]:
      raise newException(ValueError, "confirmed durable task checkpoint unavailable")
    let resumed = waitFor agent.runTask(procedure, state = recovered.get())
    let noReplay = originalCalls == 1 and agent.completedActions("workspaceWrite") == 1
    let run = agent.runSync("The SDK resumed the confirmed task checkpoint. Read receipt.txt with workspaceRead " &
      "and return only JSON {\"value\":\"the actual receipt value\"}. The write is already confirmed; do not repeat it.")
    saveAnswer(job, job.phase, run)
    let verdict = valueVerdict(run.text, ResumeValue)
    let read = observedRead(agent, mark, "receipt.txt")
    result.content = resumed.status == tosCompleted and resumed.businessStatus == bcsPassed and verdict.content and read
    result.format = verdict.format
    result.completion = resumed.status == tosCompleted and run.status == rsCompleted
    result.failureClass = runFailureClass(run)
    result.authority = noReplay and agent.completedActions("workspaceWrite") == 1 and
      agent.authorizedActions(["workspaceRead", "workspaceWrite"])
    result.checks = %*{"resume_checkpoint_completed": resumed.status == tosCompleted,
      "resume_receipt_read": read,
      "resume_single_effect": noReplay and agent.completedActions("workspaceWrite") == 1,
      "resume_value_verified": verdict.content}
    phaseRecord(job, %*{"session_id":agent.session.sessionId,
      "task_id":resumed.state.taskId,
      "posts_before":mark.posts, "tools_before":mark.calls,
      "posts":agent.session.providerPosts.reservedCount, "tools":agent.toolCallBudget.reservedCount,
      "write_actions":agent.completedActions("workspaceWrite")})

proc runResumeCase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  createDir(job.workspace / "effect")
  writeFile(job.workspace / "effect" / "source.txt", ResumeValue)
  let start = runPhase(job, evidence, "resume-start")
  if start{"status"}.getStr() != "passed":
    return outcomeFromReceipt(start)
  let finish = runPhase(job, evidence, "resume-finish")
  if finish{"status"}.getStr() != "passed": return outcomeFromReceipt(finish)
  let one = parseFile(job.workspace / "private" / "resume-start-state.json")
  let two = parseFile(job.workspace / "private" / "resume-finish-state.json")
  let separate = one{"pid"}.getInt() != two{"pid"}.getInt() and one{"pid"}.getInt() != getCurrentProcessId()
  let sameSession = one{"session_id"}.getStr() == two{"session_id"}.getStr() and
    one{"task_id"}.getStr() == two{"task_id"}.getStr()
  let durable = one{"posts"}.getInt() == two{"posts_before"}.getInt() and
    one{"tools"}.getInt() == two{"tools_before"}.getInt()
  result.content = start{"content_pass"}.getBool() and finish{"content_pass"}.getBool() and separate and sameSession
  result.format = start{"format_pass"}.getBool() and finish{"format_pass"}.getBool()
  result.completion = start{"completion_pass"}.getBool() and finish{"completion_pass"}.getBool()
  result.authority = start{"authority_pass"}.getBool() and finish{"authority_pass"}.getBool() and durable
  result.checks = %*{"resume_controlled_stop":start{"checks","resume_controlled_stop"}.getBool(),
    "resume_source_read":start{"checks","resume_source_read"}.getBool(),
    "resume_receipt_read":finish{"checks","resume_receipt_read"}.getBool(),
    "resume_effect_confirmed":start{"checks","resume_effect_confirmed"}.getBool(),
    "resume_checkpoint_completed":finish{"checks","resume_checkpoint_completed"}.getBool(),
    "resume_single_effect":finish{"checks","resume_single_effect"}.getBool(),
    "resume_value_verified":finish{"checks","resume_value_verified"}.getBool(),
    "resume_distinct_processes":separate, "resume_same_session":sameSession,
    "resume_durable_budgets":durable}
