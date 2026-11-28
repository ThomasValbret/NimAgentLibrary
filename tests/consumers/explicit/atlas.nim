import std/[json, options, os, strutils]
import nimagent
import nimagent/roles/profiles
import nimagent/runtime/inspection
import nimagent/context/[contributors, prepared_sources]

let reference = PreparedSource(uri: "atlas/reference", text: "North sector: N4.")
var prepared: PreparedSources
let context = ContextContributor(id: "atlas-entry", collect: proc(a: Agent): FragmentContribution =
  prepared.prepareSources("atlas", @[reference]))
llmTool "Return the local catalog edition", secStandard, {tpReadOnly, tpNoNetwork}:
  proc edition(): string = "v2"

let rules = RoleControls(inspect: true, selectable: @["reader", "editor"], editableFields: @["style"])
let config = AgentConfig(control: some(ControlPolicy(modes: {cmEmbedded}, roles: rules)),
  maxSteps: 0, maxProviderPosts: 0, maxProviderSends: 0, enableTracing: false)
let a = buildAgent("Atlas", AgentOptions(offline: true, config: config, contributors: @[context],
  tools: (if "--edition" in commandLineParams(): @[editionTool()] else: @[])))
a.attachRoles([RoleProfile(id: "reader", instructions: "Read the entry."),
               RoleProfile(id: "editor", instructions: "Review its attribution.", fields: @[RoleField(name: "style")])], "reader")
discard a.controlRole("select", "editor", "", cmEmbedded)
discard a.controlRole("edit", "style", "Cite the catalog edition.", cmEmbedded)
var request = DecisionContextRequest(purpose: "north sector", maxContextTokens: 4096, reservedOutputTokens: 256)
a.collectContributions(request)
doAssert "Cite the catalog edition." in request.role.preference
let snapshot = prepareContext(request, session = a.session, toolsSchema = a.getEffectiveToolsSchema())
doAssert snapshot.ok and snapshot.manifest.roleId == "editor"
var info = a.constructionManifest()
for fragment in snapshot.manifest.includedFragments:
  if fragment.sourceUri == reference.uri: info["entryRevision"] = %fragment.revision
if a.tools.hasTool("edition"):
  let issued = waitFor a.dispatchToolCall(ToolCall(id: "catalog-edition", name: "edition", arguments: "{}"),
    "Read catalog edition", a.journal.newRunId(), decisionSource = "user:cmEmbedded")
  doAssert issued.state == asCompleted
  info["edition"] = %issued.rawOutput
echo info
