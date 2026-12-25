# C06r — effort and verified completion (Omnicard 531)

## Prior evidence

Omnitest results commit `cbc48af6e2996cf91ca9a021d7e17d6532133c3e`, run
`run-20261225T053341-f29567e1a9d0e527`: manifest-verified depth-3
evidence from card 530. All 900 scheduled trials attempted, 281 strict
passes, 612 failures, 7 indeterminate (Gemma HTTP 500). Execution remains
unqualified; no transport failures are counted as quality failures.
9,352 physical POSTs, USD 14.969712 accounted, 1,968,202 ms campaign wall time.

| Model | Strict | Hidden code pass | Agent verified final |
|---|---:|---:|---:|
| DeepSeek | 112/225 | 144 | 130 |
| Gemma | 12/225 | 23 | 17 |
| GPT-OSS | 34/225 | 45 | 39 |
| MiMo | 123/225 | 134 | 127 |

Hashline: 98/360 strict; 119 hidden passes; no final-LF-only discrepancies
in this panel. Across 36 directly matched MiMo Hashline cells (same
case, architecture, catalogue arm and repetition) 529 → 530 gives 0 → 17
strict passes; exact 17 → 17, declared 27 → 27, patch 11 → 22 in their
respective 36 matching cells. These are historical paired conditions,
not a randomized comparison of commits. Declared editing actually
selected Hashline 26 times.

Completion is now the dominant recorded failure class (589); content
22, verification 1, transport 7. 65 hidden successes were not strict
successes, including 32 final verified successes without strict completion.
On unsuccessful yet verified DeepSeek and MiMo trials, 33 and 6 subsequent
tool requests respectively were observed (37 of the 39 were workRead).
This is an opportunity to help the agent finish after real evidence,
not a reason to automatically mark partial runs successful.

Depth-3 tradeoff, family-transfer and trajectory observers all emitted
reports; 174 of 180 matched catalogue blocks complete. Per-case selection
abstained on every complete block; family transfer scored zero blocks.
Two semantic families and one/two repetitions cannot support its minimum
training evidence. Do not treat abstention as an observer failure or
train a production neural policy from it.

## Controlled next panel

Card 531 compares the existing optional SDK budget-aware effort policy
with its default-off counterpart. No default, external oracle, authority,
tool limit, catalogue implementation, or cognitive role is changed by
this experiment. Each distinct test harness is a separate SDK-only
source, with one import; the existing fixture, arguments and observers
remain outside that source.

Four models (same as 530, no Beam), two cognitive architectures (ReAct,
Review), two editors (Hashline, declared), three catalogue arms (omit,
before_history/handoff, before_history/recovery_only), two effort modes,
three different semantic families (Python clamp, Python threshold,
TypeScript affine), three repetitions: 864 trials, 24 independent harness
sources, 432 matched effort pairs. Six potential training blocks across
two families for each held-out family/cohort; no guarantee of scoring
if outcomes remain unresolved. Within-case three repeats remain below
the existing five-block threshold. Other editors, metacognition and
progressive arms remain available but are excluded from this focused
experiment to avoid diluting replication.

The 16-step/request cap stays fixed; maximum 13,824 physical POSTs and
USD 20 accounted cap. Ten test slots, separately shared 10-model-request
pool, no Beam. Modes are interleaved within each arm and rotated; a
matched pair holds case, repetition, model, architecture, editor and
catalogue fixed. Incomplete outcomes and unsettled usage are not
imputed. Report strict, hidden, verified outcomes, all-resolved paired
usage, and tool requests after joined successful final verification;
effort and finalization reasons use bounded public vocabularies.

Learning observers retain the actual declared harness/effort cohort
rather than pooling different cognition settings; telemetry is shadow
only. A positive result is a higher strict pass rate with preserved
hidden/verified quality and reasonable calls/cost, or similar quality
with fewer calls/cost, assessed by model and configuration rather than
a single pooled ranking. The campaign cannot by itself authorize an
automatic policy change.
