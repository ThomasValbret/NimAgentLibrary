## nim c -d:nimagentProfile=offline --path:src -r examples/example_work_tools.nim [repo]
## Reads only; no model call, command launch or edit is performed by this example.
import std/os
import nimagent
import nimagent/tools/work_tools

let root = if paramCount() > 0: paramStr(1) else: getCurrentDir()
let session = newSession()
let agent = newAgent(offline = true, session = session,
  tools = newWorkTools(root, session, modifiableFiles = @["README.md"],
    commands = @[approvedCommand("check", "git", @["diff", "--check"])]))
let result = waitFor agent.dispatchToolCall(
  ToolCall(id: "read-readme", name: WorkReadToolName,
    arguments: "{\"path\":\"README.md\",\"maxBytes\":1024}"),
  "Inspect the project", "example-work", decisionSource = "deterministic")
echo result.rawOutput
