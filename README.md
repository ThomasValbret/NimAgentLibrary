<div align="center">

<img src="docs/assets/nimagent-mascot.webp" width="160" alt="NimAgent mascot" />

# NimAgent

**A native Nim SDK for composing agents with tools, explicit authority, durable state and inspectable outcomes.**

[![CI](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml)
[![Release](https://img.shields.io/badge/release-0.5.1-7857c5)](https://github.com/ThomasValbret/NimAgentLibrary/tree/v0.5.1)
[![Nim](https://img.shields.io/badge/Nim-2.4%2B-ffca28?logo=nim&logoColor=black)](https://nim-lang.org/)
[![License](https://img.shields.io/badge/license-Apache--2.0-263238)](LICENSE)

[SDK manual](docs/guides/sdk.md) · [Manuel en français](docs/guides/sdk.fr.md) · [Quickstart](#quickstart) · [Guides](docs/README.md) · [API map](docs/reference/api.md) · [Contracts](docs/contracts/README.md) · [Français](docs/README.fr.md)

</div>

Build an agent in Nim, add tools as ordinary procedures and inspect each run. The same runtime supports chat, project search, Git edits, memory and durable execution. Your application chooses the model and grants access.

**Release vs development:** the tagged release is **0.5.1** ([immutable reference](https://github.com/ThomasValbret/NimAgentLibrary/commit/6d840e9838d1bd319f025e2a3ec00f06f9390648)). This README and the linked documentation describe the development tree after that tag. Newer capabilities, particularly native Linux/Windows confinement and Windows candidate recovery, require the corresponding development revision; they are not retroactively included in the tag. See [changelog](CHANGELOG.md) and [capabilities](docs/sdk_capabilities.md). No public Nimble-index availability is assumed.

## Construct an agent (development SDK)

### Compose capabilities in one import

The library provides reusable modules. Complete applications live under [examples/agents](examples/agents/). The terminal is optional. Compile this example with `-d:withCli` and use `/menu` to adjust the running agent between requests.

```nim
import nimagent

let agent = newAgent(model = ollama(), modules = [
  memory(), lifecycle(), planning(), tui(), cli()
])
quit(agent.start())
```

Run `./agent --settings` to inspect it without sending a prompt. Use `/menu` → **Fournisseur et modèle** between turns, or start a CLI request with `--provider=ollama --model=llama3.2 --prompt="Hello"`. Local choices use installed adapters or the host’s named list, subject to locks. Omit `cli()` for an interactive-only program, or omit both adapters and use `runSync` in your application. This overload requires an explicit model, named providers or offline mode. It starts with no automatic project grants. [Manuel du terminal et des réglages](docs/guides/composition.fr.md) · [Interface contract](docs/guides/tui.md).

### Control or observe an agent over HTTP or TCP

Add `import nimagent/remote` and choose `httpControl()` or `socketControl()`, `httpTelemetry()` or `socketTelemetry()`, or one of each. Call `agent.serveRemote()` to start the declared connections. Only `grant = interactiveGrant()` or an equivalent explicit grant enables conversation. Telemetry alone exposes a read-only journal projection.

From this checkout, `nimble agent examples/remote/workshop.nim` builds the [sample agent](examples/remote/workshop.nim) and its standalone fleet console. Use `--agent-only` for the agent alone or `--separate` for independent consoles. Raw `nim c` builds only the requested target. The operator’s browser stays on loopback. Off-host channels require pinned authenticated encryption in both directions.

The fleet opens one tab per agent. Run and calibration use the full width when telemetry is absent. `interactiveGrant(calibration = true)` enables consecutive test turns on that agent. Use `recording()` for optional trace levels and `remoteFolders(...)` from `nimagent/remote/locations` to offer named workspace, diagnostic and backup folders.

By default the agent opens connections to the control console and telemetry collector independently. Give each route a separate token. `--direction=controller` keeps the controller-initiated layout of earlier builds. `--setup` offers terminal connection settings.

Add `fullConsole()` to the agent’s modules alongside control to build all inference adapters in the companion, or use `fullConsole({cpOpenAI, cpOllama})` for a subset. Inference starts on the agent. To let the operator [switch between agent and console](docs/guides/remote.fr.md#changer-de-fournisseur-entre-deux-tours), import `nimagent/remote/relay` and use `fullConsole(inference = consoleInference())`. In Run or Tests, choose **Agent** or **Console**, a provider and a model. The same session continues after validation. For a fixed relay model use `relayModel(...)`.

**Add a provider, model and named key while running.** With a [relay-enabled fleet](examples/remote/fleet-relay.json), open **Fiche → Relais d’inférence → + Ajouter un profil**. Choose a compiled provider and an approved destination. Saving the profile makes no model call. Select it separately in **Run** or **Tests**. Profiles added this way last until the console exits unless its private vault is configured. [Profile and key storage](docs/guides/remote.fr.md#ajouter-un-profil-en-direct).

**Run a graphical agent directly.** Add `gui()` from `import "nimagent/interface/gui"`. The executable opens its own GTK 3 or Win32 window with a built-in terminal, context breakdown, traces, provider settings and local usage estimates. Try `nim c -r --path:src -d:nimagentProfile=offline -d:withSkills examples/agents/window.nim`. See the [local window manual](docs/guides/gui.fr.md).

**Choose your own tabs and widgets.** Use `gui(theme = dune, tabs = [conversation(), context(), traces()])` or give the same list to `tui`. Add a custom tab with a meter, live values and buttons bound to your agent’s controls. The [offline example](examples/agents/panels.nim) opens in a window or accepts `--tui`. [Guide in English](docs/guides/panels.md) · [Guide en français](docs/guides/panels.fr.md)

**Try [Expedition](examples/agents/expedition.nim) for long assignments.** Start in a local window or use `--tui`. Choose Dune, Indigo or Papier and try [`/palette`](docs/guides/tui.md#keyboard-navigation-and-appearance) to find a setting. Plan work, inspect code and documents, delegate reviews and grant edits file by file. [Illustrated guide](docs/guides/expedition.md) · [Guide illustré en français](docs/guides/expedition.fr.md)

**Open a desktop window on Linux or Windows.** The [NimAgent Desktop package](packages/desktop/README.md) runs the fleet bridge in the same process as its native window. Choose a trusted fleet file, enter missing channel tokens in masked dialogs and select an agent. The application uses WebKitGTK or WebView2 and embeds the UI assets. Use `nimble agent examples/remote/workshop.nim --desktop` for a companion matching the example’s services. The standalone Nimble package includes all seven relay adapters. Inference still requires a relay configuration and explicit activation.

**Operate the fleet from a terminal.** Run `./build/workshop.console --tui examples/remote/fleet.json` or attach to the running Web console with `./build/workshop.console --tui http://127.0.0.1:PORT`. Enter the console token at the hidden prompt. Use **+** to manage profiles, **I** to select inference and **P** to save or restore terminal defaults. The desktop, Web and terminal interfaces keep [separate preferences per agent](docs/guides/remote.fr.md#sauvegarder-les-réglages-de-chaque-interface). Pass `--gui-only` to `nimble agent` to omit the remote terminal.

[Guide de la flotte et de la télémétrie](docs/guides/remote.fr.md) · [Fleet file](examples/remote/fleet.json) · [Wire contract](docs/architecture/remote-composition.md)

### First run without a model

Use the development checkout containing this example, Nim 2.4+ and a C compiler. Run `nim c -r --path:src -d:nimagentProfile=offline examples/start/first_run.nim` from the repository root. The program prints `Hello` without a server or API key.

<!-- sdk-start-first_run -->
```nim
## Compile and run without a model, API key or network request.
import nimagent
import nimagent/testing

let model = newScriptedProvider([assistantMsg("Hello")])
let agent = newAgent(model, tools = [])
let reply = agent.runSync("Say hello.")
doAssert reply.status == rsCompleted
doAssert reply.text == "Hello" and model.calls == 1
echo reply.text
```

| What you want to do | Use | Example |
|---|---|---|
| Talk to a local model | `newAgent(provider, tools = [])` | [Ollama chat](examples/example_basic_chat.nim) |
| Verify a tool without a model | `dispatchToolCall` and the action receipt | [Calculate 42](examples/start/first_tool.nim) |
| Choose controls and project access | `applicationConfig` with `projectSearchModule` or `projectEditModule` | [Project review](examples/harnesses/code_review.nim) |
| Set permissions, storage and hooks explicitly | `buildAgent` with `AgentOptions` | [Verify the tool result sent back to the provider](examples/start/checked_tool.nim) |

With `newAgent`, an explicit list replaces automatic workspace tools. Modules can add tools later. Check `RunResult.status`, structured output acceptance and tool receipts separately. The [manual](docs/guides/sdk.md) covers defaults, migration and the differences between simulated and live calls. [Manuel en français](docs/guides/sdk.fr.md) · [All constructor parameters](docs/guides/agent_construction.md).

Existing calls to `buildConfig`, `defaultConfig`, `workspaceModule` and `workModule` remain supported. The [API map](docs/reference/api.md) lists the corresponding descriptive names. The release quickstart below targets `v0.5.1`.

## Testing post-release operator modules

The current development tree contains optional TUI, scoped secrets, web
research, independent trace/control and loopback browser modules not in
the v0.5.1 tag. For the first interactive acceptance pass, follow
[the integration test guide](docs/qa/operator_integration_pass1.md), using
the exact development revision under test. The synthetic exerciser needs
no model credentials. This does not change the release quickstart below.

## Quickstart

Requires Nim 2.4.0 or newer (CI pins 2.4.0), Nimble, a C compiler and Git. For the local chat example, start [Ollama](https://ollama.com/) and install a model.

```bash
git clone https://github.com/ThomasValbret/NimAgentLibrary.git
cd NimAgentLibrary
git checkout v0.5.1
nimble -y install
ollama pull llama3.2
```

In a separate project, save as `agent.nim`:

```nim
import nimagent

let agent = newAgent(newOllamaProvider(model = "llama3.2"))
let reply = agent.runSync("Explain this idea in simple terms.")
case reply.status
of rsCompleted: echo reply.text
else: quit($reply.status & ": " & reply.code, QuitFailure)
```

```bash
nim c -r agent.nim
```

For hosted HTTPS providers, choose an explicit adapter and model and compile with `-d:ssl`. Credentials are supplied by the host; the SDK does not switch to a paid provider automatically. [Provider setup](docs/provider_setup.md).

<details>
<summary>Reproducible installation and checked first tool (recommended for development)</summary>

Set the source revision to the immutable release commit (or an explicitly selected development commit).

```bash
export SDK_REV=6d840e9838d1bd319f025e2a3ec00f06f9390648
```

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
mkdir first-agent
cd first-agent
```

Save as `first_agent.nimble`:

```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.5.1"
```

Save as `agent.nim`:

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

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama
./agent
```

The checked example expects tool output 42. A final response does not itself prove tool success. Inspect typed statuses and the action receipts. See [getting started](docs/getting_started.md) for the ZIP route and [real-model evidence](docs/qa/sdk_cli_real_delivery.md).

</details>

## Three ways to start

| Build | Start here |
|---|---|
| A chat assistant or typed tool | [Quickstart](docs/guides/quickstart.md) · [Tools](docs/tools.md) |
| A coding or document agent | [Recipes](docs/recipes/README.md) · [Workspace and confinement](docs/guides/workspace.md) |
| A durable autonomous application | [Execution and recovery](docs/guides/execution.md) · [Contracts](docs/contracts/README.md) |

## What the SDK provides

| Area | Primitives |
|---|---|
| Agent runtime | Generic constructors, typed run outcomes, provider adapters, ReAct, procedures and goals |
| Tools and authority | JSON Schema, permissions, confirmation, host callbacks and action receipts |
| Context and memory | Context budgets and manifests, discovery, hybrid retrieval, scoped editable memory and documentary evidence |
| Automation | Durable sessions, checkpoints, schedules, bounded delegation, MCP and document workers |
| Controlled work | Revision-checked edits, exact-tree verification, candidate publication; optional Linux and Windows confinement on development main |
| Inspection | Journals, artifacts, tracing and provider usage; independent effect verification when supplied by the host |

**A final response is not evidence that an effect succeeded.** Tool permissions are not OS isolation. A green CI is not a universal sandbox certification. Read [Security](SECURITY.md), [platform support](docs/reference/platforms.md) and [qualification](docs/qa/README.md) before deploying untrusted workloads.

<img src="https://raw.githubusercontent.com/ThomasValbret/ThomasValbret/4230ac3aebfb220a2c186a7b709fa870a9024b19/nimagent.webp" width="100%" alt="Mechanical raven choosing a tool">

## Documentation

- [Documentation home](docs/README.md) and [French home](docs/README.fr.md)
- [Guides](docs/guides/README.md) · [Recipes](docs/recipes/README.md) · [API map](docs/reference/api.md) · [Architecture](docs/architecture/README.md)
- [Contracts](docs/contracts/README.md) · [Operations](docs/DEVOPS.md) · [Qualification](docs/qa/README.md)
- [Module inventory](docs/reference/module-index.md) · [Historical archive](docs/archive/README.md) · [Wiki source](docs/wiki/Home.md)

[Contributing](CONTRIBUTING.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [NOTICE](NOTICE).
