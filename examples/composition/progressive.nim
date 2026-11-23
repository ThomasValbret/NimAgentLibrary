## Configure one agent in small steps. Takes a clean Git fixture containing sample.txt.
import std/[options, os, json]
import nimagent
import nimagent/[composition, normalization, adaptation/editing]

proc configure*(root: string): Agent =
  let agent = newAgent(offline=true)
  let editor = agent.bindWorkTools(root, @["sample.txt"])
  agent.exposeTools(@["workRead","workEdit"])
  agent.customizePrompt("worktools","module.instruction",
    PromptChange(replacement: some("Read the current revision before editing.")))
  var rules = defaultNormalization()
  rules.putRule(envelopeRule("host.args","1","<arguments>","</arguments>"))
  agent.enableNormalization(rules)
  editor.forceEditStrategy(agent,esHashline)
  agent.configureEditing(editor,AdaptivePolicy(mode:pmReactive),
    TaskProfile(domain:"editing",requiredAction:"workEdit"),permitted={esHashline})
  doAssert editor.activeStrategy == esHashline
  doAssert agent.getEffectiveToolsSchema().len == 2
  agent

when isMainModule:
  let agent = configure(paramStr(1))
  doAssert agent.presentation.instructions() == "Read the current revision before editing."
