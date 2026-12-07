# Simple SDK — first lot

> **Language.** This is the English translation. The French text in [`sdk_simple_api.fr.md`](sdk_simple_api.fr.md) is the reference if the two diverge.

The common path no longer requires building a registry, writing an
async procedure for a pure tool, managing `waitFor`, or implementing a
confirmation callback for the CLI. `RunResult` remains the explicit result contract.

## Before / after

Older path, still compatible:

```nim
import std/asyncdispatch
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): Future[int] {.async.} = return a + b

let registry = newToolRegistry()
registry.register(addTool())
let agent = newAgent("Calculator", newOllamaProvider(), tools = registry)
let reply = waitFor agent.runResult("Use add to calculate 20 + 22.")
echo reply.status, ": ", reply.text
```

New path (local Ollama, `llama3.2` model installed):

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
```

To inspect tool execution:

```nim
for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo message.content
```

`tools` accepts an array or a sequence, including `[]` and `@[]`. Overloads
with a list require that parameter; `newAgent()`, `tools = nil`, and calls with
a registry continue to select the older constructors. The list is
converted by `newToolRegistry`, with no second registration system. Signatures
with name, provider, hooks, storage, and other options remain
usable. Use `newAgent(offline = true, executionMode = emDirect, config = defaultConfig())` for the historical provider-free direct profile. The former alias is available only through the explicit compatibility import. See [the canonical construction guide](guides/agent_construction.md).

## Reproducible external recipe, without a paid model

From this checkout, with **Nim 2.4.0**, Nimble, and Python 3 on the PATH:

```bash
nimble sdk_acceptance
```

This command runs `python3 tests/sdk_acceptance.py`. The program:

1. Installs this checkout with `nimble --nimbleDir:<temp>/packages -y install`.
2. Copies [the consumer](../tests/consumers/sdk_simple/main.nim) into a temporary
   directory outside the repository, without the project’s `config.nims`.
3. Compiles with `nim c --nimblePath:<temp>/packages/pkgs2 main.nim`, without
   `--path:src`. `--nimblePath` selects only the packages directory
   installed for this isolated recipe. With an ordinary Nimble install,
   `nim c -r main.nim` is enough.
4. Starts an HTTP server on `127.0.0.1`, ephemeral port, then the binary. The fake
   provider requests `add(20, 22)`; the SDK runs the real Nim tool. The
   server checks that the tool message received equals `42`, then replies `42`.
   The consumer also checks the tool result in its public memory.
5. Compiles and runs the standard, minimal, CLI (`withCli`), and
   minimal+CLI (`nimagentCli`) profiles. Also compiles an older async caller using
   an explicit registry in each profile.
6. Verifies confirmation with a real pseudo-terminal: yes, no, empty input,
   EOF; via `runCli` and via `runSync`. Counts effective tool
   invocations (`1` if accepted, `0` otherwise).
7. Keeps a stdin pipe open with no input, then tests a pipe containing `yes`:
   neither blocks nor approves. The REPL without a terminal fails quickly.

Consumer binaries import only `nimagent` and, if needed,
`std/os`. The recipe uses a provider explicitly pointed at its local
fixture; no call to a paid provider. Nimble may download its package
index on the initial install. The pseudo-terminal part requires
POSIX; it is integrated into the Ubuntu CI.

## Confirmation and statuses

With `-d:withCli` (or `-d:nimagentCli`), constructors install
`defaultCliConfirmation` if no handler is supplied. `runCli` continues to do
so for agents built otherwise. Custom callbacks are
kept. Without CLI, the absence of a handler continues to refuse a protected tool.

Confirmation reads only a terminal stdin. `y`, `yes`, `o`, `oui` accept;
any other reply, EOF, or read error refuses. Outside a terminal,
immediate refusal, with no read. A human wait in a terminal remains
blocking; GUI/server applications can supply their async handler.

`runSync` directly calls `waitFor agent.runResult(...)`. The five statuses
(`rsCompleted`, `rsPartial`, `rsBlocked`, `rsSuspended`, `rsFailed`), codes,
text, usage, identifiers, and checkpoints follow the same path. Truncated
text remains `rsPartial`. Exceptions not absorbed by the async path
remain exceptions. Use this helper only at the root of a script,
never inside an async callback or an already-active event loop; in
that case keep `await agent.runResult(...)`.

Refusal of a tool remains an error tool result passed to the model,
which can then produce a final `rsCompleted` reply. That status indicates
a final reply, not the success of every action. The lot does not add
resumable confirmation; it does not turn a refusal into a suspension.

## Provider and compatibility

`newAgent()` chooses Ollama `llama3.2` at `OLLAMA_HOST` or
`http://localhost:11434`. Since the convergence lot, `defaultConfig().model`
is `""` to inherit from the provider, and the agent configuration exposes the
effective model. The default output ceiling is now 2,048 tokens;
see the other values and migrations in [Getting started](getting_started.md). Pass a provider explicitly to replace it,
or set `baseUrl` to ignore `OLLAMA_HOST`. An API key present in
the environment does not select a paid provider.

Persisted formats, the license, and publication do not change.
Existing truly async tools remain supported. The second lot adds
`llmTool(..., async = true)` with a business return and explicit `await`; see the
[tools guide](tools.md#a-tool-that-really-awaits-asynchronous-work).
