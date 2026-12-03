# Mission trace (offline)

> **Language.** This is the English translation. The French text in [`mission_trace.fr.md`](mission_trace.fr.md) is the reference if the two diverge.

Import opt-in: `import nimagent/mission_trace`.

Helpers recovered from the heritage assistant, without depending on the daemon:

- `redactTrace` / `redactTraceNode` / `projectMissionTraceSummary`
- `compareMissionTracesJson` — security booleans in three-state (`absent` / `false` / `true`)
- `replayMissionTraceJson` / `validateJournalEventNode` — never execute a tool

An unrecognized JSON document (neither a mission-trace nor a known journal event) produces the decision `trdUnverified` / `"unverified"`, never a silent success.

The existing operational journal (`ExecutionJournal`, `nimagent/runtime/trace`) remains the ordinary path for agent runs; this namespace serves offline validation and comparison of mission documents. Embedded events go through `eventToDiagnosticJson` / `journalEventsToDiagnosticArray` (canonical schema); `lab/comparison` consumes `compareMissionTracesJson` without a local JSON diff.
