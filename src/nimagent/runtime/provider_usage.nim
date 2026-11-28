## Optional OpenAI-compatible provider integration for usage-cost records.
import ../core/features
import ../providers/base
when NimAgentWithUsageCosts and NimAgentWithOpenAI:
  import std/strutils
  import ../providers/openai_compatible
import ./usage_costs
export usage_costs

proc attachUsageCostsEmitter*(
  provider: LLMProvider,
  runId: string,
  scenario: string = "",
  transport: UsageCostTransport = nil,
  endpoint: string = "",
  queueDir: string = "",
  project: string = "",
  qaProjection = qpExcludeSources,
  runDir: string = ""
): UsageCostEmitter =
  ## Creates a disk-backed usage-cost emitter under `runDir` (or custom
  ## `queueDir`) and binds it to an OpenAI-compatible provider when applicable.
  ## Returns nil without creating a queue when the compile-time profile disables telemetry.
  when not (NimAgentWithUsageCosts and NimAgentWithOpenAI):
    return nil
  else:
    if provider == nil or runId.strip().len == 0:
      return nil
    if not (provider of OpenAIProvider):
      return nil
    let oai = OpenAIProvider(provider)
    let effQueueDir =
      if queueDir.strip().len > 0: queueDir.strip()
      else: defaultUsageCostsQueueDir(runDir)
    let effProject =
      if project.strip().len > 0: project.strip()
      else: DefaultUsageCostsProject
    let emitter = newUsageCostEmitter(
      runId = runId,
      queueDir = effQueueDir,
      project = effProject,
      runnerId = DefaultUsageCostsRunnerId,
      scenario = scenario,
      endpoint = endpoint,
      qaProjection = qaProjection,
      transport = transport
    )
    oai.usageCosts = emitter
    return emitter

proc usageCostsEmitterFromProvider*(provider: LLMProvider): UsageCostEmitter =
  when NimAgentWithUsageCosts and NimAgentWithOpenAI:
    if provider != nil and provider of OpenAIProvider:
      return OpenAIProvider(provider).usageCosts
  return nil
