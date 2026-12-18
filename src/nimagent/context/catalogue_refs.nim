## Compact, attachment-local references to immutable editions of live sources.
## No payload storage, authority grant, history rewriting or source enumeration.
import std/[json, strutils, tables]
import ../utils/provider_send_registry
import ./[evidence, store_contract]

const CatalogueReferencePrefix* = "cat:"
const DefaultCatalogueReferenceLimit* = 8192

type
  CatalogueLocator = object
    fragmentId, sourceUri, revision, scope, dataSubject, contentSha256: string
  ContextCatalogueReferences* = ref object
    source: ContextFragmentStore
    prefix: string
    limit: int
    byIdentity: Table[string, string]
    byHandle: Table[string, CatalogueLocator]
    scopes: seq[string]
  CatalogueReader = ref object of ContextFragmentStore
    refs: ContextCatalogueReferences

proc newContextCatalogueReferences*(source: ContextFragmentStore,
    maxReferences = DefaultCatalogueReferenceLimit): ContextCatalogueReferences =
  ## The supplied store must enforce live authorization and current revisions.
  ## Separate attachments get a fresh 96-bit random namespace, including after
  ## restart. No memory address or raw pointer is exposed. Host operations on
  ## one catalogue are serialized like its discovery/context preparation.
  if source == nil or maxReferences notin 1..65536:
    raise newException(ValueError, "Expected a live reader and bounded reference capacity")
  let nonce = newProviderSendId("cat")[4 .. 27].toLowerAscii
  ContextCatalogueReferences(source: source, prefix: CatalogueReferencePrefix & nonce & ":",
    limit: maxReferences)

proc identity(m: EvidenceFragmentMeta): string =
  if m.fragmentId.len == 0 or m.sourceUri.len == 0 or m.scope.len == 0 or m.scope == "*" or
      m.revision.len == 0 or m.contentSha256.len == 0: return ""
  $(%*[m.fragmentId, m.sourceUri, m.revision, m.scope, m.dataSubject, m.contentSha256])

proc previewReference*(refs: ContextCatalogueReferences, m: EvidenceFragmentMeta): string =
  ## Pure preview, for checking a report row's byte budget before issuing it.
  ## Only a committed reference is resolvable. Never evict or recycle an ID.
  if refs == nil: return ""
  let key = identity(m)
  if key.len == 0: return ""
  if refs.byIdentity.hasKey(key): return refs.byIdentity[key]
  if refs.byHandle.len >= refs.limit: return ""
  refs.prefix & $(refs.byHandle.len + 1)

proc issueReference*(refs: ContextCatalogueReferences, m: EvidenceFragmentMeta): string =
  ## The trusted host supplies already-authorized metadata, not model arguments.
  ## A handle identifies the entire fragment edition; lines remain absolute.
  result = refs.previewReference(m)
  if result.len == 0: return
  let key = identity(m)
  if refs.byHandle.hasKey(result):
    if refs.byIdentity.getOrDefault(key) != result: return ""
    return
  refs.byIdentity[key] = result
  refs.byHandle[result] = CatalogueLocator(fragmentId: m.fragmentId,
    sourceUri: m.sourceUri, revision: m.revision, scope: m.scope,
    dataSubject: m.dataSubject, contentSha256: m.contentSha256)
  if m.scope notin refs.scopes: refs.scopes.add(m.scope)

proc handlesCatalogueReference*(refs: ContextCatalogueReferences, id: string): bool =
  ## Route even an unknown ordinal in this namespace to a fail-closed read.
  refs != nil and id.startsWith(refs.prefix)

proc catalogueScopes*(refs: ContextCatalogueReferences): seq[string] =
  if refs != nil:
    for scope in refs.scopes: result.add(scope)

proc catalogueReader*(refs: ContextCatalogueReferences): ContextFragmentStore =
  if refs == nil: raise newException(ValueError, "Expected a reference catalogue")
  CatalogueReader(refs: refs)

method getFragment(store: CatalogueReader, fragmentId: string, revision = "",
    allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
    startLine = 1, maxLines = 0, maxBytes = 0): FragmentReadResult =
  let refs = store.refs
  if not refs.byHandle.hasKey(fragmentId): return FragmentReadResult(status: frsNotFound)
  let locator = refs.byHandle[fragmentId]
  if not isScopeAllowed(locator.scope, allowedScopes):
    return FragmentReadResult(status: frsForbiddenScope)
  if isDataSubjectForbidden(locator.dataSubject, forbiddenDataSubjects):
    return FragmentReadResult(status: frsForbiddenDataSubject)
  if revision.len > 0 and revision != locator.revision:
    return FragmentReadResult(status: frsRevisionMismatch)
  # Fix scope and revision even when the caller omits revision or allows "*".
  # The underlying live reader is still the sole authority for the actual read.
  let live = refs.source.getFragment(locator.fragmentId, locator.revision, @[locator.scope],
    forbiddenDataSubjects, startLine, maxLines, maxBytes)
  if live.status != frsOk: return FragmentReadResult(status: live.status)
  if live.meta.scope != locator.scope or live.meta.dataSubject != locator.dataSubject or
      live.meta.fragmentId != locator.fragmentId or live.meta.sourceUri != locator.sourceUri:
    return FragmentReadResult(status: frsNotFound)
  if live.meta.revision != locator.revision or live.meta.contentSha256 != locator.contentSha256:
    return FragmentReadResult(status: frsRevisionMismatch)
  return live
