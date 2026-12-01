## POSIX foreground terminal. Only the async-signal-safe flag is set in SIGINT.
## Intent priority (heritage `intent_priority`) ranks operator urgency for
## interruptible sessions — pure text heuristics, no model calls.
import std/strutils
import ../utils/platform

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

when NimAgentPlatformPosix:
  {.emit: """
#include <signal.h>
#include <string.h>
static volatile sig_atomic_t nimagent_stop;
static struct sigaction nimagent_previous;
static int nimagent_listening;
static void nimagent_terminal_interrupt(int sig) { nimagent_stop = 1; }
static int nimagent_begin_interrupt(void) {
  struct sigaction sa;
  if (nimagent_listening) return 0;
  memset(&sa, 0, sizeof(sa));
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESTART;
  sa.sa_handler = nimagent_terminal_interrupt;
  nimagent_stop = 0;
  if (sigaction(SIGINT, &sa, &nimagent_previous) < 0) return 0;
  nimagent_listening = 1;
  return 1;
}
static void nimagent_end_interrupt(void) {
  sigaction(SIGINT, &nimagent_previous, NULL);
  nimagent_listening = 0;
}
static int nimagent_interrupted(void) { return nimagent_stop != 0; }
""".}
  proc startHandler(): cint {.importc: "nimagent_begin_interrupt", nodecl.}
  proc restoreHandler() {.importc: "nimagent_end_interrupt", nodecl.}
  proc flag(): cint {.importc: "nimagent_interrupted", nodecl.}
  proc beginInterrupt*(): bool = startHandler() != 0
  proc endInterrupt*() = restoreHandler()
  proc interrupted*(): bool = flag() != 0
else:
  proc beginInterrupt*(): bool = false
  proc endInterrupt*() = discard
  proc interrupted*(): bool = false
