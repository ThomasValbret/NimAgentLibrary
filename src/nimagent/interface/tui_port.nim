## Optional local terminal I/O. Only a declared tui() supplies the command loop.
import ../utils/async_compat

type
  TerminalLine* = tuple[ok: bool, value: string]
  Completion* = proc(prefix: string): seq[string] {.closure.}
  TuiPort* = ref object
    write*: proc(text: string) {.closure.}
    clear*: proc() {.closure.}
    read*: proc(prompt: string, complete: Completion): Future[TerminalLine] {.closure.}
    ask*: proc(prompt: string, secret: bool, value: var string): bool {.closure.}
    poll*: proc(): string {.closure.}
