# nimagent

> **Language.** Where a French (`.fr.md`) and English guide pair exists under
> `docs/`, the French text is the reference if they diverge. English
> translations live at the primary `docs/*.md` paths linked below.

New consumers can use the [explicit construction guide](docs/getting_started.md#first-steps-with-explicit-construction) to choose an adapter or offline execution, attach typed controls and inspect the resulting agent.

A Nim agent framework and SDK for composing native-capable agents with typed
tools and inspectable results. Applications choose their own roles, workspace tools, corpus readers and interfaces.

**Licence.** Apache License 2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE).
Git history retains the interim private-source notice period as historical
record only; current tree terms are Apache-2.0.

Development package **0.4.0**, obtained from identified sources and installed
locally. Pin the **Reference commit** recorded for 0.4.0 in [CHANGELOG.md](CHANGELOG.md)
(`4088a2566703119edcef134e4a6d2a960e9427cd`). Repository access is required;
installation by name in the public Nimble index has not been established
(package metadata is prepared for a future **0.5.0** index entry; the gel lot
owns the version bump and any registry submit). No package-registry release is
published by this work.

Choose modules for your own executable. [Composition guide](docs/agent_composition.md)

## Install from sources

Verified: Linux x86_64, Nim **2.4.0**, Nimble **0.26.2**, GCC **13.3.0**.
Put that Nim toolchain on PATH; a system Nim 1.6 installation is insufficient.
The default package uses only Nim's standard library. HTTPS needs OpenSSL runtime
libraries and CA certificates, plus `-d:ssl` in your consumer build.

With Git read access already configured:

Set `SDK_REV` to the full 40-character reference commit for the version you
install. For **0.4.0**, that is the Reference commit in `CHANGELOG.md`
(`4088a2566703119edcef134e4a6d2a960e9427cd`). Do not treat a moving branch or a
package version as a source pin. In Bash, set `SDK_REV` to that SHA (for
example, run `read -r -p 'SDK commit SHA: ' SDK_REV` and paste it), then
validate the selection:

<!-- sdk-revision-select -->
```bash
: "${SDK_REV:?Set SDK_REV to the full 40-character commit SHA of the selected source}"
[[ "$SDK_REV" =~ ^[0-9a-f]{40}$ ]] || { printf '%s\n' 'SDK_REV must be a full lowercase commit SHA' >&2; exit 1; }
```

```bash
mkdir nimagent-evaluation
cd nimagent-evaluation
git clone --no-checkout https://github.com/ThomasValbret/NimAgentLibrary.git sdk-source
git -C sdk-source checkout --detach "$SDK_REV"
printf '%s\n' "$SDK_REV" > sdk-source/SOURCE_REVISION
SDK_SOURCE="$PWD/sdk-source"
NIMBLE_ROOT="$PWD/nimble-local"
(cd "$SDK_SOURCE" && nimble --nimbleDir:"$NIMBLE_ROOT" -y install)
```

An identified ZIP is also supported. See [Getting started](docs/getting_started.md#identified-zip-alternative)
for acquisition and the full first-project recipe. Never place a token in a URL
or source file. Use a fresh isolated Nimble directory for each development revision.

## Your first project

Outside `sdk-source`, create a directory with `first_agent.nimble`:

```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.4.0"
```

Save this complete program as `agent.nim`:

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
agent.provider.options.timeoutMs = 180_000 # Tested CPU cold start
let reply = agent.runSync("Use add to calculate 20 + 22. Call the tool, then give its actual result.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo "Tool result: ", message.content
```

Build from your consumer directory:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama
```

The selected profile includes Ollama and its shared OpenAI protocol code. It
excludes other adapters, RAG, skills, built-in tools, usage-cost export and demo
procedures. The historical unqualified build remains available for compatibility.
No checkout import, private helper or `--path:src` is needed.

## Run and inspect

`newAgent()` uses **Ollama / llama3.2**, at `OLLAMA_HOST` or
`http://localhost:11434`. No paid provider or hosted fallback is selected.
Install Ollama separately, run `ollama serve` in another terminal, then:

```bash
ollama pull llama3.2
./agent
```

Tested on local **Ollama 0.40.13 / llama3.2** (model digest in the delivery
report): actual tool invocation, result received by the model and final answer.
The first cold CPU response took over 60 seconds under the evaluator workload;
the example explicitly allows 180 seconds. The SDK default remains 60 seconds.
Model/protocol changes and process resume are also qualified; this is one real
provider, with cross-provider behavior additionally covered by fixtures.
`runSync` belongs at the top of scripts; inside an async application use
`await agent.runResult(...)`. A final `rsCompleted` does not certify that every
tool succeeded: inspect tool messages and `agent.toolActions(reply)` for completed,
denied or failed actions. Partial, blocked, suspended and failed runs stay distinct.

A genuinely asynchronous tool uses a business return type and explicit awaits:

```nim
llmTool("Adds asynchronously", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    return a + b
```

The annotation does not make a blocking system call nonblocking.

## Configure and switch

The effective model is inherited from the provider. Defaults are 10 steps per
run, 2,048 output tokens, 60 seconds per request, two retries (three for Ollama),
in-memory history and metadata-only console diagnostics. Session inference/POST
ceilings default to **0 = unlimited**; set them explicitly for a bounded session.
They count compaction and retries at their respective levels and survive a switch
or a durable-storage reopen. These are request ceilings, not dollar budgets.

The host can limit the compiled agent to arguments, an interactive terminal, an embedded controller, or a combination. It can expose a finite model menu while retaining its own connection, tool permissions and effect-approval callback. [Compiled control and migration](docs/compiled_control.md)

With the historical selection defaults, the CLI profile includes all six built-in adapters. `/model` displays the active
choice and compiled adapters; `/model ollama:llama3.2` changes the selection between
runs. Tagged model ids such as `/model qwen2.5-coder:3b` keep the active connection;
only built-in adapter prefixes select a provider. Use `quit(waitFor agent.runCliMain())`
in the process entry point to propagate all five run outcomes to exit codes. Provider/model locks are separate and default to false. Integrated terminal
confirmation requires the CLI profile; non-terminal input never approves a tool.

Continue with [Getting started](docs/getting_started.md), [tools](docs/tools.md),
[provider configuration](docs/provider_setup.md) and [selective builds](docs/compiled_agents.md).
Offline demos: `examples/example_mission_trace.nim`, `examples/example_provider_router.nim`.
`nimagent/optional_tools` stays frozen outside the façade (MCP client or external packages for new integrations).
[The CLI and real-model report](docs/qa/sdk_cli_real_delivery.md) records tests,
measurements, migrations and support limits. Compile-time platform status (lot L4):
the façade checks and a portable unit subset run on Windows x64 and macOS in CI
(`compile-platforms`); full POSIX suites (sudo, web transport, confinement, MCP
stdio, docworkers) remain Linux-qualified only. JS is still not a CI target;
Chronos remains excluded. Receipt: [platform_matrix.md](docs/qa/platform_matrix.md).
