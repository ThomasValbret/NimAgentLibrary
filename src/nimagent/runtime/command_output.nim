## Ephemeral process progress for a host observer. The tool receipt owns durable output.
type
  ProcessStream* = enum psStdout, psStderr
  ProcessOutputObserver* = proc(stream: ProcessStream, chunk: string) {.closure.}
