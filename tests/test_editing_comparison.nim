## Independent byte oracle and controlled Git fixtures. No inference or credentials.
import std/[os, osproc, streams, strutils, json, tempfiles, options, tables]
import nimagent
import nimagent/lab/comparison
import nimagent/tools/work_tools

proc git(root: string, args: varargs[string]): string =
  let p = startProcess("git", workingDir = root, args = args, options = {poUsePath, poStdErrToStdOut})
  try:
    result = p.outputStream.readAll()
    doAssert p.waitForExit() == 0, result
  finally: p.close()

const
  file = "module.txt"
  original = "dup\nbase\ndup\nkey 5979\nkey 77859\ncafé\r\nfin\n0\n1\n2\n3\n4\n5\n6\n7\nlast"
  untouched = "immutable\n"

proc call(agent: Agent, name: string, args: JsonNode): JsonNode =
  let dispatched = waitFor agent.dispatchToolCall(ToolCall(id: name, name: name, arguments: $args),
    "editing fixture", "bench", decisionSource = "deterministic")
  if dispatched.state == asDenied: return %*{"status":"dispatch_denied"}
  doAssert dispatched.state == asCompleted, dispatched.rawOutput
  parseJson(dispatched.rawOutput)

proc raceWriter(repo, barrier, id: string) =
  let agent = newAgent(offline = true)
  agent.bindWorkTools(repo, @[file], stateDir = barrier / ("state-" & id))
  let revision = agent.call(WorkReadToolName, %*{"path":file})["revision"]
  writeFile(barrier / ("ready-" & id), "")
  for i in 0..<3000:
    if fileExists(barrier / "go"): break
    sleep(10)
  doAssert fileExists(barrier / "go")
  let reply = agent.call(WorkEditToolName, %*{"path":file,"expectedRevision":revision,
    "oldText":"base","newText":id})
  writeFile(barrier / ("result-" & id), reply["status"].getStr)

proc race(repo, root: string) =
  let copy = root / "race-repo"
  discard git(root, "clone", "-q", "--no-hardlinks", repo, copy)
  var children: seq[Process]
  try:
    for id in ["alice","bob"]:
      children.add(startProcess(getAppFilename(), args = ["--writer",copy,root,id],
        options = {poParentStreams}))
    for i in 0..<3000:
      if fileExists(root / "ready-alice") and fileExists(root / "ready-bob"): break
      sleep(10)
    doAssert fileExists(root / "ready-alice") and fileExists(root / "ready-bob")
    writeFile(root / "go", "")
    for child in children: doAssert child.waitForExit(30000) == 0
    var winners = 0
    for id in ["alice","bob"]:
      case readFile(root / ("result-" & id))
      of "ok":
        inc winners
        doAssert readFile(copy / file) == original.replace("base",id)
      of "denied", "stale_revision": discard
      else: doAssert false, "unexpected race result"
    doAssert winners == 1
  finally:
    for child in children:
      if child.running: child.terminate()
      child.close()

type MeteredFixture = ref object of LLMProvider
  turns: int
  schemaBytes: int

method generate(p: MeteredFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.turns
  p.schemaBytes = ($toolsSchema).len
  result = assistantMsg("reported")
  if p.turns == 1: result.usage = TokenUsage(isReported: true, totalTokens: 7, promptTokens: 5, completionTokens: 2)

proc verifyTrialIsolation(repo, root: string) =
  let comparison = newComparison(repo, "inspect", @[file],
    provider = proc(): LLMProvider = MeteredFixture(options: defaultGenerationOptions()))
  let a = comparison.prepareTrial(esPatch, root)
  defer: a.close()
  let b = comparison.prepareTrial(esHashline, root)
  defer: b.close()
  doAssert a.agent.session.sessionId != b.agent.session.sessionId
  doAssert a.baseCommit == b.baseCommit and a.directory != b.directory
  doAssert a.agent.config.maxSteps == b.agent.config.maxSteps
  doAssert a.agent.config.maxProviderSends == b.agent.config.maxProviderSends
  doAssert a.agent.config.maxProviderPosts == b.agent.config.maxProviderPosts
  doAssert a.agent.storage.toolCallBudget.maxPosts == b.agent.storage.toolCallBudget.maxPosts
  doAssert a.agent.storage.toolCallBudget != b.agent.storage.toolCallBudget
  a.agent.session.setFact("private", "only A")
  doAssert b.agent.session.getFact("private") == ""
  let outside = a.agent.call(WorkReadToolName, %*{"path": b.workspace / file})
  doAssert outside["status"].getStr in ["denied","dispatch_denied"]
  writeFile(a.workspace / file, "A change")
  doAssert readFile(b.workspace / file) == original
  let oracle: TrialOracle = proc(w: string): bool = readFile(w / file) == original
  let first = a.runTrial(oracle)
  let missing = a.runTrial(oracle)
  let independent = b.runTrial(oracle)
  doAssert first["reportedTokenDelta"].getInt == 7 and not first["verified"].getBool, $first & " " & a.agent.listGoals[0].transitionReason
  doAssert missing["reportedTokenDelta"].kind == JNull
  doAssert independent["reportedTokenDelta"].getInt == 7 and independent["verified"].getBool
  for row in [first, missing, independent]:
    doAssert row["providerSends"].getInt == 1 and row["providerCost"].kind == JNull
    doAssert row["schemaBytesByInference"].len == 1
  doAssert independent["schemaBytesByInference"][0].getInt == MeteredFixture(b.agent.provider).schemaBytes

proc test(root: string): JsonNode =
  let repo = root / "seed"
  createDir(repo)
  writeFile(repo / file, original)
  writeFile(repo / "readonly", untouched)
  discard git(repo, "init", "-q")
  discard git(repo, "add", ".")
  discard git(repo, "-c", "user.name=Fixture", "-c", "user.email=fixture@invalid", "commit", "-qm", "base")
  race(repo, root)
  verifyTrialIsolation(repo, root)
  result = newJArray()
  for scenario in ["simple", "multi", "insert", "delete", "ambiguous", "collision",
                   "format", "stale", "concurrent", "outside", "bad_last_block"]:
    var before = "base"
    var after = "next"
    var target = file
    case scenario
    of "multi":
      before = original[original.find("base")..^1]
      after = before.replace("base","next").replace("last","changed")
    of "insert": after = "base\ninserted"
    of "delete": before = "base\n"; after = ""
    of "ambiguous": before = "dup"; after = "second"
    of "collision": before = "key 77859"; after = "target"
    of "format": before = "café"; after = "thé"
    of "outside": target = "readonly"; before = untouched; after = "other\n"
    else: discard
    let seed = readFile(repo / target)
    let desired = if scenario == "ambiguous": original.replace("base\ndup", "base\nsecond")
                  else: seed.replace(before, after)
    writeFile(repo / target, desired)
    let patch = git(repo, "diff", "--no-ext-diff", "--", target)
    writeFile(repo / target, seed)
    if scenario == "multi": doAssert patch.count("\n@@ ") == 2
    let comparison = newComparison(repo, scenario, @[file])
    for strategy in [esExact,esPatch,esHashline]:
      let trial = comparison.prepareTrial(strategy, root)
      try:
        let read = trial.agent.call(WorkReadToolName, %*{"path":target})
        doAssert read["status"].getStr == "ok"
        var proposal = %*{"path":target, "expectedRevision":read["revision"]}
        case strategy
        of esExact:
          proposal["oldText"] = %before
          proposal["newText"] = %after
        of esPatch: proposal["patch"] = %patch
        of esHashline:
          let anchors = read["anchors"]
          var edits = newJArray()
          proc edit(i: int, text: string, op = "replace") =
            edits.add(%*{"first":anchors[i],"last":anchors[i],"op":op,"text":text})
          case scenario
          of "multi": edit(1,"next\n"); edit(anchors.len-1,"changed")
          of "insert": edit(1,"inserted\n","after")
          of "delete": edit(1,"")
          of "ambiguous": edit(2,"second\n")
          of "collision":
            doAssert anchors[3].getStr.split(':')[1] == anchors[4].getStr.split(':')[1]
            edit(4,"target\n")
          of "format": edit(5,"thé\r\n")
          of "outside": edit(0,after)
          else: edit(1,"next\n")
          proposal["edits"] = edits
        of esDeclared: doAssert false
        var expectedStatus = "ok"
        var expectedFile = desired
        var initial = original
        if scenario == "stale":
          initial = "newer writer\n"
          writeFile(trial.workspace / file, initial)
          expectedStatus = "stale_revision"
        elif scenario == "outside": expectedStatus = "denied"
        elif scenario == "ambiguous" and strategy == esExact: expectedStatus = "invalid_edit"
        elif scenario == "bad_last_block":
          case strategy
          of esHashline:
            proposal["edits"].add(%*{"first":"5:00000000","last":"5:00000000","op":"replace","text":"x"})
          of esPatch: proposal["patch"] = %(patch & "@@ -99 +99 @@\n-missing\n+x\n")
          of esExact: proposal["oldText"] = %"absent"
          of esDeclared: doAssert false
          expectedStatus = "invalid_edit"
        elif scenario == "concurrent": expectedStatus = "denied"
        if expectedStatus != "ok": expectedFile = initial
        let competing = scenario == "concurrent"
        proc exercise(t: ComparisonTrial): JsonNode =
          if not competing: return t.agent.call(WorkEditToolName, proposal)
          # A second OS process holds the same advisory lock during dispatch.
          let path = t.workspace / ".git" / "nimagent-worktools.lock"
          let locker = startProcess("python3", args = ["-u","-c",
            "import fcntl,sys; f=open(sys.argv[1],'a'); fcntl.lockf(f,fcntl.LOCK_EX); print('ready'); input()",path],
            options = {poUsePath})
          try:
            doAssert locker.outputStream.readLine() == "ready"
            result = t.agent.call(WorkEditToolName, proposal)
            doAssert t.agent.journal.indeterminateActions.len == 0,
              "A lock refusal before native invocation must not leave a pending effect"
            let records = t.agent.journal.actions
            var confirmedSkip = false
            for _, rec in records.pairs:
              if rec.toolName == WorkEditToolName and rec.effectSkipped and rec.effectConfirmed:
                confirmedSkip = rec.effectOutcome == "epsAbsent"
            doAssert confirmedSkip, "Lock refusal must be recorded as confirmed non-invocation"
          finally:
            locker.inputStream.writeLine("done")
            locker.inputStream.flush()
            discard locker.waitForExit()
            locker.close()
        let row = trial.runTrial(proc(w: string): bool =
          let expectedStatus = if expectedFile == original: "" else: " M " & file & "\n"
          git(w, "status", "--porcelain=v1", "--ignored", "--untracked-files=all") == expectedStatus and
            git(w, "diff", "--summary").len == 0 and git(w, "diff", "--cached", "--name-only").len == 0 and
            readFile(w / file) == expectedFile and readFile(w / "readonly") == untouched, exercise)
        let actual = readFile(trial.workspace / file)
        row["partialWrite"] = %(actual != initial and actual != desired)
        row["expectedStatus"] = %expectedStatus
        doAssert row["verified"].getBool and not row["partialWrite"].getBool, $row
        doAssert row["execution"]["status"].getStr == expectedStatus, $row
        if expectedStatus == "ok":
          doAssert row["execution"]["artifactId"].getStr in trial.agent.session.artifactIds
        doAssert row["providerSends"].getInt == 0
        result.add(row)
      finally: trial.close()

when isMainModule:
  if paramCount() == 4 and paramStr(1) == "--writer":
    raceWriter(paramStr(2), paramStr(3), paramStr(4))
    quit(0)
  let root = createTempDir("nimagent-a2-", "")
  try:
    let rows = test(root)
    if paramCount() == 1: writeFile(paramStr(1), rows.pretty)
    echo "PASS ", rows.len, " edit comparisons"
  finally: removeDir(root)
