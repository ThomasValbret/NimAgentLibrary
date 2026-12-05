## Optional native line-editor completion. No model calls, filesystem scanning,
## secret entry, automatic module installation or control dispatch.
import std/[strutils, terminal, os]
import ../utils/platform
import ../controls/declarations

const MaxCompletionCandidates* = 64

proc safeCandidate(value:string):bool =
  value.len in 1..512 and value.allCharsInSet({' '..'~'})

proc completeOperator*(items:openArray[ControlDescriptor],input:string):seq[string] =
  if input.len notin 1..512 or input[0]!='/' or not safeCandidate(input): return
  template offer(value:string) =
    block:
      let candidate=value
      if result.len<MaxCompletionCandidates and candidate.safeCandidate() and
          candidate notin result: result.add(candidate)
  for item in items:
    if not item.name.safeCandidate(): continue
    let command="/" & item.name
    if command.startsWith(input):
      offer(command & (if item.parameter.len>0 and not item.prompted: " " else: ""))
    elif input.startsWith(command & " ") and not item.prompted:
      let prefix=input[command.len+1..<input.len]
      for choice in item.choices:
        if choice.safeCandidate() and choice.startsWith(prefix):
          offer(command & " " & choice)

when NimAgentPlatformPosix:
  import std/linenoise
  # linenoise has a process-global callback; the foreground terminal owns it
  # for exactly one synchronous read. No agent or handler captured.
  var editorCatalog:seq[ControlDescriptor]
  var editorActive:bool

  proc completion(input:cstring, candidates:ptr Completions) {.cdecl.} =
    if input==nil or candidates==nil: return
    try:
      for value in completeOperator(editorCatalog,$input):
        addCompletion(candidates,value.cstring)
    except CatchableError: discard

proc supportsTuiCompletion*():bool =
  when NimAgentPlatformPosix:
    stdin.isatty() and stdout.isatty() and getEnv("TERM") notin ["","dumb"]
  else: false

proc readTuiLine*(prompt:string,items:seq[ControlDescriptor],line:var string):bool =
  ## Only for ordinary idle input. Secret/approval paths never use this editor.
  when NimAgentPlatformPosix:
    if not supportsTuiCompletion() or editorActive:
      raise newException(IOError,"Native terminal editor unavailable")
    editorActive=true
    editorCatalog=items
    setCompletionCallback(completion)
    setMultiLine(1)
    defer:
      setCompletionCallback(nil)
      setMultiLine(0)
      editorCatalog.setLen(0)
      editorActive=false
    let value=linenoise.readLine(prompt.cstring)
    if value==nil: return false
    defer: linenoise.free(value)
    line = $value
    # Deliberately do not add input to linenoise history.
    return true
  else:
    raise newException(IOError,"Native terminal editor unavailable")
