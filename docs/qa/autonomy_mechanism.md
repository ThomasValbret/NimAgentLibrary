# Autonomy mechanism — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation mandatory before merge. No model calls.

## Plan before implementation

- Opt-in composition over durable goals and scheduler, not a second runtime. One host-selected mission; active at construction or armed but inactive until explicit activation. No implicit inference in a constructor, no silent background loop.
- Require file storage, finite session inference/POST ceilings no wider than mission limits, finite positive advances and deadline, explicit positive cost per advance and ceiling. No permission grants. Preserve session ledger and leases; never re-create an existing schedule on activation. Host drives one existing scheduler pass; provide a convenient bounded continuation entry. Stop on suspension or terminal state; no automatic stale-lease acknowledgement.
- Fix scheduler preflight for remaining cost before effects (including partial remainder), without modifying D3. Document abstract cost units vs monetary reservation; no claim of provider spend enforcement from this envelope alone.
- Two targeted offline tests in the existing durable scheduler suite, one per activation form. No new runtime or test inventory. Reuse existing CI and keep version/tag untouched.

## Candidate implementation

- `src/nimagent/scheduler/autonomy.nim`: newAutonomousAgent, attachAutonomy, activateAutonomy, autonomyActive, tickAutonomy, runAutonomy. Export through the already opt-in scheduler facade, not the general facade.
- Example (host provides validated options, explicit procedure/verifier and finite definition):
  ```nim
  import nimagent
  import nimagent/scheduler
  let ctl = newAutonomousAgent("mission", options, requested, definition,
    runOptions = runOptions, enabled = false)
  discard ctl.activateAutonomy()
  discard waitFor ctl.runAutonomy()
  ```
  With enabled=true, omit activateAutonomy. Neither construction executes inference. Host drives passes; resume after process exit requires host supervision and attachAutonomy with the existing goal ID and original envelope. Existing active schedule remains active on reattachment; suspended/terminal schedule is not silently restarted. No change to /auto, which still means streamed ReAct.
- Scheduler API now pre-reserves abstract cost under the existing lease and refuses unaffordable remainder, even when costUsed is below ceiling. Uncertain effects retain charge. Finite session send/POST caps no larger than mission prevent intra-advance provider-count overshoot in this controller. Deadline and maxWaitMs are checked between passes; they are not hard cancellation of an in-progress call. Cost unit is host-defined, not currency. POSIX only for execution; no new permission or journal.
- Docs: contract and English/French scheduler guides. Historical E2 and F9 receipts unchanged.
- Tests added in existing suites: two activation forms in test_durable_scheduler.nim; partial remainder in test_scheduler_cost_envelope.nim.

## Verification and release gate
Static review and remote source writes completed. No Nim compiler in this container; remote checkout unavailable. Tests are written, not locally executed; no new campaign. Re-run existing scheduler/goal/F9 suites, compile offline and standard, independent review, then one full suite on integration candidate. No merge or release authorization inferred. No tag/version/D3/optional_tools modifications.
