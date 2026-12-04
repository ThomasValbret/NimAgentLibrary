# Live documentary refresh

This opt-in composition shares the existing file watcher and documentary
catalogue. No new role constructor or external vector database.

```nim
import nimagent/context/live_documentary
# Existing host-authorized ingestion with a positive maxSourceBytes.
let live = newLiveDocumentaryStore(ingestion)
agent.attachLiveDocumentary(live)
```

Preparation runs before context collection and uses the active decision ledger
when available. Native event hints or periodic fallback trigger bounded
synchronization. Each projected source also passes a fresh authorized byte hash
check; current metadata and immutable revision must agree. Changed sources
invalidate dependent conclusions and session summaries, deleted sources retain
a durable revalidation notice. Unavailable sources are recorded separately from
revisions in the evidence ledger; a partial traversal does not prove deletion.
Returning availability does not automatically revalidate stale conclusions.

Memory cards already use their own persisted evidence dependencies and revision
reconciliation. Unavailable-but-not-deleted corpus sources are refused by this
live source projection; a separately composed generic memory-card view does not
automatically consult the filesystem. Host code must use live corpus preparation
before presenting those cards. This lot does not claim whole-process filesystem
atomicity, complete scans above bounds, or automatic revalidation by an LLM.
Positive maxSourceBytes and bounded entries are required by the live path.
