# C07j — Click receipt compatibility and preferred read windows

## Receipt compatibility

Card 548 is not present in the published Omnitest results as of the source
snapshot. The fixed editors do not emit a strategy field; the host receipt
formerly fell back to the full experimental mode name for the two reserve
variants. The independent Click verifier expects the concrete strategy.
Strip the known experimental suffix before recording the concrete editor.
Keep the independent verifier, read revision, hidden/public test and
strict success contracts unchanged. No historical receipt is reclassified.

## SDK change

Optional `WorkToolLimits.defaultReadLines` is zero by default, inheriting
`maxReadLines` as before. A positive default must be at most the host hard
ceiling. Explicit `maxLines` requests retain the same upper bound; byte limits,
complete-line anchors, file revision and workspace authority do not change.
The opted-in tool schema and description advertise the preferred window.
The effective schema default is observed before and after each Click run.
The SDK test exercises omission, explicit expansion, shared dispatch,
revision/anchor equality and invalid configuration.

## Card 549 (supersedes the unqualified 548 for a new plan)

| SDK consumer | Concrete editor | ecReserveReport | Default read lines | Hard read lines |
|---|---|---|---:|---:|
| exact | Exact | no | 80 | 80 |
| exact_reserve | Exact | yes | 80 | 80 |
| exact_window | Exact | no | 32 | 80 |
| compact_inline | compact Hashline | no | 80 | 80 |
| compact_inline_reserve | compact Hashline | yes | 80 | 80 |
| compact_inline_window | compact Hashline | no | 32 | 80 |

All use ReAct, ecBudgetHints and ecReadHints, 4096 read bytes, 16384-byte
artifact threshold, catalogue omit, no truncation retries, the same
permissions and independently verified Click missions C22D77D, C124DBA,
C4626CA. Paired source/anchor rows are used for compact Hashline. Four
models: DeepSeek, MiMo, GLM and Gemma; two repetitions; 144 jobs, maximum
4608 physical POSTs, 32 steps, 64 tool calls per job, 16384 completion
tokens and 131072 context tokens. Shared maximum USD 20, concurrency 10.
Each editor's baseline, reserve and window are adjacent triples with
counterbalanced ordering. The budget can censor the schedule; unknown
or unpriced trials remain explicit, with no imputed result.

The new report retains the closure contrast and adds a separate window
contrast against the same editor baseline. No joint reserve/window arm.
The existing 548 remains immutable. No new default is enabled globally.
No live run has been authorized by this change.

## Qualification

Python plan/report regression tests and SDK work-tool tests. The
Click-specific CI workflow executes the full zero-inference preparation
of the 549 panel against the exact PR revision, including the independent
scripted receipts for all six consumers. It must not bypass isolation or
approve a paid plan. The VPS preparation and exact plan authorization
remain separate.
