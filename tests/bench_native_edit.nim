## One Linux measurement per process. scripts/qa/native_edit_bench.py prepares fresh fixtures.
import std/[json, os, strutils, monotimes, times, posix]
import nimagent
import nimagent/tools/work_tools
import nimagent/workspace/fingerprint

proc call(agent: Agent, name: string, args: JsonNode): JsonNode =
  let action = waitFor agent.dispatchToolCall(ToolCall(id: name, name: name, arguments: $args),
    "native-edit benchmark", "deterministic", decisionSource = "deterministic")
  doAssert action.state == asCompleted, action.rawOutput
  result = parseJson(action.rawOutput)
  doAssert result["status"].getStr == "ok", $result

proc cpuUs(usage: Rusage): int64 =
  (int64(usage.ru_utime.tv_sec) + int64(usage.ru_stime.tv_sec)) * 1_000_000 +
    int64(usage.ru_utime.tv_usec) + int64(usage.ru_stime.tv_usec)

proc usage(who: cint): Rusage =
  doAssert getrusage(who, addr result) == 0

proc ioCounters(): JsonNode =
  result = newJObject()
  for line in readFile("/proc/self/io").splitLines:
    let words = line.splitWhitespace()
    if words.len == 2:
      result[words[0][0..^2]] = %parseBiggestInt(words[1])

proc procRss(key: string): int64 =
  for line in readFile("/proc/self/status").splitLines:
    let fields = line.splitWhitespace()
    if fields.len == 3 and fields[0] == key & ":" and fields[2] == "kB":
      return parseBiggestInt(fields[1])
  raise newException(IOError, "Missing Linux RSS field " & key)

proc main() =
  when not defined(nimAllocStats):
    {.error: "Compile with -d:nimAllocStats to measure ORC allocation calls".}
  let root = absolutePath(paramStr(1))
  let stateDir = absolutePath(paramStr(2))
  let native = paramStr(3) == "native"
  var limits = defaultWorkToolLimits()
  limits.nativeEdit = native
  let agent = newAgent(offline = true)
  let name = "source.txt"
  agent.bindWorkTools(root, @[name], limits = limits, stateDir = stateDir)
  let previous = readFile(root / name)
  let wanted = previous.replace("unique marker", "repaired marker")
  let startRss = procRss("VmRSS")
  let initialCpu = usage(RUSAGE_SELF)
  let initialChild = usage(RUSAGE_CHILDREN)
  let initialIo = ioCounters()
  let initialAlloc = getAllocStats()
  let start = getMonoTime()
  let read = agent.call(WorkReadToolName, %*{"path":name})
  let edit = agent.call(WorkEditToolName, %*{"path":name, "expectedRevision":read["revision"],
    "oldText":"unique marker", "newText":"repaired marker"})
  doAssert edit["applied"].getBool and readFile(root / name) == wanted
  let elapsedUs = (getMonoTime() - start).inMicroseconds
  let allocated = getAllocStats() - initialAlloc
  let finalCpu = usage(RUSAGE_SELF)
  let finalChild = usage(RUSAGE_CHILDREN)
  let finalIo = ioCounters()
  var row = %*{"backend": paramStr(3), "bytes": previous.len, "elapsedUs": elapsedUs,
    "selfCpuUs": cpuUs(finalCpu) - cpuUs(initialCpu), "childCpuUs": cpuUs(finalChild) - cpuUs(initialChild),
    "maxSelfRssKiB": finalCpu.ru_maxrss, "maxChildRssKiB": finalChild.ru_maxrss,
    "startingRssKiB": startRss, "imageHighWaterKiB": procRss("VmHWM")}
  row["nativeIO"] = if native: edit["nativeIO"] else: newJNull()
  for key, count in fieldPairs(allocated): row[key] = %count
  for key in ["rchar", "wchar", "read_bytes", "write_bytes"]:
    row[key] = %(finalIo[key].getBiggestInt - initialIo[key].getBiggestInt)
  # A standalone snapshot on the resulting state; no subtraction from end-to-end timing.
  let mandate = WorkspaceMandate(repoPath: root, worktreePath: root, baseCommit: paramStr(4),
                                 modifiableFiles: @[name])
  let snapStart = getMonoTime()
  let snapshot = computeWorktreeSnapshot(mandate)
  row["postSnapshotUs"] = %(getMonoTime() - snapStart).inMicroseconds
  doAssert snapshot.sourceFingerprint == edit["postSourceFingerprint"].getStr
  writeFile(paramStr(5), $row)

main()
