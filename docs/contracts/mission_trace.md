# Mission trace contract

Opt-in: `import nimagent/mission_trace` (never via the façade).

## Guarantees

- Redaction and summary projection for offline mission documents.
- Compare treats security booleans as tri-state (`absent` / `false` / `true`).
- Replay/validate never executes tools or promotes; unknown formats → unverified.
- Journal events embed via `eventToDiagnosticJson` (canonical runtime schema).
- `lab/comparison` consumes `compareMissionTracesJson` (no local JSON diff).
