<div align="center">

<img src="docs/assets/nimagent-mascot.webp" width="192" alt="NimAgent mascot: a crowned lynx with a violet cape" />

# NimAgent

### Give your model tools. Give your agent a mission. Keep control.

**The native Nim SDK for building AI agents that do real work.**

[![CI](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml)
[![Release](https://img.shields.io/badge/release-0.5.1-7857c5)](CHANGELOG.md)
[![Nim](https://img.shields.io/badge/Nim-2.4%2B-ffca28?logo=nim&logoColor=black)](https://nim-lang.org/)
[![License](https://img.shields.io/badge/license-Apache--2.0-263238)](LICENSE)

[Quickstart](#quickstart) · [Examples](#three-ways-to-start) · [DevOps & capabilities](docs/DEVOPS.md) · [Documentation](docs/getting_started.md)

</div>

Build an agent in a few lines of Nim. Start with a model and a question; add tools, memory, project awareness and durable work when you need them. NimAgent handles execution, tracing and recovery. You focus on the application.

```nim
import nimagent

let agent = newAgent() # Local Ollama, llama3.2
let reply = agent.runSync("Explain this idea in simple terms.")
echo reply.text
```

## Quickstart

Install [Nim 2.4+](https://nim-lang.org/install.html), Git, a C compiler and [Ollama](https://ollama.com/). Start Ollama if needed, then pull the model. The first example needs no hosted API key.

```bash
ollama pull llama3.2
git clone https://github.com/ThomasValbret/NimAgentLibrary.git
cd NimAgentLibrary
git checkout v0.5.1
nimble -y install
```

In a separate directory, save the four-line example above as `agent.nim`, then run:

```bash
nim c -r agent.nim
```

The SDK is available from source; installation by name in the public Nimble index is not established yet. The release is **0.5.1**. For reliable builds use the isolated, exact-commit recipe below. HTTPS providers need OpenSSL, CA certificates and `-d:ssl`.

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

**Chat.** Use the four-line example above. Add an explicit provider whenever you want a different model.

**Tools.** Ordinary Nim functions become typed tools with `llmTool`. The expanded quickstart gives a complete checked example.

**Project.** Start with [the read-only project recipe](docs/assistant_recipes.md) on the development branch: one authorized directory, scoped discovery, lexical search and a bounded architecture contribution. Choose a role configuration and attach editing capabilities only when you explicitly want file edits. No role-specific constructor.

## What makes NimAgent different?

- Native SDK: compile a binary, embed it or run a terminal agent.
- Model-independent execution traces, checkpoints and deterministic recovery.
- Three editing strategies, including Hashline; scope and revision checks.
- Built-in vector memory and hybrid retrieval, without a dedicated vector DB.
- Scoped workspace discovery, context assembly and editable durable memory.
- Local or hosted model adapters, explicit tool permissions and bounded missions.

[See all capabilities, qualification evidence and operational limits →](docs/DEVOPS.md)

## Documentation

[Getting started](docs/getting_started.md) · [Assistant recipes (development)](docs/assistant_recipes.md) · [Providers](docs/provider_setup.md) · [Tools](docs/tools.md) · [Examples](examples/) · [DevOps](docs/DEVOPS.md) · [French composition guide](docs/agent_composition.fr.md)

Apache-2.0 ([LICENSE](LICENSE), [NOTICE](NOTICE)). [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md). Where paired French and English guides diverge, the French guide is the reference.

