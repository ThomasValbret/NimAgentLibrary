# Compiled agents

A host selects the adapters present in its binary with the profiles below. At construction it can independently restrict interactive, argument and embedded control, the selectable connections and the settings that may change between runs. [Control policy and migration](compiled_control.md)


Start with the identified source installation and complete consumer in
[Getting started](getting_started.md). The supported recipe is Linux x86_64,
Nim 2.4.0 / Nimble 0.26.2 / GCC 13.3.0, native C backend.

## Choose one profile

The first Ollama application needs one explicit profile:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:release -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama
```

| Profile | Adapters | Optional modules through `import nimagent` |
| --- | --- | --- |
| `offline` | Base interface only; no HTTP client | Deterministic procedures, pure/async tools, storage, journal, context, security |
| `openai`, `anthropic`, `gemini` | Selected adapter | Same core; no RAG, skills, built-in tools, usage-cost emitter, demo/benchmark procedures |
| `ollama`, `lmstudio`, `llamacpp` | Selected adapter + shared OpenAI protocol implementation | Same core as above |
| `cli` | OpenAI-compatible, Ollama, Anthropic, Gemini, LM Studio, llama.cpp | CLI, RAG, skills, built-in tools, opt-in usage-cost emitter; no demo/benchmark procedures |
| `standard` (no flag) | All six | Historical public exports, including optional modules and demo procedures |

An offline application uses `newAgent(offline = true, tools = [...])` and the
existing deterministic `runProcedure` / `runTask` APIs. An application selecting
a provider passes its constructor explicitly; `newAgent()` defaults to Ollama
only when that adapter is present. Offline compilation defaults to no provider.
A missing adapter is a compile-time absence, independent of runtime choice locks.

Network profiles require `-d:ssl` only for HTTPS. The offline profile excludes
HTTP clients/adapters, including transitive barrel imports; asyncdispatch still
uses OS event and socket primitives. It is not a sandbox preventing host code
from importing its own network client.

The historical `-d:nimagentMinimal` strips RAG, skills and built-in tools without
selecting an adapter. `-d:withCli` / `-d:nimagentCli` remain supported; combine
minimal + CLI if desired. To retain an optional feature in a selected profile,
opt in with `-d:withRag`, `-d:withSkills`, `-d:withBuiltinTools` or
`-d:withUsageCosts`. Security and workspace keep their existing gates. The tested
profiles retain security. Direct imports of advanced modules are explicit opt-ins.
SQL and HTTP journal exporters remain explicit imports and are not barrel exports.

Selected adapters retain their useful protocol capabilities, including streaming;
profiles do not specialize every runtime branch. Ollama/LM Studio/llama.cpp inherit
shared OpenAI code. Excluding its public export alone would not exclude that code.

## Reproduce the measurements

From the SDK sources, with Nim 2.4.0 on PATH:

```bash
nimble sdk_profile_acceptance
```

This installs the package in an isolated Nimble directory and compiles the exact
same [offline procedure](../tests/consumers/sdk_convergence/measurement.nim) ten
times, with identical release options except for the profile and separate caches.
It executes the actual typed tool and verifies `42`. It records in
`build/profile-evidence.json`:

- All distributed files and bytes (profiles do not change package contents).
- Unique imported Nim modules from `--processing:filenames`, separately for SDK modules.
- Compiled C units from Nim's build JSON manifest.
- `ldd` libraries and unstripped release executable size.

These are different measurements. An unused import is not counted as linked
weight solely because it is imported. The table and exact evidence are in
[the delivery report](qa/sdk_coherent_runtime_delivery.md). Runtime locks do not
change any of these compilation selections. Binary sizes depend on compiler,
platform and the application exercised.

## Caches and runtime libraries

Use a project-local cache per profile, as in the commands above. This avoids
object reuse between separate `agent.nim` projects and concurrent TLS/non-TLS
builds. The installed copy remains usable after its temporary source checkout
is moved; `nimble sdk_installation_acceptance` forces that check for clone and ZIP.

Native executables need platform C libraries. OpenSSL is loaded at runtime for
HTTPS; the absence of a direct OpenSSL `ldd` dependency does not prove HTTPS is
self-contained. Python is needed for maintainer recipes, not for the compiled
SDK or agent. No container/deployment validation is claimed here.

Compile-time coverage (lot L4): CI job `compile-platforms` runs `nim check` of the
façade under the offline profile and executes a portable unit subset
(`test_messages`, `test_config`, `test_basic_memory`, `test_run_result`) on
`ubuntu-latest`, `windows-latest` and `macos-latest`. macOS runners may be ARM64;
when they are, that arch is covered only for this compile/portable subset, not for
full POSIX qualification. JS is not a CI target. Full Linux suites (sudo auth, web
transport, confined runner, MCP stdio, docworkers, process groups) stay
Linux-qualified. Chronos remains excluded: the current probe cannot resolve the
optional dependency; earlier reports also recorded an unrelated effects-checking
failure. Neither is a success proof. See [platform_matrix.md](qa/platform_matrix.md).
