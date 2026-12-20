## One host attachment owns one bounded snapshot. Callers recheck admission and
## read current bytes before reuse; removing or changing a source drops the batch.
import std/[monotimes, times]
import ./[selection, store_contract, task_assembler]

type
  PreparedSource* = object
    uri*, text*: string
  PreparedSources* = object
    snapshot: seq[PreparedSource]
    scope: string
    batch: FragmentContribution

proc prepareSources*(cache: var PreparedSources, scope: string, sources: seq[PreparedSource]): FragmentContribution =
  let start = getMonoTime()
  let hit = cache.batch.store != nil and scope == cache.scope and sources == cache.snapshot
  if not hit:
    let store = newAutonomousContextStore()
    var batch = FragmentContribution(store: store, allowedScopes: @[scope])
    for source in sources:
      let m = store.putContextSource(source.uri, source.text, scope = scope)
      batch.pins.add(PinnedFragmentRequest(fragmentId: m.fragmentId, revision: m.revision,
        startLine: 1, maxLines: m.range.endLine, exactRange: true, reason: "Applicable " & scope))
    cache = PreparedSources(snapshot: sources, scope: scope, batch: batch)
  result = cache.batch
  result.preparation = if hit: "reused" else: "prepared"
  result.preparationUs = (getMonoTime()-start).inMicroseconds

proc prepareCatalogueSource*(cache: var PreparedSources, scope: string,
    source: PreparedSource, rows: seq[CatalogueNavigationRow] = @[]): FragmentContribution =
  ## Same live preparation snapshot, but explicit optional navigation semantics.
  ## The assembler admits a complete report or omits it; never promotes it to system.
  result = cache.prepareSources(scope, @[source])
  result.catalogue = true
  result.catalogueRows = rows
