## Capture only pre-inference features from the current ReAct cycle.
import std/json
import ../core/runtime
import ../messages
import ../runtime/journal
import ./catalogue_forecast

proc currentCatalogueQuery*(agent: Agent): CatalogueQuery =
  if agent == nil or agent.session == nil: return
  var read, search: bool
  if agent.journal != nil:
    let first = max(0,agent.journal.events.len-512)
    # Stop at the current run boundary, never learn from a future outcome.
    var boundary = false
    for i in countdown(agent.journal.events.high,first):
      let event = agent.journal.events[i]
      if event.kind in {jekRunStarted,jekRunCompleted,jekRunFailed,jekTaskSuspended}:
        boundary = true
        break
      if event.kind == jekToolCompleted:
        let tool = event.attributes{"toolName"}.getStr
        read = read or tool in ["scopeReadFile","read_context_fragment"]
        search = search or tool in ["scopeDiscover","searchDiscovery","searchRelevantPassages"]
    if first > 0 and not boundary: return
  let phase = if read and search: cpAfterBoth elif read: cpAfterRead
              elif search: cpAfterSearch else: cpInitial
  for i in countdown(agent.session.entries.high,0):
    let msg = agent.session.entries[i].message
    if msg.role == Role.User:
      return catalogueQuery(msg.content,phase)
