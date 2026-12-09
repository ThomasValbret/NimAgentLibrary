## Exercise real compiler/runtime acceptance against a private candidate snapshot.
## Only deterministic synthetic code; not a sandbox for arbitrary model output.
import std/[os, strutils, json, tempfiles, unittest]
import nimagent
import nimagent/workspace/[candidate, fingerprint, goal_verifier, markdown_goal]
import nimagent/utils/platform

suite "Bounded Markdown draft contract":
  let spec=MarkdownDraftSpec(path:"report.md",maxBytes:4096,minWords:4,
    sections: @[DraftSection(heading:"## Findings",minWords:2),
      DraftSection(heading:"## Conclusion",minWords:2)],
    forbiddenLiterals: @["TODO"])
  test "sections must be real, unique, ordered and substantive":
    check not checkMarkdownDraft("## Findings\nOne two\n```md\n## Conclusion\nFake prose\n```\n",spec).passed
    check not checkMarkdownDraft("## Conclusion\nOne two\n## Findings\nThree four\n",spec).passed
    check not checkMarkdownDraft("## Findings\nOne two\n## Findings\nOne two\n## Conclusion\nThree four",spec).passed
    check not checkMarkdownDraft("## Findings\nOne\n## Conclusion\nThree four",spec).passed
    check not checkMarkdownDraft("## Findings\nOne two\n## Conclusion\nThree four TODO",spec).passed
    check checkMarkdownDraft("## Findings\nOne two\n## Conclusion\nThree four\n",spec).passed
  test "host path escapes and missing bounds are refused":
    var invalid=spec
    invalid.path="../report.md"
    expect ValueError: discard checkMarkdownDraft("",invalid)
    invalid=spec
    invalid.maxBytes=0
    expect ValueError: discard checkMarkdownDraft("",invalid)

when NimAgentPlatformLinux:
  type DraftFixture = ref object of LLMProvider
    calls:int
    sawMissingSection:bool

  method generate(p:DraftFixture,messages:seq[Message],toolsSchema:JsonNode=nil,
      forceJson:bool=false):Future[Message] {.async.} =
    inc p.calls
    var prompt=""
    for m in messages: prompt.add(m.content & "\n")
    case p.calls
    of 1:
      return assistantMsg("The whole report is complete.")
    of 2:
      p.sawMissingSection="draft_missing_section" in prompt
      return assistantMsg("",@[ToolCall(id:"draft-repair",name:"workspaceWrite",
        arguments: $(%*{"path":"report.md","content":"## Findings\nThe observed fact remains documented.\n## Conclusion\nThe retained evidence supports a bounded conclusion.\n","allowOverwrite":true}))])
    else:
      return assistantMsg("The missing conclusion is now written.")

  type RepairFixture = ref object of LLMProvider
    calls:int
    sawCompilerRefusal:bool

  method generate(p:RepairFixture,messages:seq[Message],toolsSchema:JsonNode=nil,
      forceJson:bool=false):Future[Message] {.async.} =
    inc p.calls
    var prompt=""
    for m in messages: prompt.add(m.content & "\n")
    case p.calls
    of 1:
      return assistantMsg("The program is ready.") # Intentionally false.
    of 2:
      p.sawCompilerRefusal="compile_failed" in prompt
      return assistantMsg("",@[ToolCall(id:"repair",name:"workspaceWrite",
        arguments: $(%*{"path":"program.nim","content":"echo 42\n","allowOverwrite":true}))])
    else:
      return assistantMsg("Repaired the program.")

  proc git(root:string,args:openArray[string]):string =
    let res=runGit(root,args)
    doAssert res.exitCode==0 and not res.launchFailed,res.output
    res.output.strip()

  proc initRepo(root:string,path="program.nim",content="echo missingSymbol\n"):string =
    createDir(root)
    discard git(root,["init","--quiet"])
    writeFile(root/path,content)
    discard git(root,["add",path])
    discard git(root,["-c","user.name=fixture","-c","user.email=fixture@example.invalid",
      "commit","--quiet","-m","fixture"])
    git(root,["rev-parse","HEAD"])

  suite "Candidate goal verifier and independent execution":
    test "false completion, actual compilation failure, goal revision, runtime output proof":
      let dir=createTempDir("nimagent-code-oracle-","")
      defer: removeDir(dir)
      let repo=dir/"repo"
      let base=initRepo(repo)
      let c=prepareCandidate(repo,base,dir/"work",@["program.nim"])
      let compiler=findExe("nim")
      require compiler.len>0
      var runs,executions=0
      var cfg=buildConfig(interfaceEnabled=false)
      cfg.workspaceRoot=c.workspace
      let p=RepairFixture(options:defaultGenerationOptions())
      let a=newAgent(p,config=cfg,
        confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          return name=="workspaceWrite" and args{"path"}.getStr()=="program.nim")
      let verifier=candidateGoalVerifier(c,"compile-and-output",proc(projection:string):GoalCheckOutcome =
        inc runs
        let build=createTempDir("nimagent-oracle-build-","",dir)
        defer: removeDir(build)
        let binary=build/"program"
        let compiled=runSubprocessArgv(compiler,
          ["c","--hints:off","--warnings:off","--nimcache:" & (build/"cache"),
           "-o:" & binary,projection/"program.nim"],workingDir=projection,
          timeoutMs=60_000,maxOutputBytes=65536,separateOutput=true)
        if compiled.launchFailed or compiled.timedOut or compiled.groupUnconfirmed or
            compiled.outputLimitExceeded:
          return GoalCheckOutcome(unverifiable:true,detail:"Compiler unavailable")
        if compiled.exitCode!=0:
          return GoalCheckOutcome(detail:"compile_failed: resolve the undeclared identifier")
        inc executions
        let ran=runSubprocessArgv(binary,[],workingDir=projection,
          timeoutMs=5000,maxOutputBytes=1024,separateOutput=true)
        if ran.launchFailed or ran.timedOut or ran.groupUnconfirmed or ran.outputLimitExceeded:
          return GoalCheckOutcome(unverifiable:true,detail:"Execution unavailable")
        if ran.exitCode!=0 or ran.stdout.strip()!="42":
          return GoalCheckOutcome(detail:"runtime_output_mismatch")
        GoalCheckOutcome(passed:true,detail:"Independent output oracle passed"))
      var opts=defaultGoalStartOptions()
      opts.successCriteria="Compile program.nim and observe exactly 42 on stdout."
      opts.maxStrategyRevisions=2
      opts.verifier=verifier
      let delivered=a.runTowardGoalSync("Correct program.nim so it compiles and prints 42.",opts)
      check delivered.attainment==gaVerifiedSuccess
      check p.sawCompilerRefusal and p.calls==3
      check runs==2 and executions==1
      check readFile(c.workspace/"program.nim")=="echo 42\n"
      check readFile(repo/"program.nim")=="echo missingSymbol\n"
      var proofs:seq[JournalEvent]
      for ev in a.journal.events:
        if ev.kind==jekStepVerified and ev.attributes{"name"}.getStr()=="compile-and-output":
          proofs.add(ev)
      require proofs.len==2
      check not proofs[0].attributes["passed"].getBool()
      check proofs[0].attributes["oracleRejected"].getBool()
      check proofs[1].attributes["passed"].getBool()
      check proofs[0].attributes["tree"]!=proofs[1].attributes["tree"]
      check a.journal.indeterminateActions.len==0

    test "false document completion, missing section, governed repair and independent review":
      let dir=createTempDir("nimagent-draft-oracle-","")
      defer: removeDir(dir)
      let repo=dir/"repo"
      let original="## Findings\nThe observed fact remains documented.\n"
      let base=initRepo(repo,"report.md",original)
      let c=prepareCandidate(repo,base,dir/"work",@["report.md"])
      var cfg=buildConfig(interfaceEnabled=false)
      cfg.workspaceRoot=c.workspace
      let p=DraftFixture(options:defaultGenerationOptions())
      let a=newAgent(p,config=cfg,
        confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          return name=="workspaceWrite" and args{"path"}.getStr()=="report.md")
      let spec=MarkdownDraftSpec(path:"report.md",maxBytes:4096,minWords:10,
        sections: @[DraftSection(heading:"## Findings",minWords:5),
          DraftSection(heading:"## Conclusion",minWords:5)])
      var reviews=0
      var opts=defaultGoalStartOptions()
      opts.successCriteria="Deliver report.md with Findings and Conclusion."
      opts.maxStrategyRevisions=2
      opts.verifier=markdownGoalVerifier(c,spec,proc(text:string):GoalCheckOutcome =
        inc reviews
        GoalCheckOutcome(passed:"bounded conclusion" in text,detail:"independent content fixture"))
      let delivered=a.runTowardGoalSync("Complete the report and preserve the findings.",opts)
      check delivered.attainment==gaVerifiedSuccess
      check p.sawMissingSection and p.calls==3 and reviews==1
      check readFile(repo/"report.md")==original
      check "## Conclusion" in readFile(c.workspace/"report.md")
      var proofs:seq[JournalEvent]
      for ev in a.journal.events:
        if ev.kind==jekStepVerified and ev.attributes{"name"}.getStr()=="markdown-draft":
          proofs.add(ev)
      require proofs.len==2
      check proofs[0].attributes["oracleRejected"].getBool
      check proofs[1].attributes["passed"].getBool
      check proofs[0].attributes["tree"]!=proofs[1].attributes["tree"]
      check a.journal.indeterminateActions.len==0

    test "mutation on a rejected projection is unavailable, not a repair trigger":
      let dir=createTempDir("nimagent-invalid-oracle-","")
      defer: removeDir(dir)
      let repo=dir/"repo"
      let c=prepareCandidate(repo,initRepo(repo),dir/"work",@["program.nim"])
      let a=newAgent(offline=true,config=buildConfig(interfaceEnabled=false,workspaceTools=false))
      let verifier=candidateGoalVerifier(c,"mutating",proc(projection:string):GoalCheckOutcome =
        writeFile(projection/"program.nim","echo 42\n")
        GoalCheckOutcome(detail:"rejected"))
      let checked=verifier(GoalRecord(),a)
      check checked.unverifiable and not checked.passed
      check checked.proofRefs.len==0
      check readFile(c.workspace/"program.nim")=="echo missingSymbol\n"
else:
  echo "SKIP: native workspace-write and real compiler repair fixture requires Linux"
