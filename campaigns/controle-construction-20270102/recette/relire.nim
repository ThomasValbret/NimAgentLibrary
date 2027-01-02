# Lecteur hors ligne sans fournisseur, sans agent ni accès aux outils.
import nimagent
import nimagent/runtime/inference_receipts
import nimagent/mission_trace

let original = newJArray()
var events: seq[JournalEvent]
for line in stdin.lines:
  let item = parseJson(line)
  original.add item
  events.add eventFromJson(item)
assert events.len > 0
let journal = newExecutionJournal(events[0].sessionId)
journal.replayHistoricalRecords(events)
let report = journal.computeDiagnostics()
echo $(%*{"validation": validateJournalEvents(original),
          "receipts": journal.providerAttemptReceipts(),
          "inferences": report.inferenceCount, "tools": report.toolCallCount,
          "indeterminate": report.indeterminateActionCount,
          "input": report.totalUsage.promptTokens, "output": report.totalUsage.completionTokens,
          "react": observeReactJournal(journal.events),
          "metacognition": observeMetacognitionJournal(journal.events)})
