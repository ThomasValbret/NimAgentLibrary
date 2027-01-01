## Compile and run without a model, API key or network request.
import nimagent
import nimagent/testing

let model = newScriptedProvider([assistantMsg("Hello")])
let agent = newAgent(model, tools = [])
let reply = agent.runSync("Say hello.")
doAssert reply.status == rsCompleted
doAssert reply.text == "Hello" and model.calls == 1
echo reply.text
