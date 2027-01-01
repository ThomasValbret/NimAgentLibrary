# Quickstart

For a first run **without a model**, follow the development [SDK manual](sdk.md) · [Manuel en français](sdk.fr.md).

## Install

Choose an immutable release or full development commit before installing. The current tagged release is **0.5.1**. The development tree still has that package version; a version number alone does not distinguish it from the release. Nim >= 2.4.0, Nimble, Git and a native C compiler are needed. [Full pinned installation and ZIP recipe](../getting_started.md).

```bash
git clone https://github.com/ThomasValbret/NimAgentLibrary.git
cd NimAgentLibrary
git checkout --detach 6d840e9838d1bd319f025e2a3ec00f06f9390648
nimble -y install
```

## First tool

Run a local Ollama server with a tool-capable installed model (for example the SDK's default `llama3.2`, if available in your environment). Save in a separate project:

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo message.content
```

```bash
nim c -r agent.nim
```

Inspect tool results rather than assuming the model called the tool. A real model may refuse or answer without invoking it. The offline installed-package acceptance suite uses a local protocol fixture and checks the actual result 42:

```bash
# From the SDK checkout, on a supported Linux test host
nimble sdk_acceptance
```

## Offline construction

```nim
import nimagent

let agent = buildAgent("offline", AgentOptions(offline: true))
echo agent.tools.hasTool("workShell")
```

Compile with `nim c -d:nimagentProfile=offline -r agent.nim` if you want to exclude built-in network adapters. Offline construction is not an OS sandbox for arbitrary native code. No provider inference is available until an appropriate provider is configured.

Next: [agents](agents.md), [provider setup](../provider_setup.md), [tools](../tools.md), [installed consumers](../../tests/consumers/).
