## Router + config packs + suitability (offline, deterministic).
import std/[os, json]
import nimagent/providers/router
import nimagent/adaptation/[profiles, suitability]
import nimagent/skills/config_packs

type Stub = ref object of LLMProvider
method resolvedModel(p: Stub): string = "stub-model"
method providerKind(p: Stub): string = "stub"
method modelSelectionId(p: Stub): string = "stub-id"
method supportsTools(p: Stub): bool = true

let hub = newRouterLLMProvider(Stub())
hub.addRole(rTool, Stub())
let (role, _) = hub.getTargetProvider(@[], %*[{"type": "function"}])
doAssert role == rTool

var profile = ModelProfile(identity: ModelIdentity(
  provider: "stub", model: "stub-model", endpoint: "local", protocol: "fixture"))
profile.facts = @[
  CapabilityFact(name: "toolCalling", value: "true", source: csDeclared),
  CapabilityFact(name: "contextTokens", value: "8192", source: csDeclared)]
requireModelSuitability(profile, SuitabilityRequirement(
  requireToolCalling: true, minContextTokens: 1024))

let root = getTempDir() / "nimagent-packs-demo"
createDir(root / "skills"); createDir(root / "prompts"); createDir(root / "profiles")
writeFile(root / "prompts" / "ops.md", "Be brief.")
let packs = loadDistinctConfigPacks(ConfigPackRoots(
  skills: root / "skills", prompts: root / "prompts", profiles: root / "profiles"))
doAssert packs.prompts.entries.len == 1
echo "PASS router role selection, suitability, config packs"
