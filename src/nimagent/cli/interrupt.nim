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
elif NimAgentPlatformWindows:
  {.emit:"""
  #include <windows.h>
  static volatile LONG na_console_stop,na_console_listening;
  static BOOL WINAPI na_console_interrupt(DWORD event) {
    if (event!=CTRL_C_EVENT && event!=CTRL_BREAK_EVENT) return FALSE;
    InterlockedExchange(&na_console_stop,1);
    return TRUE;
  }
  static int na_console_begin_interrupt(void) {
    if (InterlockedCompareExchange(&na_console_listening,1,0)!=0) return 0;
    InterlockedExchange(&na_console_stop,0);
    if (!SetConsoleCtrlHandler(na_console_interrupt,TRUE)) {
      InterlockedExchange(&na_console_listening,0);
      return 0;
    }
    return 1;
  }
  static void na_console_end_interrupt(void) {
    if (SetConsoleCtrlHandler(na_console_interrupt,FALSE))
      InterlockedExchange(&na_console_listening,0);
  }
  static int na_console_interrupted(void) {
    return InterlockedCompareExchange(&na_console_stop,0,0)!=0;
  }
  """.}
  proc startHandler():cint {.importc:"na_console_begin_interrupt",nodecl.}
  proc restoreHandler() {.importc:"na_console_end_interrupt",nodecl.}
  proc flag():cint {.importc:"na_console_interrupted",nodecl.}
  proc beginInterrupt*():bool = startHandler()!=0
  proc endInterrupt*() = restoreHandler()
  proc interrupted*():bool = flag()!=0
else:
  proc beginInterrupt*(): bool = false
  proc endInterrupt*() = discard
  proc interrupted*(): bool = false
