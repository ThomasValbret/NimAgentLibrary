import std/[json, strutils, unittest]
import nimagent
import nimagent/runtime/[trace_feed, errors]

suite "Independent outward-only trace feed":
  test "read-only capture without any control policy or crypto":
    let a=newAgent("trace-only",offline=true)
    check not a.allowsControl(cmRemote)
    let metadata=newTraceFeed(a.journal,a.session.sessionId)
    let selective=newTraceFeed(a.journal,a.session.sessionId,
      fullKinds={jekRunStarted,jekInferenceCompleted})
    defer: metadata.close()
    defer: selective.close()
    discard a.journal.emitEvent(jekRunStarted,message="USER_PROMPT_CANARY")
    discard a.journal.emitEvent(jekInferenceCompleted,message="REPLY_CANARY")
    discard a.journal.emitEvent(jekToolCompleted,message="TOOL_CANARY")
    let m=metadata.readTrace(0)
    let s=selective.readTrace(0)
    check m["records"].len==3
    check "USER_PROMPT_CANARY" notin $m
    check "REPLY_CANARY" notin $m
    check "TOOL_CANARY" notin $m
    check "USER_PROMPT_CANARY" in $s
    check "REPLY_CANARY" in $s
    check "TOOL_CANARY" notin $s
    check s["records"][0]["event"]["diagnosticMode"].getStr()=="full"
    selective.close()
    discard a.journal.emitEvent(jekRunCompleted,message="after close")
    check selective.readTrace(0)["latestSeq"].getInt()==3
    check metadata.readTrace(0)["latestSeq"].getInt()==4
    check not a.runCancellation.cancellationRequested()

  test "bounded retention, omission and independent copied records":
    let j=newExecutionJournal("bounded")
    let f=newTraceFeed(j,"bounded",fullKinds={jekRunStarted},capacity=2,
      maxRecordBytes=1024,maxRetainedBytes=2048)
    defer: f.close()
    discard j.emitEvent(jekRunStarted,message=repeat("X",8192))
    let oversized=f.readTrace(0)
    check oversized["omittedRecords"].getInt()==1
    check oversized["records"][0]["omitted"].getBool()
    discard j.emitEvent(jekRunStarted,message="one")
    discard j.emitEvent(jekRunStarted,message="two")
    let batch=f.readTrace(0)
    check batch["gap"].getBool()
    check batch["records"].len==2
    batch["records"][0]["event"]["message"] = %"changed"
    check "changed" notin $f.readTrace(0)
    check f.readTrace(2)["records"].len==1
