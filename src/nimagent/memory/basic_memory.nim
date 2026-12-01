## nimagent - Basic Conversation Memory (Compatible Facade over `Session`)
## =======================================================================
## `MemoryHistory` delegates all operations directly to `Session` (the single
## source of truth) without maintaining an independent message list.
## - `addMessage` appends to `mem.session`.
## - `messages` is a read-only projected view over `mem.session` honoring
##   `maxTokensOrMessages` and `Assistant(toolCalls) <-> Tool` pairing without
##   ever deleting underlying entries from `mem.session`.

import ../messages
import ./session
import ../storage/posix_perms
import std/[strutils, sets, json, os, options]

export session

type
  MemoryHistory* = ref object
    session*: Session
    maxTokensOrMessages*: int

proc newMemoryHistory*(
  systemPrompt: string = "You are a helpful AI assistant.",
  maxMessages: int = 50,
  backingSession: Session = nil
): MemoryHistory =
  let sess =
    if backingSession != nil: backingSession
    else: newSession(systemPrompt = systemPrompt)
  MemoryHistory(
    session: sess,
    maxTokensOrMessages: maxMessages
  )

proc systemPrompt*(mem: MemoryHistory): string =
  if mem == nil or mem.session == nil:
    return ""
  return mem.session.systemPrompt

proc `systemPrompt=`*(mem: MemoryHistory, prompt: string) =
  if mem != nil and mem.session != nil:
    mem.session.systemPrompt = prompt

proc setSystemPrompt*(mem: MemoryHistory, prompt: string) =
  if mem != nil and mem.session != nil:
    mem.session.systemPrompt = prompt

proc addMessage*(mem: MemoryHistory, msg: Message) =
  ## Delegates message recording directly to `mem.session` (non-destructive).
  if mem == nil:
    return
  if mem.session == nil:
    mem.session = newSession()
  discard mem.session.appendMessage(msg)

proc clearMessages*(mem: MemoryHistory) =
  ## Explicit migration helper to reset the underlying session entries.
  if mem != nil and mem.session != nil:
    mem.session.clearEntries()

proc replaceMessages*(mem: MemoryHistory, msgs: seq[Message]) =
  ## Explicit migration helper replacing direct `mem.messages = ...` writes.
  if mem == nil:
    return
  if mem.session == nil:
    mem.session = newSession()
  mem.session.clearEntries()
  for m in msgs:
    discard mem.session.appendMessage(m)

proc applyWindowPairing(raw: seq[Message], maxLimit: int): seq[Message] =
  result = raw
  if maxLimit > 0:
    while result.len > maxLimit:
      if result[0].role == Role.System and result.len > 1:
        let dropped = result[1]
        result.delete(1)
        if dropped.role == Role.Assistant and dropped.toolCalls.len > 0:
          while result.len > 1 and result[1].role == Role.Tool:
            result.delete(1)
      elif result.len > 0:
        let dropped = result[0]
        result.delete(0)
        if dropped.role == Role.Assistant and dropped.toolCalls.len > 0:
          while result.len > 0 and result[0].role == Role.Tool:
            result.delete(0)
      else:
        break

  # Orphan sweep: ensure every `Role.Tool` in the projected view has an `Assistant(toolCalls)` parent
  var i = 0
  while i < result.len:
    if result[i].role == Role.Tool:
      var hasParent = false
      if i > 0:
        var j = i - 1
        while j >= 0 and result[j].role == Role.Tool:
          dec j
        if j >= 0 and result[j].role == Role.Assistant and result[j].toolCalls.len > 0:
          hasParent = true
      if not hasParent:
        result.delete(i)
        continue
    inc i

proc messages*(mem: MemoryHistory): seq[Message] =
  ## Read-only facade view computed from `mem.session` (never mutates or truncates `mem.session.entries`).
  if mem == nil or mem.session == nil:
    return @[]

  var candidate: seq[Message] = @[]
  let latestSum = mem.session.latestSummary()
  let covered = mem.session.coveredMessageIdSet()

  if latestSum.isSome:
    candidate.add(Message(role: Role.System, content: "[SUMMARY] " & latestSum.get().content))

  for entry in mem.session.entries:
    if entry.messageId in covered:
      continue
    candidate.add(entry.projectedMessage())

  return applyWindowPairing(candidate, mem.maxTokensOrMessages)

proc formatExtraSystemBlocks*(ragContext: string, skillsContext: string): string =
  result = ""
  if skillsContext.strip() != "":
    result.add("\n\n" & skillsContext.strip())
  if ragContext.strip() != "":
    result.add("\n\n--- CONTEXT INFORMATION (RAG) ---\n")
    result.add(ragContext.strip())
    result.add("\n----------------------------------------\n")
    result.add("Use this information when relevant to answer the user's request.")

proc buildContext*(
  mem: MemoryHistory,
  ragContext: string = "",
  skillsContext: string = ""
): seq[Message] =
  ## Compatible context projection over `mem.messages` (used by standalone `MemoryHistory` callers).
  result = @[]
  let extraBlocks = formatExtraSystemBlocks(ragContext, skillsContext)
  let viewMsgs = mem.messages

  let hasLeadingPrimarySystem =
    viewMsgs.len > 0 and
    viewMsgs[0].role == Role.System and
    not viewMsgs[0].content.startsWith("[SUMMARY]")

  if hasLeadingPrimarySystem:
    var firstSys = viewMsgs[0]
    if extraBlocks.len > 0:
      firstSys.content.add(extraBlocks)
    result.add(firstSys)
    if viewMsgs.len > 1:
      result.add(viewMsgs[1 .. ^1])
  else:
    var finalSysPrompt = mem.systemPrompt
    if mem != nil and mem.session != nil:
      let wmBlock = formatWorkingMemoryBlock(mem.session.workingMemory)
      if wmBlock.len > 0:
        finalSysPrompt.add("\n\n" & wmBlock)
    if extraBlocks.len > 0:
      finalSysPrompt.add(extraBlocks)
    if finalSysPrompt.len > 0:
      result.add(Message(role: Role.System, content: finalSysPrompt))
    result.add(viewMsgs)

proc saveToDisk*(mem: MemoryHistory, filepath: string) =
  ## Exports the session ID, system prompt, window size, projected messages and summaries.
  ## Recover working facts, artifacts and budget records from durable session storage.
  if mem == nil or mem.session == nil:
    return

  var jMessages = newJArray()
  for entry in mem.session.entries:
    jMessages.add(messageToJson(entry.projectedMessage()))

  var jSummaries = newJArray()
  for s in mem.session.summaries:
    jSummaries.add(%*{
      "summaryId": s.summaryId,
      "version": s.version,
      "content": s.content,
      "coveredMessageIds": s.coveredMessageIds,
      "coveredTurnIds": s.coveredTurnIds,
      "createdAtMs": s.createdAtMs
    })

  let data = %*{
    "sessionId": mem.session.sessionId,
    "systemPrompt": mem.session.systemPrompt,
    "maxTokensOrMessages": mem.maxTokensOrMessages,
    "messages": jMessages,
    "summaries": jSummaries
  }
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDurableDir(parent)
  writeDurableFile(filepath, data.pretty(), sspNone)

proc loadHistoryFromDisk*(filepath: string): MemoryHistory =
  ## Builds a fresh history from the conversation export. An absent file gives an empty history.
  if not fileExists(filepath):
    return newMemoryHistory()
  let data = parseFile(filepath)
  let sess = newSession(
    systemPrompt = data{"systemPrompt"}.getStr("You are a helpful AI assistant."),
    sessionId = data{"sessionId"}.getStr("")
  )
  if data.hasKey("messages") and data["messages"].kind == JArray:
    for jMsg in data["messages"]:
      discard sess.appendMessage(messageFromJson(jMsg))

  if data.hasKey("summaries") and data["summaries"].kind == JArray:
    for jSum in data["summaries"]:
      var covM: seq[string] = @[]
      if jSum.hasKey("coveredMessageIds") and jSum["coveredMessageIds"].kind == JArray:
        for x in jSum["coveredMessageIds"]: covM.add(x.getStr())
      var covT: seq[int] = @[]
      if jSum.hasKey("coveredTurnIds") and jSum["coveredTurnIds"].kind == JArray:
        for x in jSum["coveredTurnIds"]: covT.add(x.getInt())
      discard sess.recordSummary(jSum{"content"}.getStr(""), covM, covT)

  return newMemoryHistory(
    systemPrompt = sess.systemPrompt,
    maxMessages = data{"maxTokensOrMessages"}.getInt(50),
    backingSession = sess
  )
