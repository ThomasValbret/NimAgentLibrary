# Parallel development: rules and missions

> **Language.** This is the English translation. The French text in [`parallel_development.fr.md`](parallel_development.fr.md) is the reference if the two diverge.


The operational state of assignments, contracts, overlaps, and deliveries has a
single source: [issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
Only the coordinator edits its body. Checkouts keep the proofs, not
a second synchronized registry. No orchestration service is added to the SDK.
Also read [the capabilities map](sdk_capabilities.md) before rebuilding an
existing building block. Code Zero designates the SDK’s coding-agent bricks.

## First wave: scopes and contracts

Frozen common base: `bf22665ece77d7149dbe61df959a6024bf6b26f3` (PR #11,
successful main CI). The five missions were actually launched. Shared
integrations are merged separately by the coordinator; each received dependency is
recorded in #10 before it is used. Author branches are not
rewritten while they work.

| Lot / user value | Reused assets | Delivered checklist | Author paths | Contracts / dependencies | Acceptance and follow-up |
|---|---|---|---|---|---|
| F1 work tools | mandate, workspace, patch_guard, runner/process, dispatch, journal and session artefacts | [x] bounded read/search ; [x] CAS edit ; [x] approved argv/cwd/timeout ; [x] stdout/stderr/status/artefact | `src/nimagent/worktools.nim`, `src/nimagent/tools/work_tools.nim`, `tests/test_work_tools.nim`, `examples/example_work_tools.nim`, `docs/work_tools.md` | extraction of guards and bounded capture: coordinator ; opt-in interface, no re-export in the facade | consumer installed, stale edit has no effect, non-zero/timeout/limit distinguished, artefacts re-read after resume ; detail in receipt Q |
| F2 relevant context | versioned store, passages/selectors, manifest, ledger, existing assembler ; lab kept separate | [x] short helpers ; [x] generic agent binding ; [x] budget and omissions ; [x] renewed revision and immutable snapshot | `src/nimagent/context.nim`, `context/{selection,agent_binding}.nim`, `tests/test_context_selection_api.nim`, `examples/example_targeted_context.nim`, `docs/targeted_context_recipe.md` | callbacks/schemas/budget/history and shared exports: coordinator ; no vector store | late proof, source modified on next call, documented counter, previous turn optionally discardable ; no automatic watcher |
| F3 simple procedures | Procedure, TaskState, conditions, policies, existing budgets/checkpoints and reconciliation | [x] short public example ; [x] contradiction changes the sequel ; [x] resume without repeated confirmed effect ; [x] indeterminate stays open | `examples/example_procedure_resume.nim`, `tests/test_simple_procedures.nim`, `docs/procedure_recipe.md` | no new API nor DSL/runtime | example and five contracts installed ; model decision simulated, real process stop |
| Q consumer recipe | isolated install, relocated source, existing profiles and recipes | [x] short first agent ; [x] public imports ; [x] F1/F2/F3 composition ; [x] transitive measures | `tests/wave1_acceptance.py`, `tests/consumers/wave1/`, `docs/qa/wave1_consumer*` | no `src/` allowed ; depends only on delivered candidates | seven programs × two profiles, fixtures, no paid model call |
| H heritage | prior recovery inventories and restorations | [x] gap comparison ; [x] definitive archives restored ; [x] receipts by fingerprint ; [x] limited removal of five verified clones | `docs/qa/heritage_wave1*`, private archive outside build | no writes into active worktrees ; proposal to the integrator if useful code | 150 closed sources ; four unfound sources remain explicitly uncovered |

Exact limits and new proofs are in
[the delivery receipt](qa/wave1_delivery.md), [Q](qa/wave1_consumer.md) and
[H](qa/heritage_wave1.md). No closed lot is reopened without a newly reproduced defect.

## Reproducible assignment and isolation

| Mission | Branch created | Worktree created | Private resources |
|---|---|---|---|
| Integrator | `wave1/integration` | `/tmp/nimagent-wave1-20261117/I` | `build/I/` |
| F1 | `wave1/work-tools` | `/tmp/nimagent-wave1-20261117/F1` | `build/F1/` |
| F2 | `wave1/context` | `/tmp/nimagent-wave1-20261117/F2` | `build/F2/` |
| F3 | `wave1/procedures` | `/tmp/nimagent-wave1-20261117/F3` | `build/F3/` |
| Q | `wave1/consumer` | `/tmp/nimagent-wave1-20261117/Q` | `build/Q/` |
| H | `wave1/heritage` | `/tmp/nimagent-wave1-20261117/H` | `build/H/` |

Each mission owns its Nim cache, Nimble directory, sessions, databases, Git
fixtures, ephemeral ports, and outputs inside its worktree. `TMPDIR` is outside the checkout,
for example `/tmp/nimagent-wave1-runtime-F1-20261117`, so the recipe truly proves
an external consumer. Explicitly put Nim >= 2.4.0 on PATH.
Never share a mutable compiler cache or runtime session.

The coordinator reserves `src/nimagent.nim`, `nimagent.nimble`, CI, `config.nims`,
AGENTS/README, this map and shared documents, types/runtime under `core/`,
storage contracts, `memory/session.nim`, `context/{builder,task_assembler,
evidence,store_contract}.nim`, dispatch and shared Code Zero primitives.
Before any shared-interface change, the author requests in #10 the
expected signature, compatibility, and migration; the coordinator decides
then writes or assigns explicitly. No mass export to hide a dependency.

For a new mission, the coordinator checks HEAD, Git state, and occupancy,
freezes a full validated SHA in #10, then creates a clean branch and worktree:

```bash
git worktree add -b parallel/mission /tmp/nimagent-parallel/mission "$SHA"
```

It transmits before the first write: objective/acceptance, SHA, branch/worktree,
allowed paths, consumed contracts, reserved shared files, and isolated
resources. A dependency only suspends the part that uses it.

## Integration and review

F1/F2/F3 progressed simultaneously. With four seats actually available,
coordinator included, Q started as soon as the first freed and H at the next.
The F1/F2/F3 ranking sets arbitration priority. Shared integrations and
ready lots enter integration without waiting for all archives.

Each delivery provides a full SHA, user summary, origin/dependencies,
modified paths, commands/version/results, limits, and PR link. Distinct review
for this wave: Q rereads F1/F3 ; F3 rereads F2 and its integrations ; H rereads Q ;
the coordinator rereads H and its restorations before authorized removals. CI
and self-review do not replace this review. The coordinator checks
overlaps, runs combined controls, then merges by PR under the
protections, without force or modifying an active author’s resources.

## Second wave: contracts, scopes, and acceptance

Frozen common base: `10deff20f0ca3215676f31a629aa7d71c932da92` ; the distinct CI
of main44122397520 was verified successful. The four missions were actually
launched: M/X/D simultaneously, then Q (reused session) when a seat
freed, coordinator included in the four slots. Wave 1 archives and the
150 closed sources remain protected ; no search without a new lead
nor branch/worktree cleanup was started.

| Lot / value | Consumed assets | Delivered checklist | Author paths | Contracts and acceptance |
|---|---|---|---|---|
| M keep/correct an asset | FileStorageBackend/lock, catalogue/fragments, ledger and F2 context ; composable specialized experience | [x] CRUD/CAS ; [x] explicit grants ; [x] removal ; [x] direct/transitive invalidation ; [x] history | `src/nimagent/memory.nim`, `memory/editable.nim`, `tests/test_editable_memory.nim`, dedicated example/guide/contract | five cases in two profiles ; other process/session, two writers, independent preserved, fresh context/old snapshot |
| X connect local tools | ToolRegistry/dispatch, policies/mandate, artefacts and journal ; group liveness extracted from the existing helper | [x] MCP2025-06-18 stdio ; [x] init/list/call ; [x] bounds/close ; [x] unknown without retry | `src/nimagent/mcp.nim`, `mcp/client.nim`, `tests/test_mcp_client.nim`, `tests/fixtures/mcp/`, example/guide/contract | seven cases grouped in two profiles, malformed responses without crash, effect before rupture indeterminate, independent versioned interop |
| D delegate a verification | Agent/runResult, F2 context, Session/storage/journal and ProviderSendRegistry | [x] one level/two children ; [x] intersected authority ; [x] preallocated budgets ; [x] request vs confirmed stop ; [x] resume without relaunch | `src/nimagent/delegation.nim`, `delegation/bounded.nim`, `tests/test_bounded_delegation.nim`, example/guide/contract | six cases in two profiles, concurrency and real crashes, durable parent/child ceilings, no shared writable workspace |
| Q consumer path | isolated install/relocated source, existing recipes, all public APIs | [x] first agent ; [x] isolated extensions ; [x] measured dependencies ; [x] file41→42 through MCP then memory ; [x] resume | `tests/wave2_acceptance.py`, `tests/consumers/wave2/`, `docs/qa/wave2_consumer*` | twenty installed runs ; fixture decision, real local effects ; no `src/` modified by Q |

Precise signatures and refusals are in `docs/contracts/{editable_memory,mcp,
delegation}.md`. These wave 2 contracts replace earlier framings that
still only proposed a study. New capabilities are opt-in via
`nimagent/memory`, `nimagent/mcp`, `nimagent/delegation` ; the facade stays simple.
Guarantees are those of the [installed proofs](qa/wave2_consumer.md), not a
qualification of real reasoning.

| Mission | Branch created | Worktree created | Own resources |
|---|---|---|---|
| Integrator | `wave2/integration` | `/tmp/nimagent-wave2-20261117/I` | `build/I/` |
| M | `wave2/memory` | `/tmp/nimagent-wave2-20261117/M` | `build/M/` |
| X | `wave2/mcp` | `/tmp/nimagent-wave2-20261117/X` | `build/X/` |
| D | `wave2/delegation` | `/tmp/nimagent-wave2-20261117/D` | `build/D/` |
| Q | `wave2/consumer` | `/tmp/nimagent-wave2-20261117/Q` | `build/Q/` |

External TMPDIRs `/tmp/nimagent-wave2-runtime-<ID>-20261117`, separate caches/Nimble/sessions,
npm prefixes and outputs. Reviews use their own caches and
modify no tracked author file. Distinct review: Q→M/D, M→X and the
shared integrations, D→Q. A reproduced defect blocks only the affected
candidate ; M and D were integrated into the common checkout without waiting for the X fix.

The integrator wrote the only shared evolutions requested before code:
atomic reservation of a batch of identifiers in the existing registry,
`Agent`/backend sharing the tool-start ceiling, cancellation guard
before inference/effect, indeterminate tool error kept in the journal and
results, then preservation of counters actually received. No second free
pool, backend, runtime, or message bus. Facade, types,
Nimble, and CI changes remain reserved to the integrator for upcoming missions.

CI installs the independent locked npm fixture in RUNNER_TEMP with
Node22.21.1 ; these are server development/runtime
dependencies, never mandatory dependencies of the Nim package. Interop is enabled
explicitly ; a fixture alone is not presented as that interop.
Fusion, CI, and final SHA details remain in #10 and
[the wave 2 receipt](qa/wave2_delivery.md).

## Possible follow-ups after qualification

The first versions claim neither very large-scale memory,
nor MCP HTTP transports, nor write/distributed delegation. Any follow-up
starts from an established defect/need, with a new validated SHA, a clean scope, and
a contract review before extension. No implicit model campaign or API budget.

## Handoff to sessions

These waves used the Codex tools `spawn_agent`, `send_message` and commit
returns in each sub-agent’s channel. The coordinator actually receives
these messages, records decisions in #10, and assigns review. These tools
organize development ; they do not implement delegation inside NimAgent.

For independent sessions without that channel, the owner explicitly launches
a coordinator session and gives each session its assignment and the #10 link
via their launch interface. Each session confirms then returns its SHA/PR,
proofs, and limits to the coordinator in that same channel. The coordinator actually consults
`gh issue view 10`, `gh pr list`, and each PR’s controls/reviews before updating
the body of #10. After sessions close, no permanent reader,
automatic subscription, or coordination service remains active.


## Third wave: usage qualification and simplicity

Frozen base: `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`, PR #13.
The distinct CI of main44158782191 is closed successfully. Capabilities from
prior waves remain acquired ; only newly reproduced defects
justify modifying them. No old worktree, archive, or ledger is cleaned.

| Mission actually launched | Branch / worktree | Allowed write | Acceptance |
|---|---|---|---|
| R real paths | `wave3/real-usage`, `/tmp/nimagent-wave3-20261118/R` | `tests/wave3_real.py`, `tests/consumers/wave3_real/`, `docs/qa/wave3_real*` | A CAS correction and variant ; B memory/MCP/resume/delegated verification ; all trials kept and decisions distinguished from deterministic wiring |
| U usability | `wave3/usability`, `/tmp/nimagent-wave3-20261118/U` | `examples/example_usage_*.nim`, `tests/wave3_acceptance.py`, `tests/consumers/wave3/`, existing guide and consumer receipt | examples installed outside checkout, public imports, verified results, dependencies and times separated |
| Q independent proof | `wave3/verification`, `/tmp/nimagent-wave3-20261118/Q` | `tests/wave3_verify.py`, `tests/fixtures/wave3/`, criteria and verification receipt | criteria before trials, frozen expectations, verifiers outside model write, limits and failures kept |
| Integrator | `wave3/integration`, `/tmp/nimagent-wave3-20261118/I` | reserved commons, targeted SDK defect, shared configuration and receipts | arbitration, distinct review then integration by PR and CI |

Four seats are used including the coordinator. Codex collaboration tools
actually transmit tasks and results during the session ; after
closure no permanent reader is assumed. Issue #10 remains the only shared
operational source, edited by the coordinator. Private files hold
the proofs and not a competing assignment registry.

Caches, Nimble, sessions, and outputs are separated in `build/<ID>/` ; external TMPDIRs
`/tmp/nimagent-wave3-runtime-<ID>-20261118`. Each real series freezes the SHA
of the installed package. A fix keeps old proofs under their SHA
and requires requalifying affected paths. Distinct review: Q→R, R→U, U→Q
and shared changes, without extra inference by reviewers.

R alone is responsible for inferences: distinct campaign capped at 40 requests
and 3600 cumulative seconds, zero paid API, local weights already installed. No
cloud fallback nor download. Any model preparation, warm-up,
retry, child, or resume is counted before emission in a durable shared ledger
outside `build/`. Unknown requests remain consumed ; they are not
automatically relaunched. The prior qualification ledger is preserved. This
campaign guard adds no public monetary guarantee to the SDK.

Preserved limits are Linux/stdio, read delegation, cooperative
cancellation, and operation ceilings. Deterministic recipes are neither
human pilots nor a measure of real reasoning. The few local trials
demonstrate no general quality, nor a gain due to delegation without controlled
comparison. Results and limits are published in the qualification receipt.


This wave’s qualification is complete: 17 local requests, 285.150s
observed and 1530s reserved, no paid call. R/U/Q delivered and the cross
reviews are finished. Q found the child/manifest identity defect on the
memory backend ; the coordinator fixed it in `59807e0` after reproduction,
then Q qualified the installed package and R requalified B/the comparison. Real
A repairs remain 0/2 ; B counts 2 successes out of 4 starts, including 1/1
on the fixed package. No general gain is claimed. Criteria and all
attempts are in [the qualification report](qa/wave3_delivery.md) and the
associated R/U/Q receipts. The guard and campaign processes are closed ; no
further inference is planned. Integration/CI state remains held in #10.

## Follow-up V3-R1 — targeted diagnosis

- Inspected base: `116d38b420545e40190cca96f3c7a41685630778`; fix/recipe
  candidate: `279034873c1db34783740b1d22574f876cbbe707`.
- R owned all new real calls; U delivered the installed memory
  consumer and Q independently reviewed criteria, gates, and runner. The existing
  campaign registry was extended, never reset.
- A: the chain schema refusal is fixed by a query-only model search
  schema with the limit kept on the host side and documented literal semantics.
  Both post-fix cases remain without repair: the model did not
  continue after a search with no useful result.
- Memory: deterministic external recipe installed, two passing scenarios;
  reserved model path stopped after an initial finding at the wrong label. No
  child or parent was invoked.
- See [V3-R1 receipt](qa/v3r1_delivery.md), frozen criteria and private receipts pointed
  from that report. Effective Codex sessions transmitted SHAs/reviews to the
  coordinator; no permanent agent or subscriber is assumed after closure.
  Integrated closure: PR #15/`4703a83`, receipt #16/`1ed44fc`.

## Post V3-R1 follow-up — API chain and calibrated local models

- Frozen base: `1ed44fc3449c4550b9cecf26db89c12ed06379b5`. Branch/worktree:
  `postv3/api-chain`, `/tmp/nimagent-postv3-20261119/I`.
- Structural fixes: `examinedPaths` on `workSearch` ; constructor
  `localCalibratedContextRequest` ; full paths without API→local switchover.
- Paid API envelope absent at start: Quentin alert on #10 ; no
  paid call. See [receipt](qa/postv3_api_chain_delivery.md).
