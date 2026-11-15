## nimagent - Core Message Types
## Unified message system for the entire framework.
## Single source of truth for Role, TokenUsage, ToolCall, Message, and message helpers.

import std/[os, strutils, base64]

type
  Role* {.pure.} = enum
    System, User, Assistant, Tool

  TokenUsage* = object
    promptTokens*: int
    completionTokens*: int
    totalTokens*: int
    cacheTokens*: int      ## Cached / discounted input tokens when the provider reports them
    reasoningTokens*: int  ## Reasoning tokens when the provider reports them
    isReported*: bool      ## True when a provider/adapter supplied usage (including explicit zeros)

  ToolCall* = object
    id*: string
    name*: string
    arguments*: string  ## JSON string

  Message* = object
    role*: Role
    content*: string
    images*: seq[string]       ## Base64 data URIs or URLs for Vision
    toolCallId*: string        ## Links a Role.Tool result back to ToolCall.id
    toolName*: string          ## Name of the executed tool (used by Gemini functionResponse)
    toolCalls*: seq[ToolCall]  ## Populated when Role.Assistant requests tool calls
    usage*: TokenUsage         ## Token usage reported by the provider for this turn
    finishReason*: string      ## Provider completion stop reason (e.g. "stop", "tool_calls", "length")

proc `+`*(a, b: TokenUsage): TokenUsage =
  TokenUsage(
    promptTokens: a.promptTokens + b.promptTokens,
    completionTokens: a.completionTokens + b.completionTokens,
    totalTokens: a.totalTokens + b.totalTokens,
    cacheTokens: a.cacheTokens + b.cacheTokens,
    reasoningTokens: a.reasoningTokens + b.reasoningTokens,
    isReported: a.isReported or b.isReported
  )

proc `+=`*(a: var TokenUsage, b: TokenUsage) =
  a = a + b

# ── Ergonomic Message Constructors ──

proc systemMsg*(content: string): Message =
  Message(role: Role.System, content: content)

proc userMsg*(content: string, images: seq[string] = @[]): Message =
  Message(role: Role.User, content: content, images: images)

proc assistantMsg*(content: string, toolCalls: seq[ToolCall] = @[],
                   usage: TokenUsage = TokenUsage()): Message =
  Message(role: Role.Assistant, content: content, toolCalls: toolCalls, usage: usage)

proc toolMsg*(content: string, toolCallId: string, toolName: string = ""): Message =
  Message(role: Role.Tool, content: content, toolCallId: toolCallId, toolName: toolName)

# ── Multimodal Vision Helper ──

proc encodeImageFile*(filepath: string): string =
  ## Reads an image file from disk and returns a data URI (e.g. "data:image/png;base64,...").
  if not fileExists(filepath):
    raise newException(IOError, "Image file does not exist: " & filepath)
  let ext = splitFile(filepath).ext.toLowerAscii()
  let mime = case ext
    of ".png": "image/png"
    of ".gif": "image/gif"
    of ".webp": "image/webp"
    else: "image/jpeg"
  let raw = readFile(filepath)
  return "data:" & mime & ";base64," & base64.encode(raw)
