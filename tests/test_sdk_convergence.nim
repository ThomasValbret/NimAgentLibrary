## Public regressions for defaults, configuration, transitions and durable ceilings.
import std/[unittest, os, strutils, options]
import nimagent

type Probe = ref object of LLMProvider
  calls: int
method generate(p: Probe, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("done")

suite "SDK useful defaults":
  test "partial config preserves absent defaults and explicit zero/false":
    let partial = newAgent(provider = Probe(), config = AgentConfig(enableTracing: false))
    check partial.config.maxSteps == 10
    check not partial.config.enableTracing
    let unlimited = newAgent(provider = Probe(), config = AgentConfig(maxSteps: 0))
    check unlimited.config.maxSteps == 0
  test "effective model is the provider model":
    let a = newAgent()
    check a.config.model == a.provider.resolvedModel()
  test "explicit missing and malformed config fail with correction":
    expect ValueError:
      discard loadRuntimeConfig("/definitely/missing/nimagent.json", useEnv = false)
    let path = getTempDir() / "nimagent_bad_config.json"
    writeFile(path, "{")
    defer: removeFile(path)
    expect ValueError:
      discard loadRuntimeConfig(path, useEnv = false)
  test "negative ceilings are invalid":
    expect ValueError:
      discard newAgent(provider = Probe(), config = AgentConfig(maxSteps: -1))

suite "SDK session ceilings":
  test "auxiliary compaction consumes the same inference allowance":
    let p = Probe(options: defaultGenerationOptions())
    let a = newAgent(provider = p, config = AgentConfig(enableTracing: false,
      maxProviderSends: 1, maxContextTokens: 512))
    for i in 0 ..< 12:
      discard a.session.appendMessage(userMsg(repeat("history ", 20)))
      discard a.session.appendMessage(assistantMsg(repeat("answer ", 20)))
    waitFor a.compactContext(force = true)
    check p.calls == 1
    let r = a.runSync("continue")
    check r.status == rsSuspended
    check p.calls == 1

suite "SDK provider selection controls":
  test "provider lock permits model and connection updates":
    let p = newOpenAIProvider(apiKey = "fixture", lockProvider = true)
    let a = newAgent(p, config = AgentConfig(enableTracing: false))
    a.setModel("next-model")
    a.applyRuntimeConfig(%*{"provider": {"baseUrl": "http://localhost:1234/v1"}})
    check a.provider.resolvedModel() == "next-model"
    check p.model == "gpt-4o-mini"
    check OpenAIProvider(a.provider).baseUrl == "http://localhost:1234/v1"
    expect ValueError:
      a.setProvider(newOllamaProvider(model = "next-model"))
    check a.provider.resolvedModel() == "next-model"
  test "model lock rejects nested config and provider bypass, including equal ids":
    let p = newOpenAIProvider(apiKey = "fixture", model = "same", lockModel = true)
    let a = newAgent(p, config = AgentConfig(enableTracing: false))
    expect ValueError:
      a.applyRuntimeConfig(%*{"provider": {"model": "other", "baseUrl": "http://other:1234"}})
    check p.model == "same"
    check p.baseUrl == "https://api.openai.com/v1"
    expect ValueError:
      a.setProvider(newOllamaProvider(model = "same"))
    check a.provider == p
    expect ValueError:
      p.setModel("other")
    expect ValueError:
      a.setProvider(newOpenAIProvider(apiKey = "fixture", model = "same", baseUrl = "http://other:1234"))
    check a.provider == p
    expect ValueError:
      a.applyRuntimeConfig(%*{"provider": {"baseUrl": "http://other:1234"}})
  test "explicit feature locks apply to public transitions":
    let a = newAgent(newOpenAIProvider(apiKey = "fixture"), config = AgentConfig(enableTracing: false))
    a.allowedRuntimeConfigs = {cfgProvider}
    expect ValueError: a.setModel("other")
    expect ValueError: a.setProvider(newOllamaProvider(model = a.config.model))
  test "busy boundary and invalid candidate preserve active reference and history":
    let a = newAgent(newOpenAIProvider(apiKey = "fixture"), config = AgentConfig(enableTracing: false))
    let original = a.provider
    discard a.session.appendMessage(userMsg("retained"))
    check a.session.tryAcquireSessionRun("in-flight")
    expect ValueError: a.setProvider(newOllamaProvider())
    expect ValueError: a.setModel("other")
    a.session.releaseSessionRun("in-flight")
    let candidate = newOllamaProvider()
    candidate.options.maxRetries = -1
    expect ValueError: a.setProvider(candidate)
    check a.provider == original
    check a.session.entries.len == 1
    check a.session.entries[0].message.content == "retained"
    check candidate.options.maxRetries == -1
  test "vision history cannot be silently discarded":
    let a = newAgent(newOpenAIProvider(apiKey = "fixture"), config = AgentConfig(enableTracing: false))
    discard a.session.appendMessage(userMsg("image", @["data:image/png;base64,eA=="]))
    let original = a.provider
    expect ValueError: a.setProvider(newOllamaProvider(model = "text-only"))
    check a.provider == original
    check a.session.entries[0].message.images.len == 1

suite "SDK durable budgets without provider contamination":
  test "one provider reused by two agents keeps separate session allowances":
    let p = Probe(options: defaultGenerationOptions())
    let a = newAgent(p, config = AgentConfig(enableTracing: false, maxProviderSends: 1))
    let b = newAgent(p, config = AgentConfig(enableTracing: false, maxProviderSends: 1))
    check a.runSync("A").status == rsCompleted
    check b.runSync("B").status == rsCompleted
    check a.runSync("A again").status == rsSuspended
    check p.calls == 2
    check p.sendRegistry == nil
    check a.session.providerSends != b.session.providerSends
  test "storage recovery preserves consumed and stricter ceilings":
    let storage = newMemoryStorageBackend()
    let p = Probe(options: defaultGenerationOptions())
    let a = newAgent(p, storage = storage,
      config = AgentConfig(enableTracing: false, maxProviderSends: 1))
    check a.runSync("one").status == rsCompleted
    let b = newAgent(p, storage = storage,
      config = AgentConfig(enableTracing: false, maxProviderSends: 99))
    check b.runSync("two").status == rsSuspended
    check p.calls == 1
    check b.session.providerSends.maxPosts == 1
    check "_nimagent.providerBudgets" notin b.session.workingMemory.formatWorkingMemoryBlock()

  test "model selection does not mutate another agent sharing the original provider":
    let p = newOpenAIProvider(apiKey = "fixture")
    let a = newAgent(p, config = AgentConfig(enableTracing: false))
    let b = newAgent(p, config = AgentConfig(enableTracing: false))
    a.setModel("changed")
    check a.provider.resolvedModel() == "changed"
    check b.provider.resolvedModel() == "gpt-4o-mini"
    check b.config.model == "gpt-4o-mini"
    check p.model == "gpt-4o-mini"

  test "incomplete persisted ledger fails closed instead of resetting ceilings":
    let storage = newMemoryStorageBackend()
    let a = newAgent(Probe(), storage = storage, config = AgentConfig(enableTracing: false))
    a.session.setFact("_nimagent.providerBudgets", "{\"selection\":{}}")
    expect ValueError:
      discard newAgent(Probe(), storage = storage, config = AgentConfig(enableTracing: false))

suite "SDK transition failures stay local":
  test "strict journal failure keeps provider and choice locks unchanged":
    let a = newAgent(newOpenAIProvider(apiKey = "fixture"), config = AgentConfig(enableTracing: false))
    let previous = a.provider
    let sink = newJsonlSink("/proc/nimagent-transition-forbidden.jsonl")
    sink.mode = jsmStrict
    a.journal.addSink(sink)
    expect CatchableError:
      a.setProvider(newOllamaProvider(lockProvider = true, lockModel = true))
    check a.provider == previous
    check a.config.model == previous.resolvedModel()
    a.journal.sinks.setLen(0)
    a.setProvider(newOllamaProvider())
    check a.provider.providerKind() == "Ollama"
  test "restored model lock also protects the endpoint identity":
    let storage = newMemoryStorageBackend()
    let a = newAgent(newOpenAIProvider(apiKey = "fixture", model = "same", lockModel = true),
      storage = storage, config = AgentConfig(enableTracing: false))
    # A successful explicit transition persists restrictions even before inference.
    a.setProvider(newOpenAIProvider(apiKey = "fixture", model = "same"))
    expect ValueError:
      discard newAgent(newOpenAIProvider(apiKey = "fixture", model = "same", baseUrl = "http://other:1234"),
        storage = storage, config = AgentConfig(enableTracing: false))
