# Documentary workers v1 contract

The optional entrypoint is `nimagent/docworkers`. It is never loaded by
`import nimagent`. There is no pandoc dependency and no reuse of builtin
`echo_tool`. LLM children remain under `nimagent/delegation`.

## Protocol

Workers are host-chosen Nim executables. The host opens stdin/stdout/stderr pipes
and requires an isolated POSIX process group. Messages are single-line NDJSON
UTF-8 frames (`v = 1`).

Host → worker (stdin): `job`, `cancel`, `shutdown`.
Worker → host (stdout): `ready`, `result`, `error`.
Diagnostics stay on stderr and never carry the job result.

Byte ceilings (`maxMessageBytes`, `maxDocBytes`, `maxOutBytes`, `maxStderrBytes`)
are enforced on both sides. Oversized or malformed frames fail explicitly.

## Control and interruption

Child control mirrors bounded-delegation semantics without importing that stack:

| State | Meaning |
|---|---|
| `dwcRunning` | Process launched; work may be in flight |
| `dwcCancellationRequested` | Host sent an advisory cancel; not a stop proof |
| `dwcStoppedConfirmed` | Process exit observed and process group quiet |
| `dwcIndeterminate` | Stop could not be confirmed |

`requestCancellation` is advisory. `awaitStopped` drains pipes, closes stdin,
escalates SIGTERM then SIGKILL within `stopTimeoutMs`, and only then asserts
`dwcStoppedConfirmed`. A cancelled child without a framed result records a
`status=cancelled` placeholder correlated to the outstanding job id. Success
text is never invented.

## Correlation

Each outstanding job id must match the returned `result`/`error` id. The host
keeps the successful child's `DocJobResult` in memory after a sibling interrupt
so the kept text remains readable after the interrupted process is gone.

## Transforms

Bundled workers (`tools/docworkers/md_outline.nim`, `md_stats.nim`) parse
Markdown/text with the Nim stdlib only. Pandoc-backed `doc_reader` from origin
remains `suspendu-deps`.
