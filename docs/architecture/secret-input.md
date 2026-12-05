# Dedicated local secret input

The optional `nimagent/secrets/enrollment` module declares `/secret NAME`
with host-approved names. Assemble it explicitly in the existing ControlPolicy.
The standard CLI/TUI does not install it. Ordinary invocation and process
arguments cannot call the enrollment sink. The neutral control descriptor marks
secure input separately; remote and generic dispatchers must not implement it as
ordinary text.

```nim
import std/options
import nimagent
import nimagent/secrets/enrollment
import nimagent/cli/tui

let module = secretModule(@["API_KEY"], proc(a: Agent, name, value: string): bool =
  # Trusted host-only enrollment into an application credential store.
  # Do not log, return, or insert the value into the model context.
  false # replace with the application's actual store callback
)
let agent = newAgent(offline = true, config = AgentConfig(control: some(
  ControlPolicy(modes: {cmInteractive}, modules: @[module]))))
waitFor agent.runTui()
```

Type only the name in the ordinary command, then wait for the dedicated hidden
prompt. Never paste the value into the command line. The foreground reader
switches to no-echo mode before announcing the prompt, consumes bounded input,
restores flags and flushes pending input before returning. Enter submits;
Escape/Ctrl-C cancels. No character/length indicator, history, model call,
ordinary dispatch, journal, or secret in a result. Terminal restoration failure
closes the interface instead of resuming ordinary input. Local terminal ownership
is required; the SDK does not defend against competing readers in hostile native
host code or forced process termination. The enrollment sink is trusted and owns
storage; encryption and direct provider integration remain separate. Existing
sudo path is unchanged. The native Win32 path needs a real console qualification.
