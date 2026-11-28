## nimagent - Context Lab: NimRed scenarios (reconstruct the applicable local state)
## ================================================================================
## Synthetic edge observations (`gateway_status.cfg`) arrive late or are revised; arrival order is
## varied independently of validity order. Variants:
##   A  historical arrival-only baseline: the "latest" observation is the last ARRIVAL (`getFragment(revision="")`)
##   B  versioned observations + local rule (`reconstructApplicableEdgeSource`, validity by `OBS_SEQ`)
##   D  B + observed `supersedes` relations (correction notices), persisted and reloaded
## Everything runs through the autonomous No-SQL profile: zero SQL, zero network, zero LLM.

import std/[os, strutils, times]
import nimagent/storage/backend
import nimagent/context/evidence
import nimagent/context/store_contract
import nimagent/context/relations
import ../nimred/nimred_lab
import nimagent/lab/context_lab

type
  ObsSpec* = object
    seqStamp*: int          ## -1 = the observation carries no validity stamp
    linkState*: string
    latencyMs*: int
    lossPct*: int

  CorrectionSpec* = object
    newIdx*: int            ## index (in `observations`) of the correcting observation
    oldIdx*: int            ## index of the superseded observation

  NimRedCase* = object
    name*: string
    observations*: seq[ObsSpec]
    corrections*: seq[CorrectionSpec]
    truthIdx*: int          ## which observation is applicable

const
  NimRedSource = "gateway_status.cfg"
  NimRedFragment = "edge:gateway_status.cfg"
  NimRedScopes = @["telemetry", "perimeter"]

proc obsContent(o: ObsSpec): string =
  "SCOPE=telemetry\nSENSOR_ROLE=primary_gateway\n" &
  "LINK_STATE=" & o.linkState & "\n" &
  "LATENCY_MS=" & $o.latencyMs & "\n" &
  "PACKET_LOSS_PCT=" & $o.lossPct & "\n" &
  (if o.seqStamp >= 0: "OBS_SEQ=" & $o.seqStamp & "\n" else: "")

proc permutations(n: int): seq[seq[int]] =
  ## All arrival orders of n items (n <= 3 here).
  proc rec(prefix: seq[int], rest: seq[int], acc: var seq[seq[int]]) =
    if rest.len == 0:
      acc.add(prefix)
      return
    for i in 0 ..< rest.len:
      var r2 = rest
      r2.delete(i)
      rec(prefix & @[rest[i]], r2, acc)
  var idxs: seq[int] = @[]
  for i in 0 ..< n: idxs.add(i)
  rec(@[], idxs, result)

proc nimRedCases*(): seq[NimRedCase] =
  @[
    # Late observation: an OLDER reading (seq 5, DOWN) arrives after a newer one (seq 7, UP).
    NimRedCase(name: "nimred_late_observation", truthIdx: 1, observations: @[
      ObsSpec(seqStamp: 5, linkState: "DOWN", latencyMs: 90, lossPct: 3),
      ObsSpec(seqStamp: 7, linkState: "UP", latencyMs: 14, lossPct: 0)
    ]),
    # Revision: stamped correction (seq 8) of an earlier reading (seq 6); three arrival orders matter.
    NimRedCase(name: "nimred_stamped_revision", truthIdx: 2, observations: @[
      ObsSpec(seqStamp: 4, linkState: "UP", latencyMs: 12, lossPct: 0),
      ObsSpec(seqStamp: 6, linkState: "UP", latencyMs: 20, lossPct: 0),
      ObsSpec(seqStamp: 8, linkState: "UP", latencyMs: 80, lossPct: 0)
    ]),
    # Stamp-less correction: only an observed correction notice tells which one is applicable.
    NimRedCase(name: "nimred_stampless_correction", truthIdx: 1, observations: @[
      ObsSpec(seqStamp: -1, linkState: "UP", latencyMs: 14, lossPct: 0),
      ObsSpec(seqStamp: -1, linkState: "UP", latencyMs: 75, lossPct: 0)
    ], corrections: @[CorrectionSpec(newIdx: 1, oldIdx: 0)]),
    # Control: a single observation, direct read is enough.
    NimRedCase(name: "nimred_control_single", truthIdx: 0, observations: @[
      ObsSpec(seqStamp: 3, linkState: "UP", latencyMs: 14, lossPct: 0)
    ])
  ]

proc runNimRedCase*(baseDir: string, c: NimRedCase, arrival: seq[int], variant: LabVariant): LabRow =
  let dir = baseDir / (c.name & "_" & arrival.join("") & "_" & $variant)
  createDir(dir)
  let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lab_nimred")
  let ledger = newEvidenceLedger()
  let writer = newCountingStore(backend, "lab_nimred")
  var revOf = newSeq[string](c.observations.len)
  for i in arrival:
    let content = obsContent(c.observations[i])
    revOf[i] = computeEdgeFileRevision(content)
    discard writer.putFragment(
      fragmentId = NimRedFragment, sourceUri = NimRedSource, revision = revOf[i],
      scope = "telemetry", content = content, sourceKind = eskFile,
      sessionId = "lab_nimred", ledger = ledger
    )
  # Observed correction notices (events) -> supersedes links, persisted durably.
  let reg = newLinkRegistry()
  for corr in c.corrections:
    discard reg.addLink(ContextLink(
      fromFragmentId: NimRedFragment, fromRevision: revOf[corr.newIdx],
      toFragmentId: NimRedFragment, toSourceUri: NimRedSource, toRevision: revOf[corr.oldIdx],
      kind: clkSupersedes, origin: "correction_notice:" & $corr.newIdx & "->" & $corr.oldIdx,
      anchor: "correction notice"
    ))
  reg.persistLinkRegistry(backend, "lab_nimred")

  # Restart: rebuild the index and reload relations from durable storage only.
  let t0 = epochTime()
  let store = newCountingStore(backend, "lab_nimred")
  store.rebuildIndex()
  let rebuildMs = (epochTime() - t0) * 1000.0
  let loadedReg = loadLinkRegistry(backend)

  var row = LabRow(
    scenario: c.name & "[arrival=" & arrival.join(",") & "]", variant: $variant, budget: "n/a",
    indexRebuildMs: rebuildMs
  )
  let truthRev = revOf[c.truthIdx]
  let truthHealthy = edgeGatewayHealthy(EdgeObservation(kv: parseEdgeKv(obsContent(c.observations[c.truthIdx]))))
  let t1 = epochTime()
  var appliedRev = ""
  var healthy = false
  var status = "applicable"
  var established: seq[string] = @[]
  case variant
  of lvA:
    let rd = store.getFragment(fragmentId = NimRedFragment, revision = "", allowedScopes = NimRedScopes)
    appliedRev = rd.meta.revision
    healthy = edgeGatewayHealthy(EdgeObservation(kv: parseEdgeKv(rd.content)))
    established = @[NimRedFragment & "@" & appliedRev]
  of lvB, lvD1, lvD2, lvC:
    let src = reconstructApplicableEdgeSource(
      store, NimRedSource, NimRedScopes, @["classified_credentials"],
      # nil now reloads persisted links; use an explicit empty registry
      # to measure the observation-only counterfactual separately from D.
      supersedes = (if variant == lvB: newLinkRegistry() else: loadedReg)
    )
    status = $src.status
    if src.status == essApplicable:
      appliedRev = src.applicable.revision
      healthy = edgeGatewayHealthy(src.applicable)
      established = src.establishedBy
    row.note = src.reason
  row.projectionMs = (epochTime() - t1) * 1000.0
  row.readCalls = store.getCalls + store.searchCalls + store.listCalls
  row.included = established
  let correct = appliedRev == truthRev and healthy == truthHealthy and
    established == @[NimRedFragment & "@" & truthRev]
  if status == "unresolved_order":
    row.verdict = "unresolved_order"
    row.explicitInsufficiency = true
  elif correct:
    row.verdict = "applicable_state_ok"
  else:
    row.verdict = "wrong_state"
  row.verdictOk = correct
  row.proofVisible = correct
  # Variant names as they apply to this local-state profile.
  row.variant =
    case variant
    of lvA: "A_arrival_order_latest"
    of lvB: "B_versioned_obs_local_rule"
    else: "D_plus_supersedes_relations"
  return row

proc runNimRed*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB, lvD1]): seq[LabRow] =
  for c in nimRedCases():
    for arrival in permutations(c.observations.len):
      for v in variants:
        result.add(runNimRedCase(baseDir, c, arrival, v))
