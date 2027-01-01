## Read-only local projections. Never replay a command to display its result.
import std/[json, options, strutils]
import ../agent
import ../diagnostics/pricing
import ../runtime/recording_level

proc money(value: float): string =
  value.formatFloat(ffDecimal, 8).strip(leading=false, chars={'0'}).strip(leading=false, chars={'.'}) & " USD"

proc usageText(u: UsageEstimate): string =
  let n = u.priced + u.unpriced
  proc count(value: int64, counter: UsageCounter): string =
    let present = u.counts[counter]
    if present == 0: return "—"
    result = $value
    if present < n: result.add(" (partiel)")
  result = "Entrée  " & count(u.input, ucInput) & "     Sortie  " & count(u.output, ucOutput) &
    "     Total déclaré  " & count(u.total, ucTotal) & "\nCache lu  " & count(u.cache, ucCache) &
    "     Raisonnement  " & count(u.reasoning, ucReasoning) & "\nCoût estimé  " &
    (if u.priced == 0: "indisponible" else: money(u.usd)) &
    "     ·     " & $u.priced & "/" & $n & " appels chiffrés"
  if u.failed > 0: result.add("     ·     " & $u.failed & " échecs hors calcul")

proc telemetryText*(a: Agent, book: PriceBook): string =
  let d = a.journal.computeDiagnostics()
  result = "SESSION    /    " & a.session.sessionId & "\n" &
    "Exécutions  " & $d.totalRuns & "     Terminées  " & $d.completedRuns & "     Échecs  " & $d.failedRuns &
    "     Durée  " & $d.totalDurationMs & " ms\nInférences  " & $d.inferenceCount & "     Durée  " &
    $d.inferenceDurationMs & " ms     Résumés  " & $d.compactionCount & "\nOutils  " & $d.toolCallCount &
    "     Refus  " & $d.deniedToolCount & "     Échecs  " & $d.failedToolCount &
    "     Actions à vérifier  " & $d.indeterminateActionCount & "\n\nJETONS   /   SESSION\n" &
    book.usageEstimate(a.journal).usageText
  for i in countdown(a.journal.events.high, 0):
    let ev = a.journal.events[i]
    if ev.kind == jekRunStarted:
      result.add("\n\nDERNIÈRE EXÉCUTION   /   " & ev.runId & "\n" & book.usageEstimate(a.journal, ev.runId).usageText)
      break
  result.add("\n\nTARIFS TEXTE   /   " & book.date & "   ·   par million de jetons")
  if a.provider != nil:
    let family = a.provider.publicPriceFamily()
    let rate = book.quote(family, a.provider.resolvedModel())
    if family == "allmodels":
      result.add("\nAllModels · Le prix dépend du fournisseur qui répond à chaque appel.")
    elif rate.isSome:
      result.add("\n" & rate.get.source & "     Entrée  " & money(rate.get.input) & "     Sortie  " & money(rate.get.output))
    else: result.add("\nAucun tarif vérifié pour ce modèle.")
  result.add("\nLes tirets indiquent des compteurs absents. Les estimations excluent les frais annexes.")
  if a.recordingLevel == rlAnonymous: return
  result.add("\n\nMODÈLES   /   APPELS RÉCENTS")
  var rows: seq[string]
  for i in countdown(a.journal.events.high, 0):
    let ev = a.journal.events[i]
    let attrs = ev.attributes
    let selected = ev.kind == jekConfigUpdated and attrs{"event"}.getStr == "model.selection.v1"
    if selected and attrs{"phase"}.getStr == "prepared": continue
    if not selected and ev.kind notin {jekInferenceCompleted,jekCompactionCompleted}: continue
    let served = attrs{"servedProvider"}.getStr
    var line = ev.eventId & "     " & attrs{"provider"}.getStr("—") & "  /  " & attrs{"model"}.getStr("—")
    if served.len > 0: line.add("  via  " & served)
    if selected:
      line.add(case attrs{"phase"}.getStr
        of "initial": "     ·     initial"
        of "reopened": "     ·     reprise"
        else: "     ·     changement")
    else:
      line.add("     ·     " & (if attrs{"priceStatus"}.getStr == "estimated":
        money(attrs{"estimatedUsd"}.getFloat) else: "prix inconnu"))
    rows.add(line)
    if rows.len == 40: break
  for i in countdown(rows.high,0): result.add("\n" & rows[i])

proc contextText*(a: Agent): string =
  var manifest = a.lastContextManifest
  if manifest.isNone:
    let history = a.storage.listRecords({srkContextManifest})
    if history.len > 0: manifest = some(manifestFromJson(history[^1].payload))
  if manifest.isNone:
    return "CONTEXTE\n\nLe premier appel affichera ici les éléments retenus et les limites du modèle."
  let m = manifest.get()
  proc names(items: seq[string]): string =
    if items.len == 0: "—" else: items.join(", ")
  result = "DERNIER CONTEXTE   /   " & m.model & "   ·   " & m.manifestId &
    "\nEntrée estimée  " & $m.estimatedPromptTokens & "  /  " & $m.usableInputBudget &
    " jetons disponibles\nFenêtre  " & $m.maxContextTokens & "     Sortie réservée  " & $m.reservedOutputTokens &
    "     Minimum requis  " & $m.indispensableTokens &
    "\n\nCOMPOSITION\nBloc fixe  " & $m.fixedOverheadTokens & " jetons     dont schémas d’outils  " &
    $m.toolsSchemaTokens & "\nMessages retenus  " & $m.selectedMessageIds.len & "     Tours retenus  " &
    $m.selectedTurnIds.len & "     Tours écartés  " & $m.omittedTurnIds.len &
    "\nRésumé  " & (if m.summaryVersion == 0: "aucun" else: "v" & $m.summaryVersion) &
    "     Sources documentaires  " & $m.ragSourceIds.len & "     Artefacts  " & $m.artifactRefs.len &
    "\nRôle  " & m.roleId & "\nSkills  " & names(m.skillNames) & "\nOutils  " & names(m.selectedToolNames) &
    "\nOutils écartés  " & names(m.omittedToolNames) & "\n\nFRAGMENTS   /   " &
    $m.includedFragments.len & " retenus, " & $m.omittedFragments.len & " écartés"
  for f in m.includedFragments:
    result.add("\n+ " & f.contributorId & "   " & $f.estimatedTokens & " jetons   " & f.selectionReason)
  for f in m.omittedFragments:
    result.add("\n− " & f.contributorId & "   " & $f.estimatedTokens & " jetons   " & f.omissionReason)
  if m.budgetFailureCode.len > 0: result.add("\nAdmission refusée · " & m.budgetFailureCode)

proc tracePage*(a: Agent, page: var int, full: bool): tuple[text: string, last: int] =
  let level = a.recordingLevel
  if level == rlAnonymous: return ("Mode anonyme · affichage des traces désactivé.",0)
  var indices: seq[int]
  for i, ev in a.journal.events:
    if level.records(ev.kind): indices.add(i)
  if indices.len == 0: return ("Aucun événement enregistré.",0)
  let mode = if full and level == rlDetailed: demFull else: demMetadata
  result.last = (indices.len - 1) div 5
  page = if page < 0: result.last else: min(page, result.last)
  result.text = (if mode == demFull: "TRACE COMPLÈTE" else: "MÉTADONNÉES") &
    "    /    page " & $(page+1) & " sur " & $(result.last+1) & "    /    " & $indices.len & " événements"
  for i in page*5..<min(indices.len,page*5+5):
    result.text.add("\n\n" & pretty(eventToDiagnosticJson(a.journal.events[indices[i]],mode)))
