## nimagent - Basic Conversation Memory
## Sliding-window short-term history with tool-call orphan protection,
## separate Skills & RAG prompt injection, and JSON disk persistence.

import ../messages
import std/[strutils, json, os]

type
  MemoryHistory* = ref object
    systemPrompt*: string
    messages*: seq[Message]
    maxTokensOrMessages*: int

proc newMemoryHistory*(
  systemPrompt: string = "You are a helpful AI assistant.",
  maxMessages: int = 50
): MemoryHistory =
  MemoryHistory(
    systemPrompt: systemPrompt,
    messages: @[],
    maxTokensOrMessages: maxMessages
  )

proc addMessage*(mem: MemoryHistory, msg: Message) =
  ## Adds a message to history, enforces `maxTokensOrMessages` via sliding window,
  ## and ensures Assistant `toolCalls` and their `Role.Tool` responses stay paired.
  mem.messages.add(msg)

  while mem.messages.len > mem.maxTokensOrMessages:
    if mem.messages[0].role == Role.System and mem.messages.len > 1:
      let dropped = mem.messages[1]
      mem.messages.delete(1)
      if dropped.role == Role.Assistant and dropped.toolCalls.len > 0:
        while mem.messages.len > 1 and mem.messages[1].role == Role.Tool:
          mem.messages.delete(1)
    elif mem.messages.len > 0:
      let dropped = mem.messages[0]
      mem.messages.delete(0)
      if dropped.role == Role.Assistant and dropped.toolCalls.len > 0:
        while mem.messages.len > 0 and mem.messages[0].role == Role.Tool:
          mem.messages.delete(0)
    else:
      break

  # Safety sweep: remove any orphaned Role.Tool message lacking an Assistant parent
  var i = 0
  while i < mem.messages.len:
    if mem.messages[i].role == Role.Tool:
      var hasParent = false
      if i > 0:
        var j = i - 1
        while j >= 0 and mem.messages[j].role == Role.Tool:
          dec j
        if j >= 0 and mem.messages[j].role == Role.Assistant and mem.messages[j].toolCalls.len > 0:
          hasParent = true
      if not hasParent:
        mem.messages.delete(i)
        continue
    inc i

proc setSystemPrompt*(mem: MemoryHistory, prompt: string) =
  mem.systemPrompt = prompt

proc formatExtraSystemBlocks(ragContext: string, skillsContext: string): string =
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
  ## Builds the message sequence sent to the LLM.
  ## Avoids duplicate `Role.System` messages when history already starts with an explicit
  ## primary System message (while preserving `[SUMMARY]` messages produced by compaction).
  result = @[]
  let extraBlocks = formatExtraSystemBlocks(ragContext, skillsContext)

  let hasLeadingPrimarySystem =
    mem.messages.len > 0 and
    mem.messages[0].role == Role.System and
    not mem.messages[0].content.startsWith("[SUMMARY]")

  if hasLeadingPrimarySystem:
    var firstSys = mem.messages[0]
    if extraBlocks.len > 0:
      firstSys.content.add(extraBlocks)
    result.add(firstSys)
    if mem.messages.len > 1:
      result.add(mem.messages[1 .. ^1])
  else:
    var finalSysPrompt = mem.systemPrompt
    if extraBlocks.len > 0:
      finalSysPrompt.add(extraBlocks)
    if finalSysPrompt.len > 0:
      result.add(Message(role: Role.System, content: finalSysPrompt))
    result.add(mem.messages)

proc saveToDisk*(mem: MemoryHistory, filepath: string) =
  ## Persists conversation history to a JSON file.
  var jMessages = newJArray()
  for m in mem.messages:
    var jMsg = %*{
      "role": $m.role,
      "content": m.content,
      "toolCallId": m.toolCallId,
      "toolName": m.toolName
    }

    if m.images.len > 0:
      jMsg["images"] = %m.images

    var jTc = newJArray()
    for tc in m.toolCalls:
      jTc.add(%*{"id": tc.id, "name": tc.name, "arguments": tc.arguments})
    jMsg["toolCalls"] = jTc
    jMessages.add(jMsg)

  let data = %*{
    "systemPrompt": mem.systemPrompt,
    "maxTokensOrMessages": mem.maxTokensOrMessages,
    "messages": jMessages
  }
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  writeFile(filepath, data.pretty())

proc loadHistoryFromDisk*(filepath: string): MemoryHistory =
  ## Restores conversation history from a JSON file.
  if not fileExists(filepath):
    return newMemoryHistory()
  let data = parseFile(filepath)
  var mem = newMemoryHistory(
    data{"systemPrompt"}.getStr("You are a helpful AI assistant."),
    data{"maxTokensOrMessages"}.getInt(50)
  )
  if data.hasKey("messages") and data["messages"].kind == JArray:
    for jMsg in data["messages"]:
      let roleStr = jMsg{"role"}.getStr("User")
      let role = case roleStr
        of "System": Role.System
        of "User": Role.User
        of "Assistant": Role.Assistant
        of "Tool": Role.Tool
        else: Role.User
      var msg = Message(
        role: role,
        content: jMsg{"content"}.getStr(""),
        toolCallId: jMsg{"toolCallId"}.getStr(""),
        toolName: jMsg{"toolName"}.getStr("")
      )

      if jMsg.hasKey("images") and jMsg["images"].kind == JArray:
        for img in jMsg["images"]:
          msg.images.add(img.getStr())

      if jMsg.hasKey("toolCalls") and jMsg["toolCalls"].kind == JArray:
        for tc in jMsg["toolCalls"]:
          msg.toolCalls.add(ToolCall(
            id: tc{"id"}.getStr(""),
            name: tc{"name"}.getStr(""),
            arguments: tc{"arguments"}.getStr("")
          ))
      mem.messages.add(msg)
  return mem
