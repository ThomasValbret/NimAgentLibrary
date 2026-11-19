## Installed consumer: repair a disposable Git checkout with public tools.
## Full journey: explicit OpenAI-compatible API only (see journey_api_provider.nim).
## args: REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST
##
## Opt-in private wire capture (network profiles only): set NIMAGENT_CAPTURE_EXCHANGES
## to a JSONL path. Bodies are scrubbed of Authorization lines and sk-* prefixes
## before append; other secrets may remain — treat the file as private (mode 0600).
import std/[os, options, strutils]
import nimagent
import nimagent/worktools
when defined(usageFixture): import ./usage_fixture
else: import ./journey_api_provider
import ./repair_stop_report

when not NimAgentNoNetwork:
  proc scrubCaptureBody(text: string): string =
    ## Minimal secret scrub for journey captures (keys never written).
    result = text
    var lower = result.toLowerAscii()
    var guard = 0
    while guard < 32:
      inc guard
      let idx = lower.find("authorization")
      if idx < 0: break
      var endIdx = idx
      while endIdx < result.len and result[endIdx] notin {'\n', '\r'}:
        inc endIdx
      result = result[0 ..< idx] & "Authorization: <redacted>" & result[endIdx .. ^1]
      lower = result.toLowerAscii()
    guard = 0
    while guard < 64:
      inc guard
      let idx = result.find("sk-")
      if idx < 0: break
      var j = idx + 3
      while j < result.len and result[j] notin {' ', '"', '\n', '\r', ',', '}', '&'}:
        inc j
      result = result[0 ..< idx] & "sk-<redacted>" & result[j .. ^1]

if paramCount() != 4:
  quit("usage: repair REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST", 2)
let session = newSession()
var provider: LLMProvider
when defined(usageFixture):
  provider = usageProvider("repair") # Explicit deterministic acceptance fixture.
else:
  provider = requireApiJourneyProvider("repair")
provider.options.maxRetries = 0
provider.options.timeoutMs = parseInt(getEnv("NIMAGENT_API_TIMEOUT_MS", "180000"))
# 1024 was observed to truncate mid-workEdit (finish_reason=length, 1024 completion
# tokens) on HTTPS-direct A-main; keep override via NIMAGENT_API_MAX_TOKENS.
provider.options.maxTokens = some(parseInt(getEnv("NIMAGENT_API_MAX_TOKENS", "4096")))
let postCap = parseInt(getEnv("NIMAGENT_API_MAX_POSTS", "8"))
const VerifyCommandId = "verify"
let agent = newAgent(provider = provider, session = session,
  tools = newWorkTools(absolutePath(paramStr(1)), session,
    modifiableFiles = @[paramStr(2)],
    commands = @[approvedCommand(VerifyCommandId, "python3", @[absolutePath(paramStr(3))])]),
  config = AgentConfig(enableTracing: false, maxSteps: max(postCap, 4),
    maxProviderSends: postCap, maxProviderPosts: postCap))

when not NimAgentNoNetwork:
  let capturePath = getEnv("NIMAGENT_CAPTURE_EXCHANGES").strip()
  var captureStore: ExchangeCaptureStore = nil
  if capturePath.len > 0:
    let parent = parentDir(capturePath)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    # Restrictive mode before any append (private artefact; not for the repo).
    writeFile(capturePath, "")
    setFilePermissions(capturePath, {fpUserRead, fpUserWrite})
    captureStore = newExchangeCaptureStore(capturePath)
    agent.journal.attachExchangeCapture(captureStore)
    setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
        httpCode: int, outcome: ExchangeCaptureOutcome) =
      captureStore.recordExchangeCapture(
        providerCaptureRunId(), attemptId,
        scrubCaptureBody(requestBody), scrubCaptureBody(responseBody),
        httpCode, sessionId = providerCaptureSessionId(),
        outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
else:
  let capturePath = ""

let sources = newAutonomousContextStore()
# An authorized host read seeds bounded evidence; subsequent actions are model choices.
let initial = waitFor agent.dispatchToolCall(ToolCall(id: "seed-source", name: WorkReadToolName,
  arguments: $(%*{"path": paramStr(2)})), paramStr(4), "seed-context")
if initial.state != asCompleted: quit("Initial source read did not complete", 1)
let evidence = parseJson(initial.rawOutput)
if evidence["status"].getStr() != "ok" or evidence["truncated"].getBool():
  quit("Source must fit the bounded seed read; select a smaller source or raise explicit host limits", 1)
discard sources.putContextSource(paramStr(2), evidence["content"].getStr())
agent.useContext(sources, maxContextTokens = 8192)
let reply = agent.runSync(paramStr(4) & " Inspect sources with the tools. Use the revision from workRead for workEdit. " &
  "Run the approved verify command after editing. Report only observed results and remaining limits.")
echo "Response: ", reply.status, " ", reply.text
if reply.code.len > 0 or reply.message.len > 0:
  echo "RunCode: ", reply.code, " message=", reply.message.replace('\n', ' ')
for action in agent.toolActions(reply):
  echo "Action: ", action.actionId, " ", action.state, " tool=", action.toolName
var toolMsgs: seq[Message] = @[]
for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo "Tool: ", message.toolName, " ", message.content
    toolMsgs.add(message)
let stop = summarizeRepairStop(reply, toolMsgs, verifyCommandId = VerifyCommandId)
echo formatRepairStop(stop)
when not NimAgentNoNetwork:
  if capturePath.len > 0:
    echo "Capture: ", capturePath,
      " (private; scrubbed Authorization lines and sk-* prefixes only — other secrets may remain)"
    clearProviderExchangeCapture()
# Host success: rsCompleted + applied edit + approved verify for that final state.
if not repairSucceeded(stop):
  quit(1)
