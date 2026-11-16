# Getting started with nimagent

## Prerequisites and verified combination

This is an access-controlled development SDK, not an indexed release. The
verified combination is Linux x86_64, Nim **2.4.0**, Nimble **0.26.2** and GCC
13.3.0. The package requires Nim >= 2.4.0; the distribution's `nim` package may
be older. Install a suitable Nim distribution first and put its `bin` directory
on PATH. Check before continuing:

```bash
nim --version
nimble --version
gcc --version
```

A C compiler and the platform C runtime are needed for native builds. Git and
repository read access are needed for the clone channel. The archive channel
below uses an already authenticated GitHub CLI and Python 3 (3.12.3 tested).
Python is also used by the deterministic test recipes; the compiled agent does
not require Python. No third-party Nim package is required by the default SDK.
HTTPS additionally needs OpenSSL runtime libraries and a CA trust store; on the
tested host these were `libssl.so.3` and `libcrypto.so.3`. Plain HTTP localhost
and the fixture need neither `-d:ssl` nor OpenSSL at execution.

Windows, ARM64, JS and Chronos are **not validated** by this installation recipe.
See [compiled agents](compiled_agents.md) for the actual build boundaries.

## 1. Obtain identifiable sources

Package version **0.2.0** is the manifest version of this development snapshot.
It does not uniquely identify its code: retain the full commit as well. The
`v0.2.1` tag points to older code (manifest 0.2.0) without SDK lots 1 and 2;
there is no published GitHub release. Do not use that tag for these examples.
The official Nimble index had no `nimagent` entry when checked on 2026-11-16;
installation by name is not a working acquisition channel for this snapshot.

Use one of the following two channels, in a new workspace. Both use the same
immutable commit, rather than a moving branch. Repository credentials must
already be configured through your normal Git/GitHub setup. Do not put a token
in a URL, command, source file or `.nimble` file. If you lack read access, ask the
maintainer for the identified ZIP; these commands do not bypass access checks.

### Clone (primary channel)

```bash
mkdir nimagent-evaluation
cd nimagent-evaluation
SDK_REV=383cf59ed52a183d5cfc6269f7be34392a918bf5
git clone --no-checkout https://github.com/ThomasValbret/NimAgentLibrary.git sdk-source
git -C sdk-source checkout --detach "$SDK_REV"
test "$(git -C sdk-source rev-parse HEAD)" = "$SDK_REV"
printf '%s\n' "$SDK_REV" > sdk-source/SOURCE_REVISION
SDK_SOURCE="$PWD/sdk-source"
NIMBLE_ROOT="$PWD/nimble-local"
```

`SOURCE_REVISION` is a receipt created in your source copy, not a change to the
SDK version. Keep the workspace paths for the subsequent commands.

### ZIP without Git metadata (alternative)

In a **different new workspace**, use the same revision:

```bash
mkdir nimagent-zip-evaluation
cd nimagent-zip-evaluation
SDK_REV=383cf59ed52a183d5cfc6269f7be34392a918bf5
gh api "repos/ThomasValbret/NimAgentLibrary/zipball/$SDK_REV" > sdk-source.zip
```

Or receive this ZIP from an authorized maintainer. Verify its embedded full
commit before extraction, then preserve that identity in the extracted folder:

<!-- sdk-archive-extract -->
```bash
python3 - "$SDK_REV" <<'PY'
import pathlib, sys, zipfile
revision = sys.argv[1]
with zipfile.ZipFile("sdk-source.zip") as archive:
    assert archive.comment.decode("ascii") == revision, "ZIP revision does not match"
    root = f"ThomasValbret-NimAgentLibrary-{revision}/"
    assert all(name.startswith(root) for name in archive.namelist()), "Unexpected ZIP layout"
    archive.extractall("archive-source")
source = pathlib.Path("archive-source") / root.rstrip("/")
assert not (source / ".git").exists()
(source / "SOURCE_REVISION").write_text(revision + "\n")
print("Source revision:", revision)
PY
SDK_SOURCE="$PWD/archive-source/ThomasValbret-NimAgentLibrary-$SDK_REV"
NIMBLE_ROOT="$PWD/nimble-local"
```

A maintainer can prepare the same identified format from an authorized clone:
`git archive --format=zip --prefix="ThomasValbret-NimAgentLibrary-$SDK_REV/" -o sdk-source.zip "$SDK_REV"`.
Git writes the full commit into the ZIP comment. A ZIP without a matching full
commit in its metadata cannot be verified by this recipe. Extraction and installation do not
require a `.git` directory.

## 2. Install the local package

Run this in the same shell after either acquisition channel:

```bash
(cd "$SDK_SOURCE" && nimble --nimbleDir:"$NIMBLE_ROOT" -y install)
nimble --nimbleDir:"$NIMBLE_ROOT" path nimagent
```

This installs a **copy** in the isolated Nimble directory; it is not `nimble develop`
or a compiler path to the checkout. Nimble may download its official package
index on first use, even though this SDK is installed locally. That download
is not an SDK download by name or a model call. Check the exit status rather
than interpreting a network failure as an SDK compilation failure.

## 3. Create your own consumer project

```bash
mkdir first-agent
cd first-agent
cp "$SDK_SOURCE/SOURCE_REVISION" SDK_SOURCE_REVISION
```

Create `first_agent.nimble`:

<!-- sdk-consumer-manifest -->
```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.2.0"
```

This exact-version requirement resolves the **already installed local package**
in `NIMBLE_ROOT`. It does not arrange remote access or pin a Git commit by itself.
Keep `SDK_SOURCE_REVISION`, this manifest and the isolated directory together.
Use a fresh `NIMBLE_ROOT` for each source revision; do not mix multiple
development commits all declaring version 0.2.0 in the same directory.
On another machine, install the same source commit locally before building;
do not replace this process with a registry lookup for `nimagent >= 0.2.0`.

Create `agent.nim`:

<!-- sdk-consumer-program -->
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
    echo "Tool result: ", message.content
```

Only the installed `nimagent` package is imported. There is no manual registry,
async wrapper or internal helper.

## 4. Compile before preparing a model

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build --nimcache:build/nimcache-standard
```

This compiles `./agent` without contacting a model. The consumer is outside the
SDK checkout, so it does not inherit the checkout's `config.nims`; no
`--path:src` is needed. Keep using the same `--nimbleDir` when building.
For HTTPS, explicitly enable TLS in the **consumer** build:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:ssl --nimcache:build/nimcache-tls
```

TLS compilation was checked; this is not evidence of a successful remote HTTPS
inference. See [compiled agents](compiled_agents.md) for release/minimal/CLI flags.

## 5. Prepare the local provider, then run

`newAgent()` uses Ollama with model `llama3.2`, at `OLLAMA_HOST` or
`http://localhost:11434`. No API key selects a paid provider automatically, and
there is no hosted fallback. After installing Ollama separately, start its server
in another terminal and download the model:

```bash
ollama serve
```

Then, in the consumer shell:

```bash
ollama pull llama3.2
./agent
```

These model preparation/execution commands are **not validated by the fixture**
and were not run for this delivery. They download and execute a real model;
provider availability, tool support and output depend on that model. If the
local server is unavailable, expect `rsFailed`. To pin the address independently
of `OLLAMA_HOST`, pass `newOllamaProvider(baseUrl = "http://localhost:11434")`
explicitly to `newAgent`.

For a deterministic SDK check with no model, run the existing recipe from the
SDK sources instead:

```bash
(cd "$SDK_SOURCE" && nimble sdk_acceptance)
```

It creates its own consumer, uses a localhost HTTP fixture and inspects a real
Nim tool result `42`. This validates the SDK/tool round trip, **not Ollama** or a
hosted model, and does not execute your default-provider `./agent`.

## 6. Interpret the result and known limits

`runSync` is a blocking helper for a script's top level. Inside an async callback
or an active event loop use `await agent.runResult(...)`. It preserves all five
statuses, including partial output; storage exceptions can still propagate.
`rsCompleted` means a completed final answer, **not success of every tool**.
Inspect the `Role.Tool` messages for action results or refusals.

The integrated terminal confirmation requires `-d:withCli` (or `-d:nimagentCli`).
The CLI asks for real consent; redirected/non-terminal stdin refuses gated tools
without blocking or implicit approval. Without CLI support and without a handler,
gated tools remain refused. Approval requests are not resumable in this delivery.

Durable-budget defects remain a separate required workstream before paid model
campaigns. This installation exercise made zero paid provider calls.

## Advanced options

- [Tools, including `async = true`](tools.md)
- [Provider configuration](provider_setup.md)
- [Compiled agents and verified profiles](compiled_agents.md)
- [Runtime hooks](runtime_hooks.md)
- [Installation evidence](qa/sdk_installation_delivery.md)
