# C07b — reporting preflight and offline recovery

## Incident: campaign 540

Omnitest run `run-20261226T061458-ffe6657220943706` published a blocked
report at the reporting phase, with verified authorization, ledger and
availability, 6,781 reserved physical POSTs and 14,693,310 accounted USD
micros (20,000,000 ceiling). Original SDK
`1e418fa46b3a781c6901a2e930c1c3b8bdb7633e`; plan
`b7998704734fc62ac144b2dde253b52a0738c540b8a20ba1c14062df62900926`.
[Published error card](https://github.com/ThomasValbret/Omnitest/blob/results/runs/run-20261226T061458-ffe6657220943706/errorcard.json).
No trial success rate can be inferred from that error card.

The scheduled panel fixes parent effort to `budget_hints`. The plan builder
accepts this singleton but the report invoked a comparator that rejects
anything other than a supported multi-mode panel. The same 512-cell plan
reproduces the refusal before any invocation of a model. Fixed effort is
now labelled as such, with no fabricated effort contrast. All scheduled
report grouping runs during preflight before authorization or provider access.

## Recover without using the financial allowance again

Use a fresh ordinary Omnitest card (no recipe or budget) with proof depth 3,
targeting the reviewed reporting correction:

```sh
python3 scripts/qa/catalogue_recover_report.py --card 540 \
  --plan-sha256 b7998704734fc62ac144b2dde253b52a0738c540b8a20ba1c14062df62900926 \
  --source-run run-20261226T061458-ffe6657220943706
```

The runner locates a unique existing plan under Omnitest's configured state
root (`OMNITEST_HOME`, default `~/.local/state/omnitest`). It does not depend
on the registered project alias. It refuses to attach to an active run or
to reconcile nonterminal receipts. All surviving terminal receipts must
match the saved summary; incomplete sets remain incomplete. The original
authorization, ledger identity, counters, receipt/log/result/archive hashes
are checked. SQLite opens read-only; the old plan and its artifacts are never
modified. A missing or inconsistent source is a refusal, not an instruction
to rerun the model.

The standard depth 2 and 3 exporters receive the original plan and checked
records. A separate recovery record carries both the original SDK SHA and
the reporting revision, the saved qualification, counts, historical cost
and zero new POSTs. Omnitest publishes the recovery as a new run, leaving
the old error card immutable. No original private logs or archives are copied
to the public staging area.

For manual use, replace `--card 540` with `--source-output /exact/private/output`
if necessary, and add `--export /new/private/export-directory` to produce the
same proof levels outside Omnitest. The destination must be new and separate
from the original evidence. Do not edit the existing plan or use `--live` to
repair a reporting failure.

## Qualification

The regression runs the exact 512-cell scheduled panel through the real
comparison and compact-summary code without model calls. The recovery tests
use a real SQLite ledger with a durable reservation, check source file hashes
before and after export, exercise depth 3, refuse altered and running receipts,
verify ledger counter mismatch, and preserve partial coverage. Recovery of
the original VPS artifacts remains an operator-side action; simulated
qualification is not evidence that the remote files still exist.
