# Architecture

The agent is the composition root; it does not own every external system. One governed dispatch and one runtime serve chat, tools, goals, procedures and optional orchestration.

```mermaid
flowchart TD
  H[Host policy and construction] --> A[Agent runtime]
  A --> C[Context builder and admission]
  C --> P[Provider adapter]
  P --> D[Governed tool dispatch]
  D --> T[Tool or confined executor]
  T --> V[Independent effect observation]
  A --> J[Session and journal]
  C --> J
  D --> J
  V --> J
  J --> R[Recovery and inspection]
  V --> G[Goal or candidate verification]
  G --> U[Explicit host publication]
```

## Boundaries

| Boundary | Invariant |
|---|---|
| Host / model | Model requests and proposals do not create authority |
| Context / storage | Only admitted content enters the prompt; evidence and provenance remain inspectable |
| Dispatch / effect | Validate schema, policy, confirmation and durable intent before a consequential effect |
| Process / outcome | Exit, timeout, cancellation and confirmed termination are different; effects need independent evidence |
| Candidate / destination | Verify exact tree and authorized target; publish explicitly and create-only |
| Recovery / replay | Reopen exact ownership and reconcile unknown actions; never infer completion or replay blindly |
| Orchestration / runtime | Goals, procedures, schedules and delegation reuse shared state and tool dispatch |

[Runtime composition](../runtime_composition.md) · [Context selection](../context_selection.md) · [Explicit execution](../explicit_execution.md) · [Security](../../SECURITY.md) · [Contracts](../contracts/README.md). Historical design decisions A1/A2 are linked in the [archive](../archive/README.md); they are not current architecture specs.

[Local browser console](browser-console.md) · [Control protocol](operator-link.md) · [Independent trace and control channels](remote-composition.md). The optional HTTP server binds to IPv4 loopback. A networked control service and an external telemetry collector remain host responsibilities.

[Operator interface evolution](operator-interface.md): staged implementation plan for TUI, secret broker, evidence-led research and experimental bidirectional remote console. Planned work is not a current SDK contract.
