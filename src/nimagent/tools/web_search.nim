## Opt-in web discovery and citable acquisition. No provider or network on import.
import std/[json, strutils, uri, unicode]
import ../core/features
import ../runtime/errors
import ./registry
import ./builtin/web
import ../context/[citable_snapshot, store_contract, evidence]

export citable_snapshot

const
  MaxWebQueryBytes* = 1024
  MaxWebCandidates* = 20
  MaxWebExcerptBytes* = 8192

type
  WebSearchCandidate* = object
    url*, title*, excerpt*, source*: string
  WebSearchProc* = proc(query: string, limit: int): Future[seq[WebSearchCandidate]] {.closure.}
  WebSearchBackend* = ref object
    network: bool
    search: WebSearchProc
  WebAcquireProc* = proc(url: string): Future[string] {.closure.}
  WebAcquireBackend* = ref object
    network: bool
    acquire: WebAcquireProc

proc validHttpUrl(url: string): bool =
  if url.len notin 1..4096 or url.contains({'\x00'..' ', '\x7f', '\\'}): return false
  try:
    let u = parseUri(url)
    result = u.scheme in ["http", "https"] and url.startsWith(u.scheme & "://") and
      u.hostname.len > 0 and u.username.len == 0 and u.password.len == 0
  except CatchableError:
    result = false

proc clipUtf8(s: string, bound: int): string =
  if validateUtf8(s) >= 0: raise newException(ValueError, "invalid UTF-8 web content")
  var n = min(s.len, bound)
  if n < s.len:
    while n > 0 and (ord(s[n]) and 0xC0) == 0x80: dec n
  s[0..<n]

proc newNetworkWebSearchBackend*(search: WebSearchProc): WebSearchBackend =
  ## Trusted host callback. Credentials, if needed, are read by that callback
  ## from host environment; never put them in candidate URLs or tool output.
  if search == nil: raise newException(ValueError, "search backend required")
  WebSearchBackend(network: true, search: search)

proc fixtureWebSearchBackend*(query: string,
    candidates: seq[WebSearchCandidate]): WebSearchBackend =
  ## Exact-query deterministic fixture, with no external I/O.
  let saved = @candidates
  WebSearchBackend(network: false,
    search: proc(q: string, limit: int): Future[seq[WebSearchCandidate]] {.async.} =
      if q == query:
        for i in 0..<min(limit, saved.len): result.add(saved[i])
  )

proc searxngWebSearchBackend*(endpoint: string, allowPrivateNetworks = false,
    maxBytes = 262_144, timeoutMs = 15_000, caFile = ""): WebSearchBackend =
  ## Host-selected SearXNG /search endpoint, JSON GET, no secret-bearing URL.
  ## Local instance is explicitly opt-in. The destination is fixed by the host;
  ## model input is URL-encoded and cannot change its authority.
  if not validHttpUrl(endpoint):
    raise newException(ValueError, "invalid search endpoint")
  let u = parseUri(endpoint)
  if u.query.len > 0 or u.anchor.len > 0:
    raise newException(ValueError, "search endpoint must not contain query or fragment")
  let fetch = httpFetchTool(maxBytes = maxBytes, timeoutMs = timeoutMs,
    allowPrivateNetworks = allowPrivateNetworks, caFile = caFile)
  newNetworkWebSearchBackend(proc(q: string, limit: int): Future[seq[WebSearchCandidate]] {.async.} =
    let body = await fetch.action(%*{"url": endpoint & "?format=json&q=" & encodeUrl(q),
      "extractText": false})
    let parsed = parseJson(body)
    if parsed.kind != JObject or not parsed.hasKey("results") or parsed["results"].kind != JArray:
      raise newException(ValueError, "invalid search response")
    for item in parsed["results"]:
      if result.len >= limit: break
      if item.kind != JObject: continue
      result.add(WebSearchCandidate(url: item{"url"}.getStr(),
        title: item{"title"}.getStr(), excerpt: item{"content"}.getStr(),
        source: "searxng:" & item{"engine"}.getStr("search")))
  )

proc searchWeb*(backend: WebSearchBackend, query: string,
    limit = 8): Future[seq[WebSearchCandidate]] {.async.} =
  if backend == nil or backend.search == nil:
    raise newException(ValueError, "search backend required")
  if strutils.strip(query).len == 0 or query.len > MaxWebQueryBytes or
      validateUtf8(query) >= 0 or limit notin 1..MaxWebCandidates:
    raise newException(ValueError, "invalid bounded search query or limit")
  when NimAgentNoNetwork:
    if backend.network: raise newException(ValueError, "network_disabled")
  var candidates: seq[WebSearchCandidate]
  try:
    candidates = await backend.search(query, limit)
  except CatchableError:
    raise newException(ValueError, "web_search_backend_failed")
  for item in candidates:
    if result.len >= limit: break
    if not validHttpUrl(item.url) or validateUtf8(item.url) >= 0: continue
    if strutils.strip(item.source).len == 0: continue
    result.add(WebSearchCandidate(url: item.url, title: clipUtf8(item.title, 512),
      excerpt: clipUtf8(item.excerpt, 1024), source: clipUtf8(item.source, 256)))

proc webSearchTool*(backend: WebSearchBackend): Tool =
  if backend == nil: raise newException(ValueError, "search backend required")
  Tool(name: "webSearch", owner: "web_search",
    description: "Search for candidate web sources. Snippets are unverified discovery hints, not citations. Acquire a source before quoting it.",
    schema: %*{"type":"object", "required":["query"], "additionalProperties":false,
      "properties":{"query":{"type":"string","minLength":1,"maxLength":MaxWebQueryBytes},
        "limit":{"type":"integer","minimum":1,"maximum":MaxWebCandidates}}},
    securityLevel: secStandard,
    permissions: (if backend.network: defaultNetworkReadPermissions()
                  else: {tpSafe, tpNoNetwork, tpReadOnly}),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let candidates = await searchWeb(backend, args{"query"}.getStr(), args{"limit"}.getInt(8))
      var output = newJArray()
      for c in candidates:
        output.add(%*{"url":c.url,"title":c.title,"excerpt":c.excerpt,"source":c.source})
      return $(%*{"candidates":output,"evidence":false}))

proc httpWebAcquireBackend*(maxBytes = 262_144, timeoutMs = 15_000,
    caFile = ""): WebAcquireBackend =
  ## Always uses the existing public-only bounded HTTP reader.
  let fetch = httpFetchTool(maxBytes = maxBytes, timeoutMs = timeoutMs, caFile = caFile)
  WebAcquireBackend(network: true,
    acquire: proc(url: string): Future[string] {.async.} =
      return await fetch.action(%*{"url":url,"extractText":true}))

proc fixedHttpWebAcquireBackend*(sourceUrl:string,maxBytes=262_144,timeoutMs=15_000,
    caFile="",allowLoopbackHttp=false):WebAcquireBackend =
  ## Host-selected exact source, never arbitrary private-network access.
  ## The optional exception is restricted to literal IPv4 loopback HTTP.
  ## Reuses the bounded, non-redirecting HTTP transport.
  if not validHttpUrl(sourceUrl):
    raise newException(ValueError,"Invalid fixed source URL")
  let u=parseUri(sourceUrl)
  if u.anchor.len>0 or u.query.len>0 or
      (allowLoopbackHttp and (u.scheme!="http" or u.hostname!="127.0.0.1")):
    raise newException(ValueError,"Invalid fixed source policy")
  let fetch=httpFetchTool(maxBytes=maxBytes,timeoutMs=timeoutMs,
    allowPrivateNetworks=allowLoopbackHttp,caFile=caFile)
  WebAcquireBackend(network:true,acquire:proc(url:string):Future[string] {.async.} =
    if url!=sourceUrl: raise newException(ValueError,"Source not in fixed acquisition policy")
    return await fetch.action(%*{"url":sourceUrl,"extractText":true}))

proc fixtureWebAcquireBackend*(url, body: string): WebAcquireBackend =
  WebAcquireBackend(network: false,
    acquire: proc(source: string): Future[string] {.async.} =
      if source != url: raise newException(ValueError, "fixture_source_missing")
      return body)

type PreparedWebPassage = object
  body: string
  passage: CitedPassage

proc prepareWebPassage(backend: WebAcquireBackend, store: ContextFragmentStore,
    url: string, clock: SnapshotClockProc, scope: string,
    startLine, maxLines, maxBodyBytes: int): Future[PreparedWebPassage] {.async.} =
  ## Read and validate only. No fragment, catalog or ledger mutation occurs here.
  if backend == nil or backend.acquire == nil or store == nil or clock == nil or
      strutils.strip(scope).len == 0 or not validHttpUrl(url) or
      startLine < 1 or maxLines notin 1..100 or maxBodyBytes notin 1..1_048_576:
    raise newException(ValueError, "invalid snapshot acquisition contract")
  when NimAgentNoNetwork:
    if backend.network: raise newException(ValueError, "network_disabled")
  var body: string
  try:
    body = await backend.acquire(url)
  except StorageError, ToolOutcomeUnknownError, RunCancelledError:
    raise
  except CatchableError:
    raise newException(ValueError, "web_acquisition_failed")
  if body.len > maxBodyBytes or validateUtf8(body) >= 0:
    raise newException(ValueError, "web_body_outside_bound")
  body = body.replace("\r\n", "\n")
  let lines = body.split('\n')
  if startLine > lines.len: raise newException(ValueError, "passage_outside_body")
  let last = min(lines.len, startLine + maxLines - 1)
  let excerpt = strutils.strip(clipUtf8(lines[startLine-1..<last].join("\n"), MaxWebExcerptBytes))
  if excerpt.len == 0: raise newException(ValueError, "empty_acquired_passage")
  return PreparedWebPassage(body: body,
    passage: CitedPassage(excerpt: excerpt, startLine: startLine, endLine: last))

proc persistWebPassage(backend: WebAcquireBackend, store: ContextFragmentStore,
    url: string, clock: SnapshotClockProc, scope: string, prepared: PreparedWebPassage,
    ledger: EvidenceLedger): CitableSnapshot =
  ## Any exception from this boundary stays uncertain or a StorageError.
  registerCitableSnapshot(store, url, prepared.body, clock,
    (if backend.network: "web:httpFetch" else: "web:fixture"), scope,
    prepared.passage, ledger = ledger)

proc acquireWebSnapshot*(backend: WebAcquireBackend, store: ContextFragmentStore,
    url: string, clock: SnapshotClockProc, scope: string,
    startLine = 1, maxLines = 12, ledger: EvidenceLedger = nil,
    maxBodyBytes = 1_048_576): Future[CitableSnapshot] {.async.} =
  ## Trusted host entry; agents use webAcquireTool and normal dispatch.
  let prepared = await prepareWebPassage(backend, store, url, clock, scope,
    startLine, maxLines, maxBodyBytes)
  return persistWebPassage(backend, store, url, clock, scope, prepared, ledger)

proc webAcquireTool*(backend: WebAcquireBackend, store: ContextFragmentStore,
    clock: SnapshotClockProc, scope: string, ledger: EvidenceLedger = nil,
    maxBodyBytes = 1_048_576): Tool =
  if backend == nil or store == nil or clock == nil or strutils.strip(scope).len == 0 or
      maxBodyBytes notin 1..1_048_576:
    raise newException(ValueError, "explicit acquisition backend, store, clock and scope required")
  Tool(name: "webAcquire", owner: "web_search",
    description: "Acquire URL through bounded reader, store a revisioned snapshot and return the exact retained passage. Only this passage supports a citation.",
    schema: %*{"type":"object","required":["url"],"additionalProperties":false,
      "properties":{"url":{"type":"string","minLength":1,"maxLength":4096},
        "startLine":{"type":"integer","minimum":1},
        "maxLines":{"type":"integer","minimum":1,"maximum":100}}},
    securityLevel: secStandard,
    permissions: (if backend.network: {tpNetwork,tpWriteOnly,tpRequiresConfirmation}
                  else: {tpNoNetwork,tpWriteOnly,tpRequiresConfirmation}),
    mandatoryConfirmation: true, requiresResolvedActions: true,
    action: proc(args: JsonNode): Future[string] {.async.} =
      let url = args{"url"}.getStr()
      var prepared: PreparedWebPassage
      try:
        prepared = await prepareWebPassage(backend, store, url, clock, scope,
          args{"startLine"}.getInt(1), args{"maxLines"}.getInt(12), maxBodyBytes)
      except ValueError as err:
        # The only declared write is the local snapshot; it has not started.
        # Do not extend this catch across persistWebPassage.
        raise newException(ToolEffectNotStartedError, err.msg)
      let s = persistWebPassage(backend, store, url, clock, scope, prepared, ledger)
      return $(%*{"source":s.source,"acquiredAtMs":s.acquiredAtMs,"contentSha256":s.contentSha256,
        "revision":s.revision,"fragmentId":s.fragmentId,"provenance":s.provenance,
        "scope":s.scope,"excerpt":s.passage.excerpt,"startLine":s.passage.startLine,
        "endLine":s.passage.endLine}))

proc fixtureWebSearchBackend*(entries: seq[tuple[query: string, candidates: seq[WebSearchCandidate]]]): WebSearchBackend =
  ## Multi-query deterministic fixture; absent queries return an empty result.
  let saved = @entries
  WebSearchBackend(network: false,
    search: proc(q: string, limit: int): Future[seq[WebSearchCandidate]] {.async.} =
      for row in saved:
        if row.query == q:
          for i in 0..<min(limit, row.candidates.len): result.add(row.candidates[i])
          break)

proc fixtureWebAcquireBackend*(entries: seq[tuple[url, body: string]]): WebAcquireBackend =
  let saved = @entries
  WebAcquireBackend(network: false,
    acquire: proc(url: string): Future[string] {.async.} =
      for row in saved:
        if row.url == url: return row.body
      raise newException(ValueError, "fixture_source_missing"))

proc fixtureWebSearchBackend*(search: WebSearchProc): WebSearchBackend =
  ## Host-only deterministic local search fixture, useful for evaluating real
  ## model query variation against a controlled corpus. Callback must not do I/O.
  if search == nil: raise newException(ValueError, "fixture search required")
  WebSearchBackend(network: false, search: search)
