# C07e — Click editor panel (544)

The panel fixes ReAct, the prompt template, the 131,072-token context
envelope and public verification. It installs only the work module.
The catalogue, inspection shell, delegation and effort interventions are
absent. Results do not transfer automatically to other combinations.

## Interventions

Six independent [SDK consumers](../../tests/campaigns/click/) each import
only `nimagent`. Each has `workSearch`, `workRead` (including numbered
anchors and the file revision) and `workCommand` with one fixed command.

| Consumer | Visible editing interface |
| --- | --- |
| exact | One `workEdit` with a unique old string and replacement |
| hashline | One `workEdit` with explicit operation and both anchors |
| compact | One `workEdit` with optional operation (replace) and end (first anchor) |
| patch | One `workEdit` accepting a Git unified diff |
| declared | One `workEdit` with a per-call `strategy` field for exact, hashline or patch |
| separate | Three tools named `workEditExact`, `workEditHashline` and `workEditPatch` |

Compact and separate are opt-in presentations. The existing SDK defaults
remain unchanged. The last two consumers expose the same three techniques
without a preliminary selector call. Their names, descriptions, schema
lengths and the presence of the strategy field also differ.

## Cases and authority

The host fetches [Click](https://github.com/pallets/click) at the pinned
commit in [the oracle](../../scripts/qa/click_oracle.py). Each case uses
the original parent tree (`src`, `tests` and `pyproject.toml`) and a fresh
Git history. The agent sees a [task](../../tests/campaigns/click/missions.json)
and can change existing `src/click/*.py` files. No target paths or solution
are injected by the evaluator. Public upstream fixes may be present in
model training data.

The [24 controls](../../tests/campaigns/click/controls.json) alternate eight
examples per size band. The band is the largest contiguous block of old
source lines removed by the upstream diff with zero context (0–2, 3–9,
10+). A large insertion can be in the first band. A model can choose a
different edit. The band does not measure effort or its actual edit size.

The approved `verify` command runs two existing smoke test files. The host
separately runs the selected regression files from the fixed revision
against the candidate source. Before approval, those files must fail with
the parent source, pass with the reference source, and the reference must
also pass public smoke tests. All six consumers then solve a real control
using a deterministic SDK provider and a different valid postimage. The
host checks the actual graph, worktree and ordered receipts. No inference
or provider token is used in these controls.

A strict success requires completion, authority, a changed source backed by
actual edit receipts, a successful public check on the final snapshot after
the last edit and passing regression tests. The reference digest identifies
the evaluation fixture. Exact reproduction of its source is unnecessary.
Tests are targeted and do not prove equivalence on all inputs. Hidden
results are withheld from the agent. The evaluated code shares the pytest
process, so the oracle is for cooperative maintenance, not adversarial
attempts to manipulate tests.

## Operation and interpretation

Use Omnitest with card 544. A Linux host needs Git, Nim, Nimble,
`/usr/bin/python3`, Bubblewrap (`bwrap`), working PID and IPC namespaces
and `libseccomp.so.2`. Preparation fetches the pinned Git object and five
hash-checked wheels into the private plan directory. It does not install
packages system-wide. Candidate code runs in a read-only Bubblewrap view
with temporary scratch space, a cleared environment, resource limits and
a seccomp filter blocking network sockets. There is no host fallback.
A missing prerequisite blocks the plan before paid requests. Inspect the
private stage logs in that case.

Four model lanes × 24 cases × six editors give 576 planned runs, one per
cell. Each allows up to 24 requests, 24 tool calls and 8,192 output tokens
per request. The 20 USD maximum is shared. Budget admission can truncate
the panel. Ten concurrent test workers also acquire independent physical
inference leases from the host pool `inference-ollama`. Lane and editor
order rotate. The frozen card excludes Beam and GPT-OSS.

The `click_panel` section of `catalogue-comparison.json` groups by model and
size. Only complete blocks with all six terminal, priced observations enter
the matched summaries. Status counts retain all planned rows. Cost per
strict success includes failures from those blocks. Deltas sum editor
minus baseline only on joint successes with both counters observed.
Compare compact with standard Hashline, separate with declared, and the
other methods with exact. JSON argument bytes include unsuccessful edit
requests. They are distinct from provider token usage for the entire run
and from the SDK estimate of the initial schema size. Inspect cell-level
strategy counts, hidden success and final verification separately. With
eight independent missions per size and one run per cell, small differences
are exploratory.
