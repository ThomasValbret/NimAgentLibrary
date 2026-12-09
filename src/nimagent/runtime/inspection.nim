## Inspect a constructed agent without reading prompts, secret files or contacting an adapter.
import std/[json, algorithm, tables]
import ../agent
import ../controls/declarations
import ../utils/provider_send_registry

proc allowance(registry: ProviderSendRegistry): JsonNode =
  if registry == nil: return newJNull()
  %*{"ceiling": registry.maxPosts, "reserved": registry.reservedCount()}

proc constructionManifest*(a: Agent): JsonNode =
  var tools = newJArray()
  var names: seq[string]
  for name in a.tools.tools.keys: names.add(name)
  names.sort()
  for name in names:
    let tool = a.tools.getTool(name)
    tools.add(%*{"name":name, "permissions":tool.permissions.toJson(),
      "inferredPermissions":tool.permissionsInferred, "securityLevel": $a.getToolSecurity(name),
      "mandatoryConfirmation":tool.mandatoryConfirmation, "effectClass": $tool.effectClass,
      "effectContractId": tool.effectContractId, "acceptsInvocationContext": tool.contextualAction != nil,
      "preparedNativeEffect": tool.effectPrepare != nil, "witnessBoundAction":tool.preparedAction != nil})
  # Registered capabilities and the base inference schema are separate views.
  # Per-decision selection and effect-time authorization still run afterwards.
  var schemaNames: seq[string]
  let schema = a.getEffectiveToolsSchema()
  if schema != nil:
    for item in schema: schemaNames.add(item{"function", "name"}.getStr())
  var channels = newJObject()
  for ch in ControlMode:
    if a.allowsControl(ch):
      var declarations = newJArray()
      for item in a.controlSurface(ch):
        declarations.add(%*{"id":item.id, "parameter":item.parameter, "choices":item.choices,
          "query":item.isQuery, "dependencies":item.dependencies})
      channels[$ch] = declarations
  var mutable: seq[string]
  for f in ConfigFeature:
    if a.canConfigure(f): mutable.add($f)
  let storage = if a.storage of FileStorageBackend: "file"
                elif a.storage of MemoryStorageBackend: "memory"
                else: "host-defined"
  result = %*{"name":a.name, "execution": $a.executionMode, "runtime": $a.runtimeMode,
    "profile":NimAgentProfile, "compiledProviders":availableProviders(),
    "offline":a.offline, "provider":(if a.provider == nil: "" else: a.provider.providerKind()),
    "model":a.config.model, "tools":tools, "baseSchemaTools":schemaNames, "automaticArtifactRead":a.isAutoArtifactReadActive(),
    "channels":channels, "mutableFeatures":mutable, "role":a.activeRoleId(),
    "selectableRoles":a.roleControls.selectable, "editableRoleFields":a.roleControls.editableFields,
    "contributors":a.contributorIds(), "contextFactory":a.contextRequestFactory != nil,
    "contextCeiling":a.config.maxContextTokens, "localContextCeiling":a.provider.boundedContextWindow(a.config.maxContextTokens, a.config.useDeclaredContextWindow),
    "compactionTrigger":a.config.contextBudget.compactionTriggerRatio,
    "maxSteps":a.config.maxSteps, "posts":allowance(a.session.providerPosts),
    "inferences":allowance(a.session.providerSends),"storage":storage, "security":a.security}
  let known = if a.provider == nil: 0 else: a.provider.knownContextTokens()
  result["adapterKnownWindow"] = if known > 0: %known else: newJNull()
  result["declaredContextWindow"] = %a.config.useDeclaredContextWindow
  result["modelCapacityEvidence"] = %a.config.modelCapacityEvidence
  result["fullOutputReservation"] = %a.config.contextBudget.fullOutputReservation
  result["reservedOutputTokens"] = %a.config.contextBudget.reservedOutputTokens
  result["behaviorAttached"] = %(a.behavior != nil)
  result["cognitionAttached"] = %a.hasCognition()
  result["mandateRequired"] = %a.mandateRequired
  if a.session.providerPosts != nil:
    result["parentPosts"] = allowance(a.session.providerPosts.parent)
  when NimAgentWithRag: result["vectorMemory"] = %(a.vectorMemory != nil)
  when NimAgentWithSkills: result["skills"] = %(a.skills != nil)
