## Pure intent classification, independent of all operator interfaces.
import std/strutils

type
  IntentPriority* = enum
    ipConversation ## Default chat / low urgency
    ipResearch
    ipPlanning
    ipDocs
    ipWriting
    ipCode
    ipDebug ## Highest local interrupt sensitivity among text intents
    ipMemory ## Explicit memory write/forget

proc classifyIntentPriority*(prompt: string): IntentPriority =
  ## Deterministic keyword priority. Memory beats debug/code; debug beats code.
  let lower = prompt.toLowerAscii()
  let memory = lower.contains("rappelle-toi") or lower.contains("souviens-toi") or
    lower.contains("mémorise") or lower.contains("oublie que") or
    lower.contains("garde en mémoire")
  if memory: return ipMemory
  let debug = lower.contains("corrige") or lower.contains("bug") or lower.contains("erreur")
  let code = lower.contains("code") or lower.contains("implémente") or lower.contains("patch")
  let readOnly = lower.contains("sans modifier") or lower.contains("ne modifie pas")
  if debug and not readOnly: return ipDebug
  if code and not readOnly: return ipCode
  if lower.contains("écris") or lower.contains("rédige") or lower.contains("reformule"):
    return ipWriting
  if lower.contains("résume") or lower.contains("document") or lower.contains("explique") or
      readOnly:
    return ipDocs
  if lower.contains("planning") or lower.contains("organise"): return ipPlanning
  if lower.contains("recherche") or lower.contains("cherche sur"): return ipResearch
  ipConversation

proc intentInterruptsEagerly*(priority: IntentPriority): bool =
  ## Debug/code/memory intents prefer cooperative interrupt polling.
  priority in {ipDebug, ipCode, ipMemory}

