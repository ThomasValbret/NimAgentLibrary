## Model-free constructor and scope qualification.
import std/[unittest, os, tempfiles]
import nimagent
import nimagent/recipes

type RecipeFixture = ref object of LLMProvider

suite "Accessible assistant recipes":
  test "bounded and explicit, with no automatic provider or tools":
    let p = RecipeFixture(options: defaultGenerationOptions())
    let a = newAssistant(p)
    check a.provider == p
    check a.config.maxSteps == 12
    check a.config.maxProviderSends == 40
    check a.config.maxProviderPosts == 80
    check not a.tools.hasTool("workEdit")
    check not a.tools.hasTool("scopeReadFile")
    expect ValueError: discard newAssistant(nil)
    expect ValueError: discard newAssistant(p, tools = [Tool(name: "implicit")])
    expect ValueError: discard assistantConfig(maxPosts = 0)
    let offline = newOfflineAssistant()
    check offline.offline and offline.provider == nil
  when NimAgentPlatformLinux:
    test "read-only project recipe installs discovery without a model":
      let root = createTempDir("nimagent-recipe-", "")
      defer: removeDir(root)
      writeFile(root / "module.nim", "proc hello*() = discard\n")
      let a = newOfflineProjectAssistant(root)
      check a.offline
      check a.tools.hasTool("scopeReadFile")
      check a.tools.hasTool("searchDiscovery")
      check a.tools.hasTool("searchRelevantPassages")
      check not a.tools.hasTool("scopeEditFile")
      check not a.tools.hasTool("scopeCreateFile")
      check not a.tools.hasTool("workCommand")
      check a.hasContributors
      expect ValueError: discard newOfflineProjectAssistant("")
      expect ValueError: discard newCoderAssistant(root, RecipeFixture(options: defaultGenerationOptions()), @[])
