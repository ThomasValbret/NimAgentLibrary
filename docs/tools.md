# Tools

`nimagent` provides a typed, permission-aware tool system. Tools are registered in a `ToolRegistry`, exported to providers as JSON Schemas, and validated automatically against their JSON Schema on every `callTool` invocation.

## Built-in tools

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
import std/[asyncdispatch, strutils]
import nimagent

llmTool "Formats a greeting with tags":
  proc formatGreeting*(name: string, tags: seq[string], excited: bool = true): Future[string] {.async.} =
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
import nimagent/tools/macros

registry.register(
  agentTool("Multiplies two integers") do:
    proc multiply(a, b: int): int = a * b
)
```
