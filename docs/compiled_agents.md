# Compiled agents

A native agent does not require a Python or Node runtime. It still needs the
platform C runtime; HTTPS builds also need OpenSSL runtime libraries and a CA
trust store. On the tested Linux x86_64 host, a plain HTTP consumer's `ldd`
output listed libc and its loader. The build used Nim 2.4.0, Nimble 0.26.2 and
GCC 13.3.0.

## Start with an installed package

Follow [Getting started](getting_started.md) to obtain the exact source commit,
install version 0.2.0 locally in `NIMBLE_ROOT`, and create `first_agent.nimble`
and the complete `agent.nim` in your own directory. Source acquisition,
installation, compilation and model execution are separate steps.

The introductory program is a pure `add` tool, `newAgent(tools = [addTool()])`,
`runSync`, explicit `RunResult` handling and inspection of tool messages. It
needs no `Future[T]`, async entry point, registry or custom confirmation handler.
The examples below run **from that consumer directory**, in the same shell as
the guide; none relies on `config.nims` from the SDK checkout.

## Native builds

Development (plain HTTP local provider):

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build
```

Release:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:release
```

For HTTPS, add `-d:ssl` explicitly. The SDK checkout enables it in its own
`config.nims`, but that setting is not inherited by an outside project:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:release -d:ssl
```

Optional profiles:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentMinimal
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:withCli
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentMinimal -d:withCli
```

Minimal removes built-in tools, RAG and skills. A custom pure tool remains
available. The CLI profile makes the built-in terminal confirmation available;
call `discard waitFor agent.runCli()` for CLI flags and the interactive flow.
A non-terminal stdin never grants approval. `runSync` is for the top level of
scripts; keep `await runResult` in async applications. `rsCompleted` does not
certify that every tool action succeeded.

## Check independence from a checkout

The installation acceptance recipe uses **temporary copies only**. It installs
from a clone and from an extracted identified ZIP without `.git`, builds an
outside project, moves the temporary source tree, then forces a fresh build in
a new compiler cache:

```bash
nimble sdk_installation_acceptance
```

Run that command from this packaging checkout. It is not a task supplied by
older SDK revisions. It reuses the existing localhost HTTP fixture and checks
that an actual tool result is `42` after the source move. It does not run Ollama
or a paid model. [The report](qa/sdk_installation_delivery.md) separates local
installation, authenticated remote acquisition, index lookup and model execution.

## Portability and advanced deployment

The validated installation/build combination is **Linux x86_64 with Nim's C
backend**. Windows, ARM64, JS and Chronos have not been validated by this recipe.
Cross-compilation needs a target toolchain and runtime validation; it is not a
verified distribution path here. Container builds are also not validated; pin
source revisions and builder/runtime images before using a deployment recipe.

For application-specific tuning, start from `defaultConfig()` and change only
fields you need. Tracing can be disabled for clean stdout. Durable budgets,
resumable approval and production deployment guarantees are separate workstreams.
