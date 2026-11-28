# Tools

Use `llmTool` to expose a Nim procedure to your agent. Tool arguments are
validated automatically against the generated JSON Schema.

## First custom tool

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
echo reply.status, ": ", reply.text
```

Arrays and sequences are accepted directly, including `tools = []` and
`tools = @[]`. Omitting `tools` still creates an empty registry; existing
`tools = newToolRegistry(...)` callers keep working. Tools that do no async I/O
need no `Future[T]` or `{.async.}`.

## A tool that really awaits asynchronous work

Use `async = true`, keep the business return type, and write each required
`await` explicitly. Everything in this complete example is exported by `nimagent`:

```nim
import nimagent

llmTool("Adds two integers asynchronously", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    return a + b

let agent = newAgent(tools = [addLaterTool()])
let reply = agent.runSync("Use addLater to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)
```

With the package installed and local Ollama running with `llama3.2`, compile with
`nim c -r example_async_tool.nim`. The complete source is in
[example_async_tool.nim](../examples/example_async_tool.nim). The deterministic
[installed-package recipe](qa/sdk_tool_async_meta_delivery.md) requires no model.
The default provider and all `RunResult` statuses remain those of the simple SDK.

The annotation generates the `Future[T]` return and the selected backend's async
pragma for you. It **does not turn blocking system calls into non-blocking I/O**,
create threads, or start another scheduler. Use an actual async operation inside
the body. A pure arithmetic tool needs no async metadata.

### Applications that already run asynchronously

Keep `await agent.runResult(...)` inside your application's async code. `runSync`
is for the top level of scripts, outside an active event loop:

```nim
# With addLater declared as above:
proc main() {.async.} =
  let agent = newAgent(tools = [addLaterTool()])
  let reply = await agent.runResult("Use addLater to calculate 20 + 22.")
  echo reply.status, ": ", reply.text

waitFor main()
```

## Advanced: declaration forms and diagnostics

The metadata must be a compile-time boolean (`true`, `false`, or a boolean
`const`). A runtime variable, string, or integer is rejected by the compiler,
which points to the declaration and expects `async: static[bool]`.

| Declaration | Behavior |
|---|---|
| No metadata, return `T` | Historical synchronous tool, unchanged |
| No metadata, `Future[T] {.async.}` | Historical async tool, unchanged |
| `async = true`, return `T`, no pragma | Generates `Future[T]` and the async pragma once |
| `async = true`, return `void`, an alias of void, or no return type | Generates `Future[void]`; action awaits completion and returns `""` |
| `async = true`, already `Future[T] {.async.}` | Accepted unchanged; no double transformation |
| `async = true`, only `Future[T]` or only the async pragma | Rejected: use the business type without the pragma, or keep both historical annotations |
| `async = true`, nested `Future[Future[T]]` (including an aliased inner Future) or alias of `Future[T]` | Rejected: use business return type `T` |
| `async = false`, ordinary synchronous signature | Synchronous tool |
| `async = false`, `Future[T]`, Future alias or async pragma | Rejected: remove the async signature or use `async = true` |

Aliases of ordinary business types are accepted; Future aliases are rejected
before a double Future can compile. Historical Future-returning procedures
without an async pragma keep working when
the metadata is omitted. The old explicit syntax remains valid alongside the new tools:

```nim
llmTool "Legacy async addition":
  proc legacyLater(a, b: int): Future[int] {.async.} =
    await sleepAsync(1)
    return a + b
```

Values continue to use the existing `$` serialization;
`JsonNode` produces JSON. A void result has no payload and becomes an empty tool
message, not a fabricated success message. Void aliases are classified from the
resolved result of the call, after one await for async tools; `$` is never
instantiated for void. Nested Future results behind an inner alias are rejected
on the user declaration, without automatically unwrapping another Future.
The void adapter also supports pure
and historical async void procedures.

Security metadata can be combined with the new syntax; it keeps the same meaning:

```nim
llmTool("Protected operation", secAlways, {tpRequiresConfirmation, tpNoNetwork}, async = true):
  proc protectedLater(value: int = 42): int =
    await sleepAsync(1)
    return value
```

Both shorter security forms work too:
`llmTool("...", secAlways, async = true)` and
`llmTool("...", {tpNoNetwork, tpReadOnly}, async = true)`.
The generated name, description, argument schema, defaults, permissions, and
confirmation path are preserved. The macro does not grant any authorization.
`agentTool` retains its historical pure and explicit `Future[T] {.async.}` forms;
use `llmTool` for the new metadata syntax.

The expansion uses `async_compat` symbols selected at compilation, with no direct
`asyncdispatch` import. Chronos is **not validated**: an actual attempt with
Chronos 4.4.1 fails during SDK import on an existing exception-effect constraint
in argument validation, before the tool declaration is expanded. The same failure
occurs on the lot 1 base; this delivery does not fix that backend issue.

## Advanced: registries and built-in tools

Use an explicit registry when you need dynamic registration or per-tool overrides.

### Echo tool

Side-effect-free diagnostic tool for verifying tool-calling round trips:

```nim
import nimagent

let registry = newToolRegistry()
registry.register(echoTool())
```

### Calculator tool

Deterministic recursive-descent arithmetic evaluator supporting `+`, `-`, `*`, `/`, `%`, right-associative `^`, unary `+/-`, and nested parentheses:

```nim
registry.register(calculatorTool())
# Direct helper also available: evaluateArithmetic("4 * (2 + 3)") == 20.0
```

### Time tool

Returns accurate timestamps in `ISO8601` (default), `RFC2822` (UTC/GMT), `Unix`, `Date`, or `Time`:

```nim
registry.register(timeNowTool())
```

### Sandboxed workspace tools

Constrained file operations bound to a configurable `WorkspaceConfig` root:

```nim
var wsCfg = defaultWorkspaceConfig("/tmp/agent_sandbox")
wsCfg.maxDepth = 3
wsCfg.maxFiles = 100
wsCfg.allowOverwrite = false

registry.registerAll(newWorkspaceTools(wsCfg))
# Registers: workspaceList, workspaceRead, workspaceWrite, workspaceSearch
```

Safety guarantees:
- Relative paths only (absolute paths and `..` traversal rejected);
- Symlink targets resolved and verified to remain inside `wsCfg.root`;
- Hidden files/directories rejected by default;
- Bounded recursion (`maxDepth`, `maxFiles`) and `maxReadBytes` / `maxWriteBytes` limits;
- Overwrite disabled by default unless `allowOverwrite` is enabled;
- Write tool carries `defaultWritePermissions()` (`tpRequiresConfirmation`, `tpWriteOnly`).

### Safe HTTP/HTTPS fetch tool (`httpFetchTool`)

Fetches public web pages or JSON APIs with timeout, byte caps, HTML-to-readable-text extraction, and built-in SSRF protection blocking loopback (`127.0.0.0/8`, `::1`, `localhost`), RFC1918 private networks (`10/8`, `172.16/12`, `192.168/16`), and link-local cloud metadata (`169.254.169.254`, `metadata.google.internal`):

```nim
registry.register(httpFetchTool(maxBytes = 262_144, timeoutMs = 15_000))
```

## Creating custom tools

### Using `llmTool` (top-level or local)

`llmTool` inspects sync or async Nim procedures, generates typed JSON Schemas (including `seq[int]` / `seq[string]` array `"items"` and optional defaults), and emits `<procName>Tool()`:

```nim
import std/strutils
import nimagent

llmTool "Formats a greeting with tags":
  proc formatGreeting*(name: string, tags: seq[string], excited: bool = true): string =
    let mark = if excited: "!" else: "."
    return "Hello " & name & mark & " [" & tags.join(", ") & "]"

# Optional SecurityLevel (`secNone` by default) and/or ToolPermissions overloads:
llmTool("Reviews sensitive config", secCognitif):
  proc readConfig*(name: string): string =
    return "Config " & name

llmTool("Writes deployment marker", secStandard, defaultWritePermissions()):
  proc writeMarker*(envName: string): string =
    return "Marked " & envName

let registry = newToolRegistry()
registry.register(formatGreetingTool())
registry.register(writeMarkerTool())
```

### Using `agentTool` (inline expression)

```nim
import nimagent

registry.register(
  agentTool("Multiplies two integers") do:
    proc multiply(a, b: int): int = a * b
)
```

### Invocation depuis un contrôleur externe

L’hôte construit son agent, puis passe un appel au même dispatch que la boucle d’inférence. Utiliser la source de décision par défaut conserve aussi les restrictions de présentation applicables aux propositions du modèle. L’hôte possède les identifiants de run et les callbacks. Un appel externe doit être sérialisé avec les autres opérations de la session.

```nim
let runId = agent.journal.newRunId()
let issued = await agent.dispatchToolCall(
  ToolCall(id: "lookup-1", name: "lookup", arguments: """{"key":"A"}"""),
  "Consulter A", runId)
case issued.state
of asCompleted: echo issued.rawOutput
of asDenied: echo issued.diagnosticCode, " ", issued.denial.code
else: echo issued.state, " ", issued.actionId
```

`ToolRegistry.invokeToolRaw(name, argsStr)` appelle du code natif de confiance après validation JSON et schéma. Cette primitive ignore les politiques de l’agent, la confirmation, le budget et le journal. Son résultat historique est une chaîne. `ToolRegistry.callTool` reste un alias déprécié avec cette même sémantique. Réserver cette API brute aux hôtes et aux tests de primitives. Une opération distante, une requête utilisateur ou un appel issu d’un modèle doit passer par le dispatch gouverné. Pour établir si un effet a commencé ou reste indéterminé, consulter les événements corrélés par session, run et action.
