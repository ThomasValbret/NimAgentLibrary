## External NodeRunner prototype for a trusted, bounded worker fixture.
import std/[json, options, os, osproc, streams, sequtils]
import core/[state, types, ids, delta]

type Operator = proc(request: JsonNode): JsonNode {.gcsafe.}

proc catalogNode(worker, store: string, operator: Operator): NodeRunner =
  result.run = proc(ctx: NodeContext): NodeOutcome {.gcsafe.} =
    try:
      if ctx.inbox.len != 1 or ctx.inbox[0].kind != mkData or ctx.inbox[0].payload{"objective"}.getStr.len == 0:
        raise newException(ValueError, "Expected one objective")
      let process = startProcess(worker, args = [store], options = {})
      defer:
        if process.running: process.terminate()
        discard process.waitForExit()
        process.close()
      let previous = ctx.stateSnapshot.getSlot(SlotId("receipt"))
      process.inputStream.writeLine($(%*{"objective":ctx.inbox[0].payload["objective"],
        "resume":previous.isSome and previous.get.kind == JObject and previous.get.hasKey("session")}))
      process.inputStream.flush()
      while true:
        var line: string
        if not process.outputStream.readLine(line): raise newException(IOError, "Worker ended without a result")
        let frame = parseJson(line)
        case frame["frame"].getStr
        of "info":
          result.info.add(InfoEvent(nodeId:ctx.node.id, kind:frame["kind"].getStr, meta:frame))
        of "approval":
          process.inputStream.writeLine($operator(frame))
          process.inputStream.flush()
        of "result":
          if process.waitForExit() != 0: raise newException(IOError,"Worker failed after reply")
          case frame["status"].getStr
          of "rsCompleted", "rsSuspended", "rsBlocked", "rsPartial":
            result.deltas.add(Delta(sourceNode:ctx.node.id, slotId:SlotId("receipt"),
              op:doSet, value:frame, step:ctx.step))
          of "rsFailed":
            result.err = some(RuntimeError(kind:ekNode, code:frame["code"].getStr,
              nodeId:ctx.node.id, step:ctx.step, meta:frame))
          else: raise newException(ValueError,"Unrecognized run status")
          return
        else: raise newException(ValueError, "Unexpected worker frame")
    except CatchableError:
      result.err = some(RuntimeError(kind:ekNode, code:"agent_bridge_failure", nodeId:ctx.node.id, step:ctx.step))

let worker = absolutePath(paramStr(1))
let storage = absolutePath(paramStr(2))
let runner = catalogNode(worker, storage, proc(q:JsonNode):JsonNode =
  # Test operator. A deployed controller authenticates an actual approver here.
  %*{"session":q["session"],"run":q["run"],"action":q["action"],"approved":q["tool"].getStr=="lookup",
     "decisionId":"operator-7"})
let slot = SlotId("receipt")
var current = newState(@[SlotDecl(id:slot, slotType:stJsonObject)]).state
proc advance(step:int): NodeOutcome =
  let ctx = NodeContext(step:step, node:NodeDef(id:NodeId("lookup"), factoryId:"catalog"),
    stateSnapshot:current.snapshotState(), inbox: @[Envelope(kind:mkData, payload: %*{"objective":"Check edition"})])
  result = runner.run(ctx)
  doAssert result.err.isNone and result.deltas.len == 1
  doAssert current.applyDeltas(result.deltas, cpFailClosed).ok
let first = advance(1)
let receipt = current.getSlot(slot).get
doAssert receipt["status"].getStr == "rsCompleted" and receipt["text"].getStr == "edition-7"
doAssert first.info.countIt(it.kind == "jekToolCompleted" and it.meta["run"] == receipt["run"]) == 1
doAssert first.info.countIt(it.kind == "jekApprovalDecided") == 1
let second = advance(2)
let stopped = current.getSlot(slot).get
doAssert stopped["status"].getStr == "rsSuspended" and stopped["code"].getStr == "provider_send_registry_exhausted"
doAssert stopped["session"] == receipt["session"] and stopped["run"] != receipt["run"]
doAssert second.info.countIt(it.kind == "jekToolStarted") == 0
echo "PASS NodeRunner, controlled approval, observed action, Delta, resumed worker and durable ceiling"
