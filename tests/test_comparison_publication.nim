## A successful byte oracle does not authorize publishing an interrupted or unmetered run.
import std/[json, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/lab/comparison
import nimagent/tools/work_tools
import nimagent/workspace/fingerprint

type
  Scenario = enum interrupted, unknownUsage, completed, customInference, localExercise
  Fixture = ref object of LLMProvider
    scenario: Scenario
    turns: int

method generate(p: Fixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.turns
  if p.turns == 1:
    let edit = %*{"path":"source", "expectedRevision":sha256Hex("before\n"),
      "oldText":"before", "newText":"after"}
    result = assistantMsg("", @[ToolCall(id:"one", name:WorkEditToolName, arguments: $edit)])
  elif p.scenario == interrupted:
    raise newException(IOError, "fixture interrupted after the edit")
  else:
    result = assistantMsg("finished")
  if p.scenario != unknownUsage or p.turns == 1:
    result.usage = TokenUsage(isReported:true, promptTokens:2, completionTokens:1, totalTokens:3)

proc checked(root: string, args: openArray[string]): string =
  let git = runGit(root,args)
  doAssert git.exitCode == 0, git.output
  git.output.strip()

proc verifyScenario(scenario: Scenario) =
  let root = createTempDir("comparison-publication-", "")
  defer: removeDir(root)
  let seed = root / "seed"
  createDir(seed)
  writeFile(seed / "source", "before\n")
  discard checked(seed, ["init","-q"])
  discard checked(seed, ["add","source"])
  discard checked(seed, ["-c","user.name=Fixture","-c","user.email=fixture@invalid","commit","-qm","base"])
  let plan = newComparison(seed, "change source", @["source"],
    provider = proc(): LLMProvider = Fixture(options:defaultGenerationOptions(), scenario:scenario))
  let trial = plan.prepareTrial(esExact,root,candidateWorkspace=true,publishVerified=true)
  defer: trial.close()
  var exercise: TrialExercise
  if scenario == customInference:
    exercise = proc(t: ComparisonTrial): JsonNode =
      discard t.agent.runSync(t.objective)
      %*{"runStatus": $rsCompleted}
  elif scenario == localExercise:
    exercise = proc(t: ComparisonTrial): JsonNode =
      writeFile(t.workspace / "source", "after\n")
      %*{"status":"edited"}
  let row = trial.runTrial(proc(w: string): bool = readFile(w / "source") == "after\n", exercise)
  doAssert row["verified"].getBool
  doAssert row["providerPosts"].getInt == 0
  let published = checked(seed, ["for-each-ref", "--format=%(objectname)", "refs/nimagent/candidates/"])
  if scenario in {completed, localExercise}:
    if scenario == completed: doAssert row["reportedTokenDelta"].getInt == 6
    else: doAssert row["providerSends"].getInt == 0
    doAssert row["candidate"]["publication"]["published"].getBool
    doAssert published.len > 0
    if published.len > 0: doAssert checked(seed, ["show", published & ":source"]) == "after"
  else:
    let reason = row["candidate"]["publicationSkipReason"].getStr
    case scenario
    of interrupted:
      doAssert reason == "run_interrupted" and row["execution"]{"runStatus"}.getStr != $rsCompleted
    of unknownUsage:
      doAssert reason == "usage_unknown" and row["reportedTokenDelta"].kind == JNull
    of customInference:
      doAssert reason == "unverified_exercise_completion" and row["reportedTokenDelta"].getInt == 6
    else: discard
    doAssert published.len == 0
    doAssert row["candidate"]{"publication","published"}.getBool == false
    for event in trial.agent.journal.events:
      doAssert not (event.kind == jekToolStarted and event.attributes{"toolName"}.getStr == "candidatePublication")
  doAssert readFile(seed / "source") == "before\n"

suite "comparison publication eligibility":
  test "successful edit followed by a provider failure":
    verifyScenario(interrupted)
  test "successful final response with missing usage":
    verifyScenario(unknownUsage)
  test "completed and metered run publishes the independently verified bytes":
    verifyScenario(completed)
  test "provider-backed custom exercise needs a runtime-confirmed terminal outcome":
    verifyScenario(customInference)
  test "a local deterministic exercise can publish without provider usage":
    verifyScenario(localExercise)
