## Prepare two OpenAI configurations without credentials or inference.
import std/[os, json]
import nimagent
import nimagent/lab/comparison
import nimagent/tools/work_tools

when isMainModule:
  if paramCount() != 5: quit("Usage: prepare_comparison REPO FILE OBJECTIVE MODEL OUTPUT_DIR", 64)
  let model = paramStr(4)
  let experiment = newComparison(paramStr(1), paramStr(3), @[paramStr(2)],
    provider = proc(): LLMProvider = newOpenAIProvider(apiKey = "", model = model,
      lockProvider = true, lockModel = true))
  var rows = newJArray()
  for strategy in [esPatch, esHashline]:
    let trial = experiment.prepareTrial(strategy, paramStr(5))
    try:
      rows.add(%*{"strategy": $strategy, "workspace": trial.workspace, "base": trial.baseCommit,
        "objective": trial.objective, "model": trial.agent.provider.resolvedModel(),
        "session": trial.agent.session.sessionId, "schema":trial.agent.tools.getToolsSchema(),
        "sends": trial.agent.session.providerSends.reservedCount})
    finally: trial.close()
  echo rows.pretty
