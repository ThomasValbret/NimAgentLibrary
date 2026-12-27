## Structural observation of a live SDK agent. No inference, session mutation,
## file reads, role/contributor invocation or arbitrary names in the output.
import std/[json, options, tables, strutils]
import ../core/[runtime, config]
import ../tools/registry
import ../cognition/catalog
import ../providers/base

proc inspectHarnessGraph*(agent: Agent): JsonNode =
  ## A graph of observed bindings, installed module categories and declared
  ## tool contracts. Custom closures and future child internals remain opaque.
  ## Module installation edges record NET changes, not exclusive ownership.
  if agent == nil: raise newException(ValueError, "Agent required")
  let attached = agent.harnessAttachmentFacts()
  var nodes = newJArray()
  var edges = newJArray()
  proc node(id, kind: string, count = 1) =
    nodes.add(%*{"id": id, "kind": kind, "count": count})
  proc edge(source, target, relation: string, count = 1) =
    edges.add(%*{"from": source, "to": target, "relation": relation, "count": count})
  proc binding(id, kind, source, relation: string, count = 1) =
    if count > 0:
      node(id, kind, count)
      edge(source, id, relation, count)
  node("agent", "agent")
  if agent.provider != nil: binding("provider", "provider", "agent", "uses")
  if agent.session != nil: binding("session", "session", "agent", "uses")
  if agent.storage != nil:
    binding("storage", (if agent.storage of MemoryStorageBackend: "memory_storage"
      elif agent.storage of FileStorageBackend: "file_storage" else: "opaque_storage"), "agent", "uses")
    if agent.session != nil: edge("session", "storage", "backed_by")
  if agent.journal != nil: binding("journal", "journal", "agent", "uses")
  if agent.memory != nil: binding("memory", "memory", "agent", "uses")
  if agent.memory != nil and agent.session != nil: edge("memory", "session", "facade_of")
  binding("context", "context", "agent", "uses")
  if agent.contextRequestFactory != nil:
    binding("request_factory", "opaque_callback", "context", "uses")
  binding("contributors", "contributors", "context", "uses", attached.contributors)
  binding("role", "role_source", "context", "uses", attached.roleSources)
  binding("refreshers", "evidence_refreshers", "context", "uses", attached.refreshers)
  if attached.roleControl: binding("role_control", "role_control", "agent", "uses")
  if agent.presentation() != nil: binding("presentation", "presentation", "context", "uses")
  if agent.behavior != nil: binding("behavior", "behavior", "agent", "uses")
  if agent.normalizeArguments() != nil: binding("call_normalizer", "call_normalizer", "agent", "uses")
  binding("goal_observers", "goal_observers", "agent", "uses", attached.goalObservers)
  if attached.controlBound: binding("control", "control", "agent", "uses")
  binding("controls", "control_declarations", "agent", "uses", attached.controls)
  binding("metatools", "opaque_metatools", "agent", "uses", agent.metaBindings.len)
  var hookCount = 0
  if agent.hooks != nil:
    hookCount = agent.hooks.calls.len + agent.hooks.sessionCalls.len
    for present in [agent.hooks.onCommandOutput != nil, agent.hooks.beforeInference != nil,
        agent.hooks.afterInference != nil, agent.hooks.beforeToolCall != nil,
        agent.hooks.afterToolCall != nil, agent.hooks.onError != nil, agent.hooks.onCycleEnd != nil]:
      if present: inc hookCount
  binding("hooks", "hooks", "agent", "uses", hookCount)
  when NimAgentWithWorkspace:
    if agent.workspace != nil: binding("workspace", "workspace", "agent", "uses")
  when NimAgentWithRag:
    if agent.vectorMemory != nil: binding("vector_memory", "vector_memory", "context", "uses")
  when NimAgentWithSkills:
    if agent.skills != nil: binding("skills", "skills", "agent", "uses")

  # The only classifications below are finite SDK vocabulary. Tool owner is
  # declared metadata, not proof of implementation identity or permissions.
  const groups = ["work_read", "work_search", "work_edit", "work_command",
    "shell", "workspace", "discovery", "retrieval", "documentary", "mission",
    "git", "web_search", "delegation_parent_provider", "delegation_explicit_provider",
    "opaque"]
  var toolCounts: array[groups.len, int]
  var editContract = "none"
  var effects: array[ToolEffectClass, int]
  if agent.tools != nil:
    node("registry", "tool_registry", agent.tools.tools.len)
    edge("agent", "registry", "dispatches")
    for _, tool in agent.tools.tools:
      inc effects[tool.effectClass]
      var group = "opaque"
      if tool.delegationBound:
        group = if tool.delegationParentProvider: "delegation_parent_provider" else: "delegation_explicit_provider"
      elif tool.owner == "worktools":
        case tool.name
        of "workRead": group = "work_read"
        of "workSearch": group = "work_search"
        of "workEditExact", "workEditHashline", "workEditPatch":
          group = "work_edit"
          editContract = "separate"
        of "workEdit":
          group = "work_edit"
          editContract = case tool.effectContractId
            of "work-edit-v1:esExact": "exact"
            of "work-edit-v1:compact": "compact"
            of "work-edit-v1:esHashline": "hashline"
            of "work-edit-v1:esPatch": "patch"
            of "work-edit-v1:esDeclared": "declared"
            else: "opaque"
        of "workCommand": group = "work_command"
        else: discard
      elif tool.owner in ["shell","workspace","discovery","retrieval","documentary","mission","git","web_search"]:
        group = tool.owner
      for i, candidate in groups:
        if group == candidate: inc toolCounts[i]
    for i, group in groups:
      let count = toolCounts[i]
      binding("tool_" & group, "tool_" & group, "registry", "registered", count)
      if count > 0 and group.startsWith("delegation_"):
        let child = "child_" & group
        binding(child, "declared_child_endpoint", "tool_" & group, "delegates_to", count)
        if group == "delegation_parent_provider" and agent.provider != nil:
          edge(child, "provider", "inherits_provider", count)

  for i, fact in attached.installations:
    let id = "module_" & $i
    node(id, $fact.kind)
    edge("agent", id, "installed")
    if fact.controls > 0 and attached.controls > 0:
      edge(id, "controls", "installed_controls", fact.controls)
    if fact.toolDelta != 0 and agent.tools != nil:
      edge(id, "registry", "installation_net_change", fact.toolDelta)
    if fact.contributorDelta != 0 and attached.contributors > 0:
      edge(id, "contributors", "installation_net_change", fact.contributorDelta)

  let cognitive = agent.cognitivePolicySnapshot()
  var methods = newJArray()
  if cognitive.isSome:
    binding("cognition", "cognition", "agent", "uses")
    edge("cognition", "context", "shapes")
    if attached.classifier: binding("classifier", "opaque_callback", "cognition", "uses")
    for technique in cognitive.get.allowed: methods.add(%($technique))
  var effort = newJArray()
  for component in agent.config.effectiveEffortComponents(): effort.add(%($component))
  result = %*{"schema": "nimagent.harness-graph/1", "scope": "observed_bindings_opaque_internals",
    "nodes": nodes, "edges": edges, "settings": {
      "execution": $agent.executionMode, "runtime": $agent.runtimeMode,
      "editor_contract": editContract, "normalization": agent.config.normalize,
      "normalization_level": $agent.config.normalizationSettings().level,
      "parallel_tools": agent.config.parallelToolCalls, "security": agent.security,
      "verified_effects": agent.config.requireVerifiedEffects,
      "effort_components": effort, "cognitive_methods": methods,
      "read_only_tools": effects[teReadOnly], "verified_tools": effects[teVerified],
      "opaque_tools": effects[teOpaque]}}
