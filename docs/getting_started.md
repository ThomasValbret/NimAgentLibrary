# Extended installation and consumer recipes

> Current documentation begins at [Quickstart](guides/quickstart.md) and [Documentation home](README.md). This extended guide retains executable installation/consumer blocks used by CI. The tagged release is 0.5.1; post-tag main features require a development commit. Historical pilot measurements and fixtures below apply to their stated revisions. See [platforms](reference/platforms.md).

## Open your agent directly in a terminal

Save your program as `agent.nim`. With the SDK installed and an Ollama server
running a tool-capable model, this is a complete interactive entry point.

```nim
import nimagent
import nimagent/cli/interactive

let agent = newAgent(newOllamaProvider(model = "qwen3:8b"),
  config = buildConfig(interactive = true))
waitFor agent.runInteractive()
```

```sh
nim c agent.nim
./agent
```

Type a request at the prompt. By default a ReAct agent streams its response,
dispatches its tools and accepts Ctrl-C during a run. The next prompt uses the
same session. `runAuto(prompt, onChunk)` selects this policy for an SDK caller.
The standard HTTP backend also interrupts an SSE request waiting for headers or
the next chunk. A custom provider controls when it yields or checks cancellation.

Inside the terminal, `/help` lists the available controls. `/goal TEXT` creates an
objective, `/goal` lists objectives and `/goal advance ID` advances one. `/plan`
switches subsequent requests to plan-and-execute. `/auto` restores streamed
ReAct. The simple interactive entry point permits execution-mode changes,
not arbitrary model, provider or security changes. An explicit `ControlPolicy`
selects the channels, features, goals and commands that an operator can use.

Modules can install their tools and operator controls together. For example, a durable
host can reuse this configuration for every agent instance it builds.

```nim
import std/options
import nimagent
import nimagent/controls/[declarations, session_controls]
import nimagent/context/practices
import nimagent/skills/skill_manager

var config = defaultConfig()
config.control = some(ControlPolicy(modes: operatorChannels, modules: @[
  sessionModule(durable = true),
  practiceModule(PracticePolicy(catalog: @[
    Practice(skill: Skill(name: "review", content: "Check the evidence."), keywords: @["review"])]))
]))
```

With `runCliMain`, this exposes `/skill` in the terminal and `--skill` in the
argument CLI. `runInteractive` opens the same terminal without parsing process
arguments. Each module can restrict its channels. Help reads the declarations
without opening storage. A fresh instance binds the handlers on each session load.
Place a practice that guards a tool after the module that installs that tool.

For a new module parameter, declare its type, default and channels once. For
example, a module can define `depth` as follows.

```nim
let depth = hostSetting[int]("depth", "Maximum traversal depth", 3,
  readModes = operatorChannels, writeModes = operatorChannels,
  accepts = proc(n: int): bool = n in 1..8, startupSetting = true)
```

The module returns `depth.declarations()` in its `ModuleInstance.commands` and
uses `depth.value(agent)` when traversing. The same validator serves `/depth 4`
and `--depth=4 "inspect this project"`. Both interfaces also expose
`show-depth`. The default is local to the agent. Set `persistent = true` to keep
the value in its session.

| Module selected by the host | Command inside the terminal |
| --- | --- |
| `searchModule(policy, root, searchShortcuts = true)` (the agent gets `grep` and `find` with either setting) | `/grep needle [0-9]+` searches authorized UTF-8 lines. `/find src/*.nim` matches relative paths. Both return coverage. The agent can use the same tools. |
| `gitModule(root, policy)` | `/git` lists the enabled operations. `/git status` reports the HEAD and index needed by mutating commands. |
| `shellModule(root, policy)` with an authorization callback and script mode | `/shell COMMAND` displays stdout and stderr as the native process writes them. Timeout and the shared output limit apply during execution. The receipt retains the channels and final status. |
| `context/practices`: attach a host catalogue; add its controls if desired | `/practices` explains which rules apply. A practice can match a task keyword or require its complete current text before a particular tool. |
| File-backed project sessions, `gitControls(..., sessionForks=true)`, durable interactive host with `allowResumeInTerminal=true` | `/git fork {"session":"experiment","branch":"trial","turn":2}` forks at a completed turn on an existing authorized Git branch. After switching to that branch, `/resume experiment` opens the child from the prompt. |

The session module supplies `/ask QUESTION` for one Direct turn, `/compact` to
request compaction and `/actions` to list recent tool calls. `/expand ACTION_ID`
shows bounded recorded arguments and the projected result. `/verbose` shows
inference events, reported token counts and live shell output. `/verbose off`
restores the folded display. `/effort` lists options for the current provider
adapter. For example, `--effort=low --ask="What changed?"` applies the same
setting and handler as their slash commands. The server determines model support.
A durable host exposes `/save` to bookmark the current session, and `/load ID`
when terminal session switching is enabled.

On a POSIX terminal, complete lines typed during a run join a 16-message FIFO.
Each starts a fresh user turn after completion or interruption. `/queue` reports
the pending count. During approval, the confirmation prompt owns input. Other
operator commands are taken at the idle prompt. Queued messages stay in this
terminal process.

With an extensible workspace, `/add-dir PATH` grants an eligible directory for
the current session. Subsequent `grep` and `find` calls automatically search the
initial workspace and added directories recursively, including through the optional
`/grep` and `/find` shortcuts. Overlapping roots yield each file once. An explicit
`root` restricts a tool call to one directory. Coverage and resource limits apply
across the whole search.
When the host enables `allowProcessAccess`, `/sandbox off` extends those tools
up to the process root for the configured operations. `/sandbox on` removes
that grant. More specific grants, host path filters, private state and OS
permissions still apply. The shell uses its own execution policy. For tools
registered in the agent, `/security always` changes their level in one policy
check. `/security TOOL LEVEL` changes one tool.

A fork records its parent, turn, full Git ref and commit. It carries the user
requests and final assistant replies through that turn, plus the current budget
ledger. Each session then charges its own future calls. Tool receipts and
artifacts belong to the original session. The child acquires its own grants and
context when opened. Use a host-level shared budget for a cap across branches.
A switchable host builds independent module state each time it opens a session.

Use `/security workShell secSudo` for a confirmed shell command that additionally
requires system authentication. `/security workShell secStandard` changes the
level back. On Linux the foreground user authenticates with the system sudo
policy for the fixed command `/usr/bin/true`. Configure that policy to require
a password. Cached tickets are ignored and passwordless rules are refused.
The actual workspace command runs as the original user. The SDK sees an
authentication outcome; password input goes directly to sudo on the terminal.

Skill files enter a prompt through a matching practice or through a named
selection with `exposeSkills` from `nimagent/context/presentation`. Hosts that
used automatic loading of `./skills` can explicitly load a catalogue and select
the names they want. The [terminal consumer](../tests/consumers/interactive/agent.nim)
composes a complete session with search, Git, shell, practices and goals.

## First steps with explicit construction

Build three small native programs from an installed copy of NimAgent. Use the checkout or extracted source archive containing this guide. You need Linux x86-64, Bash, Nim 2.4.0 with Nimble, a C compiler, Python 3 and `readelf` (binutils). The examples use a loopback HTTP fixture and need no model account or key. Pilot participants can record their experience on the [worksheet](sdk_pilot.md).

Start in the SDK source directory, in a Bash shell. Keep the same shell for the following steps.

```bash
set -e
SDK=$(pwd -P)
test -f "$SDK/nimagent.nimble"
nim --version
nimble --version
PILOT=$(mktemp -d)
echo "$PILOT"
mkdir -p "$PILOT"/{pkg,project,bin}
printf '[]\n' > "$PILOT/pkg/packages_official.json"
(cd "$SDK" && nimble --useSystemNim --offline --nimbleDir:"$PILOT/pkg" -y install)
cp "$SDK"/tests/consumers/explicit/{slate,metronome,atlas}.nim "$PILOT/project/"
cd "$PILOT/project"
unset NIMPATH NIMAGENT_SRC
build_example() {
  nim c -d:release --parallelBuild:4 -d:nimagentProfile="$2" \
    --nimblePath:"$PILOT/pkg/pkgs2" -o:"$PILOT/bin/$1" \
    --processing:filenames --listFullPaths:on "$1.nim" >"$PILOT/$1.log" 2>&1 ||
    { tail -30 "$PILOT/$1.log"; return 1; }
}
```

**1. Build an agent without a provider.** Open the copied [Slate program](../tests/consumers/explicit/slate.nim). It imports `nimagent` and calls `buildAgent("Slate", AgentOptions(offline: true, ...))`. The SDK creates its session and journal. Running the binary prints `Slate`.

```bash
build_example slate offline
"$PILOT/bin/slate"
```

**2. Add a typed tool and a user preference.** Open the copied [Metronome program](../tests/consumers/explicit/metronome.nim). The host chooses a provider, registers the Nim procedure `seconds(minutes: int)` with explicit read-only and no-network permissions, and declares the persistent `depth` preference with allowed values 1–5. Inspect the generated help, set the preference, then reopen the session in another process.

```bash
build_example metronome openai
export CLOCK_STATE="$PILOT/manual-state" CLOCK_ENDPOINT=http://127.0.0.1:1/v1 CLOCK_API_KEY=fixture
"$PILOT/bin/metronome" --help
"$PILOT/bin/metronome" --session=clock --depth=4
"$PILOT/bin/metronome" --resume=clock --show-depth
```

The help lists `--depth` and omits model selection. The last command prints `4`. These controls run locally. The fixture step below supplies its own listening endpoint when exercising inference.

**3. Compose a role, a source and embedded control.** Open the copied [Atlas program](../tests/consumers/explicit/atlas.nim). The host allows the roles `reader` and `editor`; it selects `editor` through `controlRole` on the embedded channel. A contributor supplies a revisioned catalog entry. The second launch explicitly registers and dispatches the local `edition` tool. Inspect the JSON fields `role`, `entryRevision`, `tools` and `edition`.

```bash
build_example atlas offline
"$PILOT/bin/atlas"
"$PILOT/bin/atlas" --edition
```

**Verify the tool exchange.** Run the supplied fixture once per fresh pilot directory. It uses the three binaries you just built. For Metronome it requests `seconds(3)` over loopback and checks that the SDK sends back the tool result `180` in the second POST. It also checks the bounded preference, model lock, role and manifest, and confirms the compiler imported the installed package. The final line starts with `PASS three external consumers`.

```bash
python3 "$SDK/tests/explicit_consumers.py" "$PILOT" "$SDK" --first-steps
```

## Compose tools, roles, context and controls

`buildAgent` is a convenience facade. Its strict registry requires explicit tool permissions by default. `requireExplicitPermissions: false` opts into legacy metadata. Native code remains the tool author's responsibility. `newAgent` supports injection of an existing tool registry, session or journal; use `offline = true` for a provider-free instance. Historical defaults include Ollama in profiles that incorporate it. Choose the provider or offline mode explicitly for a new program.

Use `AgentOptions.storage` for recovery from a selected backend, or pass an existing `session`. Use `memory` for a supplied history, `hooks` for callbacks and `contributors` for the context assembler. Attach optional roles with `attachRoles`. [Memory contract](editable_memory.md)

For a portable conversation export, `MemoryHistory.saveToDisk` writes projected messages, the system prompt and summaries. `loadHistoryFromDisk` reconstructs a history from this JSON, including existing exports. To recover working facts and committed limits across processes, open the same durable session storage with the same session ID. The conversation export omits those records.

## Controlled execution and advanced modules

Use `runSync` or `await runResult` and inspect the structured status. `nimagent/runtime/inspection` exports `constructionManifest()`. It reports adapter availability in the compiled profile separately from registered tools, declared channels, mutable features, session ledgers and attached context. Individual actions remain subject to live permissions, confirmations, presentation and revision checks. Diagnostic IDs are public host labels. Prompts, file contents, endpoint URLs, credentials and preference values are excluded.

Read the [limits and execution contract](explicit_execution.md) for ceilings, observation, cancellation and recovery. Procedures, bounded delegation, editable memory, adaptation and mandates each have their own opt-in contracts in the [capability map](sdk_capabilities.md).

### Automatic normalization of structured results

For a general-purpose agent, no normalization module or result schema is
necessary. The SDK recognizes structured boundaries from the request and tool
schemas. Free-text replies remain untouched. Normalization is enabled by
default; change the configuration directly, or reuse a configuration:

```nim
import nimagent

let agent = newAgent()
agent.config.normalize = false # No automatic representation repair.
agent.config.normalizationLevel = nlValidate # Alternative: keep normalization enabled but validate only.

var config1 = buildConfig(normalize = true, normalizationLevel = nlWhitespace)
let agent1 = newAgent(config = config1)
```

For a typed result, use the existing `runStructured(Answer, prompt)` entry
point: its schema is generated and used automatically. No module declaration
is required. If the application has a fixed result shape for ordinary
argument or TUI tasks, it may set `agent.config.responseSchema =
schemaForType[Answer]()` (or use an existing provider response schema).
Only this application-specific contract needs declaration.

On development main, check for `rsBlocked` with code
`unsupported_final_schema` before using the reply. Correct the schema at the
reported path and try again. For example, an untyped property or a `pattern`
constraint is outside the [supported subset](contracts/runtime.md#final-schema-admission-development-branch).
`runStructuredRaw` raises `ValueError` for invalid contracts before sending.
Disabling normalization does not disable this check.

For automatic selection on a typed call, use
`await agent.runStructured(Answer, prompt, schemaPolicy = spPreferNative)`.
This permits a JSON instruction when the adapter cannot encode the schema.
For example, an optional field may prevent strict OpenAI encoding. Choose
`spRequireNative` to refuse that call before planning or `spPromptOnly` to
always use a text instruction. For ordinary calls with a configured response
schema, set `provider.options.schemaPolicy` before sharing the provider.
The default preserves existing behavior. See [schema transport selection](contracts/runtime.md#schema-transport-selection-development-branch)
for the supported subset and persistence of instructions in history.

The default `nlEnvelope` level tolerates exact JSON envelopes and outer
whitespace; guarded tool patch terminators still require the existing effect
validation. For explicitly declared read-only tool integer properties (such
as the catalogue pager's line arguments), it also accepts canonical decimal
strings without changing the value. No reference or revision is inferred.
`nlWhitespace` and `nlValidate` are tighter choices.
The original reply is always in `RunResult.text`; validation, accepted
representation and refusal are in `RunResult.finalObject`.
For complete structured ReAct responses (including the execution leg of
PlanAndExecute), an application may explicitly authorize an additional
answer-only inference after structural validation refuses the response:

```nim
agent.config.structuredResponseRetries = 1 # Default 0; maximum 2 per run.
```

This is separate from deterministic normalization. The retry consumes the same
step, inference and physical POST allowances; it never exposes tools, starts
new work, relaxes the schema or retries the transport automatically. It is
not available for Direct, progressive streaming, truncated output, unsupported
schemas, oversized responses, explicit adaptation or suspended budget reports.
The canonical journal retains each refused response and its validation receipts,
and the terminal event records the final raw and presented results. Metadata
exports omit response content. A valid JSON result is not proof of mission success.

See [normalization boundaries and external tests](qa/declarative_harnesses.md#normalization-boundaries).

## Pinned installation and compatibility-constructor exercise

The following installation exercise targets the current development package and its compatibility constructor. Use the explicit path above for new agents. Earlier qualification reports retain their original source revisions.

## Prerequisites

Verified on Linux x86_64 with Nim **2.4.0**, Nimble **0.26.2**, GCC **13.3.0**
and the native C backend. Put the supported Nim distribution on PATH and check:

```bash
nim --version
nimble --version
gcc --version
```

A C toolchain/runtime is required; the SDK has no mandatory third-party Nim
dependency. Plain localhost HTTP needs no OpenSSL. For HTTPS, the consumer must
compile with `-d:ssl` and provide OpenSSL runtime libraries and CA certificates
(`libssl.so.3` and `libcrypto.so.3` on the tested host).

## 1. Obtain sources and install

This is development package **0.5.1**. Pin its Reference commit as well as its
package version. Use existing Git access or request an identified ZIP from the
maintainer. Installation by name in the public Nimble index is not a verified
channel.

Set `SDK_REV` to the full 40-character reference commit for the version you
install. For **0.5.1**, that is the Reference commit in `CHANGELOG.md` (same
SHA as annotated tag `v0.5.1`). Do not treat a moving branch or a package
version as a source pin. In Bash, set `SDK_REV` to that SHA (for example, run
`read -r -p 'SDK commit SHA: ' SDK_REV` and paste it), then validate the
selection:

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

Nimble installs a copy, not a link to the checkout. It may download its package
index on first use. A download failure is separate from an SDK build failure.
The [ZIP alternative](#identified-zip-alternative) needs no `.git` directory.

## 2. Create your own project

```bash
mkdir first-agent
cd first-agent
cp "$SDK_SOURCE/SOURCE_REVISION" SDK_SOURCE_REVISION
```

Save `first_agent.nimble`:

<!-- sdk-consumer-manifest -->
```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.5.1"
```

The exact-version requirement resolves the local installed copy. It does not
publish the package or pin a Git commit by itself. Keep `SDK_SOURCE_REVISION`
and use a fresh `NIMBLE_ROOT` per source revision.

Save this complete `agent.nim`:

<!-- sdk-consumer-program -->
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

The public import supplies the typed tool macro, constructor, async backend and
results. There is no registry, async wrapper, storage or callback to construct.

## 3. Compile

From your consumer directory:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama
```

This does not contact a model. It uses the installed package, with no internal
imports, `--path:src` or inherited checkout `config.nims`. For a hosted HTTPS
provider, select its adapter profile and add `-d:ssl`.

## 4. Prepare the local provider and run

The default is **Ollama**, model **llama3.2**, at `OLLAMA_HOST` or
`http://localhost:11434`. It never selects a paid provider or hosted fallback.
After installing Ollama separately, start `ollama serve` in another terminal:

```bash
ollama pull llama3.2
./agent
```

The tested pair is **Ollama 0.40.13 / llama3.2:latest**, GGUF Q4_K_M,
digest `a80c4f17acd55265feec403c7aef86be0c25983ab279d83f3bcd3abbcb5b8b72`.
The server reported 101.7 seconds for its first cold CPU response under the
evaluator workload. The example therefore sets a 180-second request timeout;
the global SDK default stays 60 seconds. No preloading wrapper is needed.
The qualification inspected the real tool result received by the model, then
continued with Qwen2.5-Coder 3B and reopened the session in another process.
The native/OpenAI-compatible protocols used the same real Ollama provider;
a second hosted provider remains unqualified without configured credentials.
See [the CLI and real-model report](qa/sdk_cli_real_delivery.md) for limits.
The deterministic fixtures remain separate protocol/runtime tests.

The final text and actual actions answer different questions. `rsCompleted`
means a final response, including when a tool was denied or failed. Inspect
`agent.toolActions(reply)` (`asCompleted`, `asDenied`, `asFailed`, or an
indeterminate started action) and tool messages. The other four run statuses
remain `rsPartial`, `rsBlocked`, `rsSuspended` and `rsFailed`.
`runSync` is for the top level of a script. In an existing event loop use
`let reply = await agent.runResult(...)`.

## 5. Choose a provider or change it interactively

Supply an explicit provider to replace Ollama, for example
`newAgent(newOpenAIProvider(model = modelId), tools = [addTool()])`, using a model
id available at your server and credentials already configured in the environment.
Compile that application with `-d:nimagentProfile=openai`; no other adapter is
selected automatically. [Provider setup](provider_setup.md) lists constructor
options and environment names. No validation inference is sent when selecting.

For an interactive application, save this complete `cli_agent.nim` next to your
first project:

<!-- sdk-cli-program -->
```nim
import std/options
import nimagent
import "nimagent/interface/terminal"

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let primary = newOllamaProvider(model = "llama3.2")
let alternate = newOllamaProvider(model = "qwen2.5-coder:3b")
primary.options.timeoutMs = 180_000
alternate.options.timeoutMs = 180_000
var cfg = buildConfig(interactive = true, workspaceTools = false)
var policy = cfg.control.get()
policy.features.incl(cfgModel)
policy.selections = @[LLMProvider(primary), LLMProvider(alternate)]
cfg.control = some(policy)
let agent = newAgent(primary, tools = [addTool()], config = cfg)
quit(waitFor agent.runCliMain())
```

```bash
nim c --nimblePath:"$NIMBLE_ROOT/pkgs2" -d:nimagentProfile=cli --nimcache:build/nimcache-cli -o:cli_agent cli_agent.nim
./cli_agent -i
```

This development SDK example explicitly permits interactive control and two local model choices on the same connection. Install both models before selecting them on a real Ollama server. The help and startup options follow the host policy. To allow switching providers, explicitly attach the permitted adapters and grant both cfgProvider and cfgModel. [Host control policy](compiled_control.md)

Use `/help`, `/model` or `/model qwen2.5-coder:3b`. The following selection syntax also applies to hosts that permit provider changes.
`/model MODEL_ID` keeps the active connection, including ids such as
`/model qwen2.5-coder:3b`. Only the built-in adapter prefixes (including allmodels) are reserved
for provider selection. `/model -- MODEL_ID` forces a literal id even when
it begins with a reserved prefix. A known adapter absent from this build
is refused explicitly, without network discovery. With an explicit control policy, the CLI lists only permitted model choices,
not a remotely fetched catalog. Historical hosts without a control policy
retain the compiled-adapter selection behavior. An absent adapter, a locked
choice or incompatible retained context is refused explicitly. The old provider
stays active. Transitions happen between runs, preserving history, tool results,
evidence and consumed ceilings; tools are not replayed.

`lockProvider = true` on a provider constructor freezes its choice, while
`lockModel = true` separately freezes the model. The provider lock permits model
and connection-setting changes. A locked model rejects cross-provider and cross-endpoint transitions
because model identity across servers is not established. These are application
controls, not isolation from host code. An explicitly invoked terminal interface
supplies confirmation when permitted by the host; absent a terminal it refuses
without reading stdin.

## Script exit status

`quit(waitFor agent.runCliMain())` keeps process control in your entry point.
For `--prompt`, stdout contains the answer or partial text; stderr contains the
run status, diagnostic and individual tool states. The helper suppresses the
built-in console trace during one-shot execution; the operational journal and
configured JSONL/custom sinks remain available. Terminal confirmation writes its
prompt to stderr. A completed run can still contain failed or denied tools.

| Run / CLI outcome | Process exit code |
| --- | ---: |
| `rsCompleted` (unless final object contract refused) | 0 |
| `rsFailed` or CLI I/O error | 1 |
| `rsPartial` (truncated output) | 2 |
| `rsBlocked` | 3 |
| `rsSuspended` (including exhausted session allowance) | 4 |
| Invalid CLI configuration | 64 |
| Completed response refused by a structured result contract | 65 |

Help and a normally closed interactive session return 0. Interactive turns show
their own run/tool statuses. The legacy `runCli(): Future[string]` remains
supported, including its text return; discarding it does not propagate a process
exit status. Migrate `discard waitFor agent.runCli()` to the `quit(...)` line above.
Inside an async entry point use `quit(await agent.runCliMain())` at its outer edge.

## Defaults and explicit controls

`AgentConfig(maxSteps: 5)` retains the other object defaults. Explicit zero and
false are preserved; negative ceilings and malformed/requested missing JSON
configuration files raise actionable errors. An empty model means inherit the
provider's effective model, not a hidden `gpt-4o-mini` override.

| Control | Default / meaning |
| --- | --- |
| `maxSteps` | 10 per run; 0 explicitly unlimited |
| `maxProviderSends` | 0 unlimited; when set, cumulative **session** inference calls, including compaction and cognitive checks |
| `maxProviderPosts` | 0 unlimited; session HTTP POST reservations, including retries and RAG embeddings |
| Context | 0 auto from adapter per request; 8 preferred recent turns, 80% compaction trigger / 60% target |
| Output | 2,048 tokens in provider options; override `maxTokens` or explicitly use `none(int)` to omit it where the protocol allows (Anthropic still requires its 4,096-token fallback) |
| Timeout / retries | 60,000 ms per request; 2 retries, Ollama 3; timeout 0 explicitly disables it |
| Memory | In RAM, no implicit disk save; history unbounded, tool output over 4 KiB externalized |
| Diagnostics | Metadata-only console tracing on, JSONL off; operational journal retained |

For example, pass `config = AgentConfig(maxProviderSends: 8, maxProviderPosts: 12)`
to bound a session. These are not cost ceilings. A retry consumes another POST;
an uncertain request retains its reservation. Reopening the same
`FileStorageBackend` restores the stricter saved ceilings. A legacy session with
untracked inference cannot establish a remaining allowance: restore its proven
ledger or start a new session rather than resetting it. See the delivery report
for portable task-checkpoint limits and crash guarantees.

Migration: omitted output caps now mean 2,048 tokens, and `maxProviderSends`
previously counted primary calls per run. Model/provider selection is now unlocked
by default (`cfgModel`, `cfgProvider`); remove those features or set constructor
locks to restrict it. Model/connection changes copy provider settings so another
agent sharing the original provider is not mutated. Other security controls keep
their defaults. Explicit global model selection requires an adapter able to copy
and report its model.

## Compose working tools, memory, MCP and a bounded reader

The complete [repair example](../examples/example_usage_repair.nim) uses
`nimagent` and `nimagent/tools/work_tools`. The complete
[revision example](../examples/example_usage_revision.nim) uses `nimagent`,
`nimagent/memory`, `nimagent/mcp` and `nimagent/delegation`. These extensions stay
optional; the first agent above still imports only `nimagent`.

Install the selected `SDK_REV` and obtain its example files from `SDK_SOURCE`;
do not mix source revisions. Earlier qualification reports describe the commits
they actually tested.
The [consumer receipt](qa/wave3_consumer.md) preserves the earlier example trials;
the [qualification report](qa/wave3_delivery.md) identifies the combined package.
In your external consumer:

```bash
cp "$SDK_SOURCE/examples/example_usage_repair.nim" repair.nim
cp "$SDK_SOURCE/examples/example_usage_revision.nim" revision.nim
cp "$SDK_SOURCE/examples/journey_api_provider.nim" journey_api_provider.nim
cp "$SDK_SOURCE/tests/consumers/wave3/source_server.py" source_server.py
nim c --nimblePath:"$NIMBLE_ROOT/pkgs2" -d:ssl -d:nimagentProfile=openai \
  --nimcache:build/repair -o:repair repair.nim
nim c --nimblePath:"$NIMBLE_ROOT/pkgs2" -d:ssl -d:nimagentProfile=openai \
  --nimcache:build/revision -o:revision revision.nim
```

There is no `--path:src`, internal SDK import or inherited repository config.
Prerequisites beyond Nim/C are Git and Python 3. The Python stdio server is a
small read-only fixture for **MCP 2025-06-18**, not an extra Nim dependency. The
independently versioned server used in wave 2 remains a separate
[interop recipe](mcp_local.md).

Full repair/revision journeys require an **explicit OpenAI-compatible API**
configuration before any call: `NIMAGENT_CAMPAIGN_PROVIDER=openai` (or `api`),
`OPENAI_API_KEY`, `NIMAGENT_API_MODEL`, and optional `OPENAI_BASE_URL` (defaults
to `https://api.openai.com/v1`). There is no implicit model id, no Ollama branch
for these journeys, and no OpenRouter endpoint unless Quentin authorizes it.
Missing or incoherent configuration exits with a readable error before network
use. Bounded local sub-tasks use
[`example_local_calibrated.nim`](../examples/example_local_calibrated.nim) with
`localCalibratedContextRequest` instead. There is no implicit request allowance;
the qualification campaign uses its own durable guard and these examples do not
claim a monetary ceiling.

A disposable repair workspace can be prepared without exposing its verifier as a
modifiable source:

```bash
WORK_ROOT="$PWD/usage-a"
mkdir -p "$WORK_ROOT/repo"
printf 'def total(a, b):\n    return a - b\n' > "$WORK_ROOT/repo/calc.py"
git -C "$WORK_ROOT/repo" init -q
git -C "$WORK_ROOT/repo" -c user.name=Example -c user.email=example@example.invalid add calc.py
git -C "$WORK_ROOT/repo" -c user.name=Example -c user.email=example@example.invalid commit -qm fixture
cat > "$WORK_ROOT/verify.py" <<'PYVERIFY'
import runpy
f = runpy.run_path("calc.py")["total"]
assert f(5, 2) == 7
assert f(-2, 8) == 6
print("VERIFIED sums")
PYVERIFY
./repair "$WORK_ROOT/repo" calc.py "$WORK_ROOT/verify.py" 'The total function returns incorrect sums. Fix and verify it.'
git -C "$WORK_ROOT/repo" diff -- calc.py
(cd "$WORK_ROOT/repo" && python3 "$WORK_ROOT/verify.py")
```

The host reads the authorized initial file into bounded context; the model then
chooses search/read/edit/verify actions through the standard tool loop. An edit
must use the actual revision returned by `workRead`. The desired observable
result is a correct diff and `VERIFIED sums` from the external verifier. A final
`rsCompleted` text alone does not establish a successful repair. Check the printed
tool outputs and run the independent command on the exact resulting checkout.
The seed read must fit its explicit bounds; larger projects need targeted source
selection rather than increasing all context indiscriminately.

The second recipe persists a sourced finding, then runs its verification in a
new process after a real source change:

```bash
WORK_ROOT="$PWD/usage-b"
mkdir -p "$WORK_ROOT"
printf 'retention_days = 30\n' > "$WORK_ROOT/authority.txt"
./revision observe "$WORK_ROOT/state" "$WORK_ROOT/authority.txt" "$PWD/source_server.py"
printf 'retention_days = 7\n' > "$WORK_ROOT/authority.txt"
./revision verify "$WORK_ROOT/state" "$WORK_ROOT/authority.txt" "$PWD/source_server.py"
```

The host deterministically reads the granted source through MCP, records its
provenance and chooses to launch one read-only child. Shared operation quotas are
installed before the MCP read. After the read is confirmed and its server closed,
the registry is cleared so the model cannot select a disconnected tool. The
model supplies the finding and the revised text. The child receives only the current authority and
previous finding under a bounded context; the old parent conversation is not
copied. The expected factual transition is 30 to 7 days, with a new memory
revision and the old revision retained. The program prints the child's session
and parent identity. The host grants only this explicit project scope. It does
not silently share memory with another mission. A model response still needs
application-specific factual verification before being treated as established
knowledge; provenance records origin, not truth.

| Diagnostic | Action |
| --- | --- |
| `connection refused` / provider timeout | Check `OPENAI_BASE_URL`, key and model for full journeys. Do not switch to Ollama or download weights. |
| `set NIMAGENT_CAMPAIGN_PROVIDER=openai` / `local/Ollama is not valid` | Full journeys refuse local providers; set the API campaign env, or use `example_local_calibrated.nim` for a bounded local sub-task. |
| `NIMAGENT_API_MODEL is required` / `OPENAI_API_KEY is required` | Both are mandatory for full journeys; there is no implicit `gpt-4o-mini`. |
| OpenRouter refused | Outside the authorized campaign unless Quentin enables it; clear `OPENROUTER_*` leftovers or set an explicit OpenAI `OPENAI_BASE_URL`. |
| `stale_revision` | Re-read the source or memory, inspect the competing change, then explicitly decide whether to retry. |
| Work command denied / dirty checkout | Use a dedicated Git checkout with only allowed tracked changes; keep verifier, state, caches and generated files outside it. |
| MCP tool error / unconfirmed stop | Inspect transport/tool outcome separately; do not treat it as a finding or retry an unknown effect. |
| No persisted finding / finding already exists | Use `observe` once on a fresh state, then `verify` in a later process. |
| Child partial, failed or cancelled | Preserve that outcome; a cancellation request is not confirmed termination and `awaitStopped` can wait for non-cooperative host work. |

The installed fixture recipe is `python3 tests/wave3_acceptance.py --revision SHA`.
It compiles these same examples with an explicit deterministic provider, verifies
real edits/MCP/files/processes, measures public imports and compiles the real
Ollama branches without executing them. Its timings separate package installation,
example configuration, compilation and first useful fixture execution. Toolchain
and model preparation are not measured by that recipe. Real model attempts and
all their outcomes are recorded separately by the qualification report; neither
recipe is a study with human developers or a general reasoning benchmark.

## Pilot worksheet (planned, not yet run)

Audience: **2–3 developers who know basic Nim**, without NimAgent internals.
This is a proposed evaluation, not a completed user study. Nobody has been
contacted or counted as a participant by this delivery.

Prepare Git/ZIP access, Nim 2.4.0 and the tested local Ollama/model pair above.
Log toolchain setup, model preparation and downloads separately. Start **T0**
once the toolchain and model are ready. The proposed **under 20 minutes** target
is wall time T0 → first inspected real tool result, including SDK installation,
compilation, diagnosis and inference waits. Tag any source-download time after
T0 separately; do not silently subtract it from that target.

| Step | Participant task | Evidence to record |
| --- | --- | --- |
| Install | Follow sections 1–2 using the identified revision and an isolated Nimble directory. | Source SHA, package/toolchain/model versions; acquisition and install times. |
| First agent | Compile and run the complete example in sections 3–4. | T0, compile/run times, actual Tool result, final response and first-success time. |
| Personal tool | Add one synchronous typed tool for a small personal need, using only public imports. Use a harmless local receipt if an effect is needed. | Tool declaration, expected/actual value, tool action state and receipt count. |
| Invalid configuration | Try `./cli_agent --config /definitely/missing/pilot.json --prompt hello`. | Exit 64, stderr naming the missing file, correction understood; no model call needed. |
| Interpret outcomes | Classify the already recorded CLI examples: success 0 / rsCompleted, truncated text 2 / rsPartial, failure 1 / rsFailed. Read stdout and stderr separately. | Explain why partial is not success and why rsCompleted does not certify every tool; use the existing delivery evidence instead of generating extra live failures. |
| Resume | Reopen the same persisted session in another process; inspect its retained tool result and verify the receipt is unchanged. | Same directory/session id, restored counters, retained value, one completed effect; record any requested new action instead of replaying it manually. |

For the persistence exercise, use the existing public storage parameter in your
consumer; no registry or custom confirmation handler is needed:

```nim
let storage = newFileStorageBackend("pilot-data", "my-pilot")
let agent = newAgent(storage = storage, tools = [myTool()])
# Run and inspect the result; close storage before the process exits.
storage.close()
```

In the second process, reopen that same directory/id and use `tools = []` for
the inspection/continuation step so the effect tool cannot run again. Inspect
`agent.memory.messages` and the existing journal/tool states. Keep a separate
consumer/session directory per participant; close the first process before
opening the second. This exercise does not establish exactly-once recovery
after every possible crash; indeterminate actions still require reconciliation.

Proposed success criteria: first real tool in <20 minutes after T0; **zero
internal imports and zero maintainer interventions on the normal path**; correct
understanding of final text, run status and tool outcome; difficulties and all
interventions recorded, including failures or abandoned steps.

Use an anonymous participant id and one row per step:

| Participant | Step | Start/end | Downloads/preparation | Use/wait time | Value/status understood | Difficulty / intervention |
| --- | --- | --- | --- | --- | --- | --- |
| Not yet run | — | — | — | — | — | — |

No participant result is claimed here. Plan an explicit inference allowance
before scheduling: this worksheet neither resets nor spends the closed
campaign's **4 POST / 1 USD remainder**, including its consumed unknown request.
[Closure, receipts and support limits](qa/sdk_cli_real_delivery.md#clôture-vérifiée).

## Identified ZIP alternative

In a separate empty workspace, use existing authenticated GitHub CLI access or
receive this archive from an authorized maintainer. Set and validate `SDK_REV`
using the same [source selection](#1-obtain-sources-and-install) above before
running the following command:

```bash
gh api "repos/ThomasValbret/NimAgentLibrary/zipball/$SDK_REV" > sdk-source.zip
```

Verify the embedded commit and extract:

<!-- sdk-archive-extract -->
```bash
python3 - "$SDK_REV" <<'PY'
import pathlib, sys, zipfile
revision = sys.argv[1]
with zipfile.ZipFile("sdk-source.zip") as archive:
    assert archive.comment.decode("ascii") == revision, "ZIP revision does not match"
    prefix = "ThomasValbret-NimAgentLibrary-"
    roots = {name.split("/", 1)[0] for name in archive.namelist()}
    assert len(roots) == 1, "Unexpected ZIP layout"
    root = roots.pop()
    suffix = root.removeprefix(prefix)
    assert root.startswith(prefix) and 7 <= len(suffix) <= 40 and revision.startswith(suffix), "Unexpected ZIP root"
    assert all(name.startswith(root + "/") for name in archive.namelist()), "Unexpected ZIP layout"
    archive.extractall("archive-source")
source = pathlib.Path("archive-source") / root
normalized = source.with_name(prefix + revision)
if source != normalized:
    source.rename(normalized)
source = normalized
assert not (source / ".git").exists()
(source / "SOURCE_REVISION").write_text(revision + "\n")
print("Source revision:", revision)
PY
SDK_SOURCE="$PWD/archive-source/ThomasValbret-NimAgentLibrary-$SDK_REV"
NIMBLE_ROOT="$PWD/nimble-local"
```

Then use the same installation and consumer commands above. The selected source
must declare package version 0.5.1 for this recipe. Older tags (`v0.5.0`,
`v0.4.0`, `v0.3.0`, `v0.2.1`) do not identify the 0.5.1 package pin. No new
tag or release is created by this recipe. [Compiled agents](compiled_agents.md)
contains profile and cache details; [tools](tools.md) covers pure/new
async/legacy declarations. Full POSIX suites remain Linux-qualified; see
`docs/qa/platform_matrix.md`.
