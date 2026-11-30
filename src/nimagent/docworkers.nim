## Optional documentary mini-executables over a local framed stdin/stdout protocol.
## Never imported by the ordinary `import nimagent` facade.
## Distinct from `nimagent/delegation` (LLM children) and from builtin `echo_tool`.
import ./docworkers/[protocol, transform, host, worker_loop]
export protocol, transform, host, worker_loop
