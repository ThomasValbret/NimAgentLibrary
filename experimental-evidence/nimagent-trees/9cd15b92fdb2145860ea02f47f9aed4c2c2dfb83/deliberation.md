# Deliberation qualification (lot 08)

Deterministic suite `tests/test_multimodel_deliberation.nim` exercises actual ReAct dispatch with fake providers: all four protocols, named catalog, first-layer independence, frozen second layer, exact selection, usage, confirmation refusal, budget preservation, repeated invocation, unowned dispatch, invalid adviser tool request, invalid arbiter index, session and disjoint upstream POST ledgers (fixture reservations), zero-argument single-provider composition, no auxiliary work without invocation and no calls at construction. The suite is registered in `nimble test`. These tests do not establish actual model quality or real network enforcement.

Next live campaign, opt-in and separately budgeted:

| Contrast | Control |
|---|---|
| A: single agent | Same model and total inference/token budget |
| B: repeated independent samples | Best-of-N, same model, exact arbiter selection |
| C: critique and debate | Same model and matched budget |
| D: distinct named models | Same protocol and total budget, record model roles |
| E: mixture | Compare with matched Best-of-N, same model family and budget |

Freeze model IDs, provider endpoints, effort, context and budget settings; verify actual installed tool schema and configuration before spending. Include ordinary tasks (should not invoke deliberation), ambiguous diagnosis, multiple plausible hypotheses, contradictory documents, code review against an external oracle, unavailable participant, refusal, truncation and insufficient budget. Record independent task verdict, calls and POST reservations, returned usage and missing counters, cost, latency, calls avoided, exact input manifest and participant role. Compare cost per independently successful task. Preserve partial and failed runs; do not score consensus as truth. No live run is part of this PR. Broader campaign matrix integration and real-provider evaluation remain separate.
