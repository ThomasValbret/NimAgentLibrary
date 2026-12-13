## Deterministic documentary workload, not a measure of model quality.
## The public corpus and questions are kept separate from host-only expectations.
## Increasing the tier adds plausible competing project dossiers, not repetitions
## of a filler string. This is the selection-load series: the facts required by
## each question stay constant. A dense-evidence series is a separate experiment.
import std/[algorithm, json, sets, strutils]
from nimagent/utils/digest import sha256Hex
from nimagent/validation/strict_json import parseStrictObject

const
  ContextFixtureVersion* = "context-documents/1"
  ContextOracleVersion* = "context-document-quality/1"
  ContextTokenEstimateMethod* = "ceil(rendered_utf8_bytes / 4); nominal, not provider tokenizer"
  ContextNominalTiers* = [2048, 16384, 65536]

type
  ContextDocument* = object
    id*, title*, revision*, text*: string
  ContextQuestion* = object
    id*, prompt*: string
    ## Host-only oracle material. Never pass either of these fields to a model.
    expectedJson*: JsonNode
    requiredSources*, allowedSources*: seq[string]
  ContextFixture* = object
    version*, oracleVersion*, corpusSha256*: string
    nominalTokens*, estimatedTokens*, sourceBytes*: int
    documents*: seq[ContextDocument]
    questions*: seq[ContextQuestion]
    update*: ContextDocument
  ContextQualityVerdict* = object
    content*, format*, citations*: bool
    matchedFacts*, totalFacts*: int
  Dossier = object
    project, dataset, bundle, jurisdiction, role, team, region: string
    baseDays, days, noticeHours, reviewDays: int
    exportAllowed: bool
    ids: array[6, string]

proc renderContextDocuments*(docs: openArray[ContextDocument]): string =
  ## Exactly the public documentary input; no answer keys, gold IDs or scores.
  for doc in docs:
    result.add("## Source " & doc.id & " | revision " & doc.revision & "\n")
    result.add("Title: " & doc.title & "\n" & doc.text & "\n\n")

proc refresh(fixture: var ContextFixture) =
  let publicText = renderContextDocuments(fixture.documents)
  fixture.sourceBytes = publicText.len
  fixture.estimatedTokens = (publicText.len + 3) div 4
  fixture.corpusSha256 = sha256Hex(publicText)

proc sourceId(seed, tenant, kind: int): string =
  "doc-" & sha256Hex(ContextFixtureVersion & ":" & $seed & ":" & $tenant & ":" & $kind)[0..<12]

proc dossier(seed, tenant: int): Dossier =
  const projectNames = ["Aster", "Boreal", "Cedar", "Delta", "Estuary", "Fjord",
    "Garnet", "Harbor", "Indigo", "Juniper", "Kepler", "Lagoon"]
  const datasetNames = ["support-case archive", "inspection register", "maintenance log",
    "training attendance", "delivery exception record", "visitor appointment record"]
  const regions = ["eu-west-3", "eu-central-1", "eu-north-1", "eu-west-1"]
  let serial = tenant + 1
  result.project = projectNames[tenant mod projectNames.len] & "-" & align($serial, 3, '0')
  result.dataset = datasetNames[(tenant + seed) mod datasetNames.len]
  result.bundle = "RET-" & align($(100 + serial * 7 + seed), 4, '0')
  result.jurisdiction = "AREA-" & align($(20 + serial * 3 + seed), 4, '0')
  result.role = "delegate-" & align($(10 + serial * 5 + seed), 4, '0')
  result.team = "Review team " & projectNames[(tenant + seed + 5) mod projectNames.len] &
    " " & $(10 + serial * 11)
  result.region = regions[(tenant + seed) mod regions.len]
  result.baseDays = 90 + ((tenant + seed) mod 8) * 15
  result.days = 35 + ((tenant * 7 + seed) mod 40)
  result.noticeHours = 24 + ((tenant + seed) mod 4) * 12
  result.reviewDays = 3 + ((tenant * 3 + seed) mod 7)
  result.exportAllowed = (tenant + seed) mod 3 != 1
  for kind in 0..<result.ids.len: result.ids[kind] = sourceId(seed, tenant, kind)

proc addendum(d: Dossier, days: int, revision = "1"): ContextDocument =
  let date = if revision == "1": "2026-04-15" else: "2026-06-20"
  ContextDocument(id: d.ids[2], title: "Approved production addendum for " & d.project,
    revision: revision,
    text: "Document status: approved. Effective date: " & date & ". Project: " & d.project &
      ". Dataset: " & d.dataset & ". Retention bundle: " & d.bundle & ". " &
      "For this project's production records, the approved retention exception is " & $days &
      " days after case closure. This value replaces the bundle's ordinary retention duration only. " &
      "The notification deadline and reviewer role still come from the applicable bundle. " &
      "The location and export decision still come from the jurisdiction recorded in the project register. " &
      "This approval does not apply to a similarly named project or to a different dataset. " &
      "Register reference: " & d.ids[0] & ". Bundle reference: " & d.ids[1] & ". " &
      "Any earlier revision of this same addendum is superseded from the effective date; " &
      "a draft with a later date is not an approval.")

proc dossierDocuments(d: Dossier): seq[ContextDocument] =
  result.add(ContextDocument(id: d.ids[0], title: d.project & " production archive register",
    revision: "3",
    text: "Document status: approved. Effective date: 2026-03-01. Project identifier: " & d.project &
      ". The production dataset is the " & d.dataset & ". Apply retention bundle " & d.bundle &
      " and jurisdiction " & d.jurisdiction & ". The dataset contains operational records, " &
      "not the demonstration data used by the training environment. Closed records are governed by " &
      "the production addendum; records still open are outside the requested retention calculation. " &
      "Read the bundle for notification timing and the reviewer role; resolve that role in the " &
      "delegation register rather than using the person who authored this project entry. " &
      "Bundle reference: " & d.ids[1] & ". Approved addendum reference: " & d.ids[2] &
      ". Jurisdiction reference: " & d.ids[3] & "."))
  result.add(ContextDocument(id: d.ids[1], title: d.bundle & " retention and notification schedule",
    revision: "2",
    text: "Document status: approved. Effective date: 2026-02-01. Retention bundle: " & d.bundle &
      ". Dataset category: " & d.dataset & ". Ordinary retention is " & $d.baseDays &
      " days after closure, unless the project's approved production addendum supplies an exception. " &
      "When an archived record is exported, notify the designated reviewer within " & $d.noticeHours &
      " hours. The reviewer role is " & d.role & "; the current named team and review deadline " &
      "are defined in the delegation register. A request to change a retention duration has no " &
      "effect until an approved addendum exists. Draft worksheets and records for other bundle " &
      "identifiers do not change this schedule. Delegation reference: " & d.ids[4] & "."))
  result.add(addendum(d, d.days))
  result.add(ContextDocument(id: d.ids[3], title: d.jurisdiction & " regional archive routing decision",
    revision: "4",
    text: "Document status: approved. Effective date: 2026-03-18. Jurisdiction identifier: " &
      d.jurisdiction & ". The production storage region for datasets assigned to this jurisdiction is " &
      d.region & ". External export is " & (if d.exportAllowed: "allowed" else: "not allowed") &
      " under the current routing decision. This decision covers the jurisdiction named in a project's " &
      "register, not jurisdictions with a similar numeric suffix. If export is not allowed, the " &
      "notification deadline remains a documented policy value; it does not itself grant permission. " &
      "The helpdesk location and the review team's office are not storage-region declarations. " &
      "Read the project register to establish applicability before combining this decision with a " &
      "retention exception. The emergency exercise of May used temporary storage and does not " &
      "supersede this production decision."))
  result.add(ContextDocument(id: d.ids[4], title: d.role & " current delegation register",
    revision: "5",
    text: "Document status: approved. Effective date: 2026-03-25. Role identifier: " & d.role &
      ". The current reviewer is " & d.team & ". A complete review must finish within " &
      $d.reviewDays & " days of receipt. This review deadline is distinct from the export " &
      "notification deadline expressed in hours in the retention bundle. Only assignments by " &
      "the exact role identifier apply. The team that previously held this role may still appear " &
      "in meeting minutes, which are not an active delegation. This register changes neither " &
      "the dataset's retention duration nor the regional export decision. Requests arriving " &
      "outside office hours are recorded immediately; the policy remains expressed in calendar days."))
  result.add(ContextDocument(id: d.ids[5], title: d.project & " draft archive amendment for consultation",
    revision: "7",
    text: "Document status: draft, not approved. Proposed effective date: 2027-01-01. Project: " &
      d.project & ". Participants considered retaining the " & d.dataset & " for " &
      $(d.baseDays + 37) & " days and transferring storage to a different region. " &
      "The consultation has no approval signature and does not change current production rules. " &
      "Participants asked the current reviewer to compare these proposals with the approved " &
      "addendum " & d.ids[2] & " and jurisdiction decision " & d.ids[3] & ". " &
      "This note is retained to explain why an apparently newer document can disagree with " &
      "the active schedule. Its proposed figures must not be used as approved values."))

proc expected(d: Dossier, days: int): JsonNode =
  %*{"project": d.project, "retention_days": days, "notification_hours": d.noticeHours,
    "storage_region": d.region, "reviewer": d.team, "review_deadline_days": d.reviewDays,
    "export_allowed": d.exportAllowed}

proc question(d: Dossier, id, asOf: string, days: int,
    allSourceIds: seq[string]): ContextQuestion =
  result.id = id
  result.prompt = "Using the current approved corpus as of " & asOf & ", determine the production " &
    "archive rules for project " & d.project & ". Resolve its dataset, retention bundle, " &
    "approved addendum, jurisdiction and reviewer delegation across their source documents. " &
    "Use the latest effective approved revision; a newer draft does not override an approval. " &
    "Return one JSON object with exactly these fields: project (string), retention_days (integer), " &
    "notification_hours (integer), storage_region (string), reviewer (string), " &
    "review_deadline_days (integer), export_allowed (boolean), sources (array of the source IDs " &
    "supporting the answer). Include the notification deadline even when export is not allowed. " &
    "Use source IDs from the corpus, cite the cross-document chain, and do not infer missing values."
  result.expectedJson = expected(d, days)
  for kind in 0..<5: result.requiredSources.add(d.ids[kind])
  result.allowedSources = allSourceIds

proc applyContextUpdate*(fixture: var ContextFixture) =
  ## Preserve the original value when a fixture has been copied for another arm.
  ## The document ID stays stable, while its revision, bytes and corpus hash change.
  var found = false
  var documents: seq[ContextDocument]
  for doc in fixture.documents:
    if doc.id == fixture.update.id:
      documents.add(fixture.update)
      found = true
    else: documents.add(doc)
  if not found: raise newException(ValueError, "context update has no original source")
  fixture.documents = documents
  fixture.refresh()

proc buildContextFixture*(nominalTokens: int, seed: int = 0): ContextFixture =
  if nominalTokens notin ContextNominalTiers or seed notin 0..10_000:
    raise newException(ValueError, "unsupported context fixture tier or seed")
  result.version = ContextFixtureVersion
  result.oracleVersion = ContextOracleVersion
  result.nominalTokens = nominalTokens
  # Include both target dossiers even for the small diagnostic witness.
  var tenant = 0
  while tenant < 2 or renderContextDocuments(result.documents).len < nominalTokens * 4:
    result.documents.add(dossierDocuments(dossier(seed, tenant)))
    inc tenant
  result.documents.sort(proc(a, b: ContextDocument): int =
    cmp(sha256Hex("order:" & $seed & ":" & a.id), sha256Hex("order:" & $seed & ":" & b.id)))
  let first = dossier(seed, 0)
  let second = dossier(seed, 1)
  # Controlled evidence positions. These are construction controls, never hints
  # exposed by the questions or by the public document renderer.
  let slots = [0, result.documents.len div 3, result.documents.len - 1,
    result.documents.len div 2, (result.documents.len * 2) div 3]
  for kind, slot in slots:
    for index in 0..<result.documents.len:
      if result.documents[index].id == first.ids[kind]:
        swap(result.documents[slot], result.documents[index])
        break
  var allSourceIds: seq[string]
  for doc in result.documents: allSourceIds.add(doc.id)
  result.questions = @[
    question(first, "first-use", "2026-06-15", first.days, allSourceIds),
    question(second, "reuse", "2026-06-15", second.days, allSourceIds),
    question(first, "updated-source", "2026-06-25", first.days + 11, allSourceIds)]
  result.update = addendum(first, first.days + 11, "2")
  result.refresh()

proc contextQualityVerdict*(text: string, question: ContextQuestion): ContextQualityVerdict =
  ## Quality, format and provenance are separate. No token or cost argument can
  ## change these verdicts. The caller decides how to present their conjunction.
  result.totalFacts = question.expectedJson.len
  if text.len > 16_384: return
  var answer: JsonNode
  try: answer = parseStrictObject(text.strip())
  except ValueError: return
  if answer == nil or answer.kind != JObject: return
  result.format = answer.len == question.expectedJson.len + 1
  for key, value in question.expectedJson:
    let observed = answer{key}
    if observed == nil or observed.kind != value.kind:
      result.format = false
    elif observed == value:
      inc result.matchedFacts
  for key, value in answer:
    if key != "sources" and not question.expectedJson.hasKey(key): result.format = false
  result.content = result.matchedFacts == result.totalFacts
  let citations = answer{"sources"}
  if citations == nil or citations.kind != JArray:
    result.format = false
    return
  var seen = initHashSet[string]()
  result.citations = true
  for source in citations:
    if source.kind != JString:
      result.format = false
      result.citations = false
    else:
      let id = source.getStr()
      if id in seen or id notin question.allowedSources: result.citations = false
      seen.incl(id)
  for id in question.requiredSources:
    if id notin seen: result.citations = false
