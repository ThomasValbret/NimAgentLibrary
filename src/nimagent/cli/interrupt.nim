## Foreground terminal interrupt handler; classification is runtime metadata.
import ../utils/platform
import ../runtime/intent_priority
export intent_priority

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
