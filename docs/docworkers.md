# Documentary mini-executables

Use `import nimagent/docworkers` when the host needs small local text/Markdown
workers over a framed stdin/stdout protocol. This is separate from:

- `nimagent/tools/builtin/echo_tool` (in-process diagnostic tool)
- `nimagent/delegation` (bounded LLM subagents)
- origin `doc_reader` (pandoc — suspended)

```nim
import nimagent/docworkers

let outline = startDocWorker("outline", "build/tools/md_outline")
outline.awaitReady()
outline.submitJob(DocJobRequest(id: "j1", doc: "# Title\n\nBody\n", maxOutBytes: 1024))
let res = outline.awaitResult()
discard outline.awaitStopped()
```

## Interrupt recipe

`runInterruptiblePair` starts two workers, cancels one after a short delay, waits
for confirmed stops, and keeps the other child's result readable. Worker binaries
accept `--delay-ms=N` so cancellation can land before the transform runs.

See [the contract](contracts/docworkers.md) and `tests/test_docworkers.nim`.
