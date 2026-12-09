# Mission trace contract

Opt-in: `import nimagent/mission_trace` (never via the façade).

## Guarantees

- Redaction and summary projection for offline mission documents.
- Compare treats security booleans as tri-state (`absent` / `false` / `true`).
- Replay/validate never executes tools or promotes; unknown formats → unverified.
- Journal events embed via `eventToDiagnosticJson` (canonical runtime schema).
- `lab/comparison` consumes `compareMissionTracesJson` (no local JSON diff).


Diagnostic capture of structured JSON must scrub string values before
serialization (`scrubCaptureNode`). The shared sk-token scanner recognizes
token boundaries and does not flag its own redaction marker or ordinary
task-specific vocabulary. This is a limited pattern scrubber, not a
publication authorization or guarantee of removal of every secret shape.
Retain malformed historical evidence separately; never rewrite it as a valid
receipt.
