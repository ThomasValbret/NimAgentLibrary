## Public regressions for defaults, configuration, transitions and durable ceilings.
import std/[unittest, os, strutils, options]
import nimagent

llmTool "Configuration validation probe":
  proc configProbe(): int = 1

type Probe = ref object of LLMProvider
  calls: int
method generate(p: Probe, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("done")

type UsageProbe = ref object of LLMProvider
  calls: int
method generate(p: UsageProbe, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.calls > 1: raise newException(IOError, "later request has no returned usage")
  return Message(role: Role.Assistant, content: "first", finishReason: "stop",
    usage: TokenUsage(promptTokens: 5, completionTokens: 2, totalTokens: 7, isReported: true))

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

  test "classic opaque provider can reopen with model feature disabled":
    let storage = newMemoryStorageBackend()
    let a = newAgent(Probe(), storage = storage, config = AgentConfig(enableTracing: false))
    a.allowedRuntimeConfigs = {}
    check a.runSync("old adapter").status == rsCompleted
    let b = newAgent(Probe(), storage = storage, config = AgentConfig(enableTracing: false))
    check cfgModel notin b.allowedRuntimeConfigs
    check b.runSync("resume old adapter").status == rsCompleted
    expect ValueError: b.setModel("unsupported")
  test "explicit model lock on an unidentified adapter explains missing capability":
    expect ValueError:
      discard newAgent(Probe(lockModel: true), config = AgentConfig(enableTracing: false))

suite "SDK per-run usage provenance":
  test "previous reported usage cannot turn a later failure into a reported zero":
    for mode in [emReAct, emDirect]:
      let a = newAgent(UsageProbe(), executionMode = mode, config = AgentConfig(enableTracing: false))
      let first = a.runSync("first")
      check first.status == rsCompleted and first.usage.isReported
      let later = a.runSync("later")
      check later.status == rsFailed
      check not later.usage.isReported
      check a.totalUsage.totalTokens == 7

suite "SDK explicit request options retain session ceilings":
  test "explicit request options cannot bypass a historical adapter's missing POST capability":
    let p = Probe()
    let a = newAgent(p, config = AgentConfig(enableTracing: false, maxProviderPosts: 1))
    let reply = waitFor a.executeResult("plain", emDirect,
      requestOptions = defaultGenerationOptions(), hasRequestOptions = true)
    check reply.status == rsFailed
    check reply.code == RunCodeRequestOptionsUnsupported
    check p.calls == 0
  test "portable task checkpoint does not discard a configured session ceiling":
    let a = newAgent(Probe(), config = AgentConfig(enableTracing: false, maxProviderSends: 1))
    let path = getTempDir() / ("nimagent-capped-" & newProviderSendId() & ".json")
    var refused = false
    try: a.exportTaskCheckpoint(newTaskState(nil), path)
    except ValueError as e:
      refused = true
      check "ledger" in e.msg
    check refused and not fileExists(path)

  test "a second controller cannot reopen a stale allowance on the same backend":
    let storage = newMemoryStorageBackend()
    let p = Probe()
    let cfg = AgentConfig(enableTracing: false, maxProviderSends: 1)
    let a = newAgent(p, storage = storage, config = cfg)
    let b = newAgent(p, storage = storage, config = cfg)
    check a.runSync("A").status == rsCompleted
    check b.runSync("B").status == rsSuspended
    check p.calls == 1
  test "an unused durable ceiling remains defined when reopened":
    let storage = newMemoryStorageBackend()
    discard newAgent(offline = true, storage = storage,
      config = AgentConfig(enableTracing: false, maxProviderSends: 3, maxProviderPosts: 5))
    let b = newAgent(offline = true, storage = storage, config = AgentConfig(enableTracing: false))
    check b.config.maxProviderSends == 3
    check b.config.maxProviderPosts == 5
    check b.session.providerPosts.reservedCount == 0
  test "negative explicit timeout/retries are not interpreted as disabled":
    let a = newAgent(Probe(), config = AgentConfig(enableTracing: false))
    expect ValueError:
      discard waitFor a.executeResult("plain", emDirect,
        requestOptions = GenerationOptions(timeoutMs: -1), hasRequestOptions = true)
    expect ValueError:
      discard waitFor a.executeResult("plain", emDirect,
        requestOptions = GenerationOptions(maxRetries: -1), hasRequestOptions = true)


suite "SDK invalid per-tool configuration":
  test "invalid tool security is diagnosed before any configuration mutation":
    let a = newAgent(offline = true, tools = [configProbeTool()],
      config = AgentConfig(enableTracing: false))
    a.allowedRuntimeConfigs.incl(cfgSecurity)
    a.setToolSecurity("configProbe", secAlways)
    for invalid in [%*{"configProbe": "always"}, %*{"configProbe": 7},
                    %*{"missingTool": "secAlways"}]:
      var diagnosed = false
      try:
        a.applyRuntimeConfig(%*{"security": false, "toolSecurity": invalid})
      except ValueError as error:
        diagnosed = "toolSecurity." in error.msg
      check diagnosed
      check a.security
      check a.getToolSecurity("configProbe") == secAlways
    a.applyRuntimeConfig(%*{"toolSecurity": {"configProbe": "secStandard"}})
    check a.getToolSecurity("configProbe") == secStandard

suite "Host control policy":
  test "embedded and argument channels share bounded values and the session guard":
    let p = newOpenAIProvider(apiKey = "fixture", model = "one", lockProvider = true)
    let second = p.copyWithModel("two")
    let policy = ControlPolicy(modes: {cmEmbedded, cmArguments}, features: {cfgModel, cfgHeartbeat},
      selections: @[LLMProvider(p), second],
      acceptsValue: proc(field: string, value: JsonNode): bool =
        field == "heartbeatMs" and value.getInt() in [100, 200])
    let a = newAgent(p, config = AgentConfig(enableTracing: false, control: some(policy)))
    a.applyRuntimeConfig(%*{"heartbeatMs": 100, "model": "two"}, cmArguments)
    check a.config.heartbeatMs == 100 and a.provider.resolvedModel() == "two"
    check a.controlModels().len == 2
    check not a.canConfigureEndpoint()
    for changes in [%*{"model":"unknown","heartbeatMs":200}, %*{"heartbeatMs":201},
                    %*{"provider":{"baseUrl":"http://localhost:1234"}}, %*{"security":false}]:
      expect ValueError: a.applyRuntimeConfig(changes)
      check a.config.heartbeatMs == 100 and a.provider.resolvedModel() == "two" and a.security
    expect ValueError:
      a.applyRuntimeConfig(%*{"model":"one"}, cmInteractive)
    check a.session.tryAcquireSessionRun("live")
    expect ValueError: a.applyRuntimeConfig(%*{"heartbeatMs":200})
    a.session.releaseSessionRun("live")
    # Replacing ordinary runtime settings cannot expand the constructor's authority.
    a.config.control = none(ControlPolicy)
    a.allowedRuntimeConfigs.incl(cfgProvider)
    expect ValueError: a.setProvider(newOllamaProvider(model = "one"))
    a.setModel("one")
    check a.provider.providerKind() == p.providerKind() and a.provider.resolvedModel() == "one"

  test "provider selection uses the host instance including endpoint and options":
    let first = newOllamaProvider(model = "local")
    let chosen = newOpenAIProvider(apiKey = "fixture", model = "selected", baseUrl = "http://127.0.0.1:1/v1")
    chosen.options.maxRetries = 0
    let policy = ControlPolicy(modes: {cmEmbedded}, features: {cfgProvider, cfgModel},
      selections: @[LLMProvider(first), LLMProvider(chosen)])
    let a = newAgent(first, config = AgentConfig(enableTracing: false, control: some(policy)))
    a.applyRuntimeConfig(%*{"provider":{"kind":"openai"},"model":"selected"})
    check a.provider == chosen
    check a.session.providerPosts.reservedCount == 0
    expect ValueError: a.setProvider(newOpenAIProvider(apiKey = "other", model = "selected"))
    expect ValueError: a.setProvider("ollama", "selected")
    check a.provider == chosen

  test "a combined provider and vision change validates the selected host connection":
    let text = newOpenAIProvider(apiKey = "fixture", model = "text", baseUrl = "http://localhost:1")
    let vision = newOpenAIProvider(apiKey = "fixture", model = "fixture-vision", baseUrl = "http://localhost:2")
    vision.options.timeoutMs = 1234
    let policy = ControlPolicy(modes: {cmEmbedded}, features: {cfgProvider, cfgModel, cfgVision},
      selections: @[LLMProvider(text), LLMProvider(vision)])
    let a = newAgent(text, config = AgentConfig(enableTracing: false, control: some(policy)))
    a.applyRuntimeConfig(%*{"provider":{"kind":"openai","model":"fixture-vision"},"enableVision":true})
    check a.provider == vision and a.provider.options.timeoutMs == 1234 and modVision in a.modalities
    expect ValueError:
      a.applyRuntimeConfig(%*{"provider":{"kind":"openai","model":"text"},"enableVision":true})
    check a.provider == vision and modVision in a.modalities
    a.applyRuntimeConfig(%*{"provider":{"kind":"openai","model":"text"},"enableVision":false})
    check a.provider == text and modVision notin a.modalities
