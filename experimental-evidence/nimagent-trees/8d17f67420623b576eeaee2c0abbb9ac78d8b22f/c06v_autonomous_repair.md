# C06v — longer autonomous repair and cardinality-aware observations

## Evidence from card 534

Source revision `80e3aecdb9a82fed99fba2693950d7bc8080b482`;
Omnitest run `run-20261225T170501-c70110c35bd5ce03`, plan
`35dce9ac2d06bb24038f57e94a9617c6b5d61071ee0adf477d17e574418fa591`.
Of 1024 planned trials, 446 passed, 563 failed, 12 were indeterminate and
3 blocked. The accounted cost estimate was USD 16.915981 for 10942 physical
POSTs. 1023 trials have an observed structure; the absent structure is not
imputed. Results are not invoice amounts.

For matched pairs where both outcomes are determined, budget hints converted
106 failures to passes versus 39 reversals (499 pairs); Review converted 83
versus 54 under ReAct (500 pairs); declared editing converted 77 versus 56
under Hashline (498 pairs). These are not deterministic causal estimates:
independent stochastic runs, bounded tasks, censored provider failures and
interactions with the model matter. On 379 common determined cells between
533 and 534, 61 improved and 54 regressed; the underlying revisions differ.

DeepSeek favoured handoff and action-silent, GPT-OSS and MiMo generally omit
or recovery-only, and Gemma's pass count remained 14/256. Budget hints offered
little gain for Gemma. No universal default is inferred.

## Card 535

The longer missions have new case IDs. Historical corpus bytes and implicit
profiles are unchanged. Each new mission contains 12 subject routines and
48 distractors, immutable policy and public checks. Four rotating subject
routines violate the policy. Unlike the old two-target prompt, the agent
is not told their identities or count. One global mission asks it to discover
all discrepancies, repair them and verify with the approved command. The
agent may use the genuine failing verification command to discover another
subject, without any externally orchestrated sequence of user messages.
The expected bytes, exact target set and hidden test inputs remain outside
the harness. The trusted verifier reconstructs only the bounded parsed
routine grammar; it never runs untrusted candidate code.

The explicit matched panel contains:
- Python clamp (two targets disclosed), Python clamp mission (four undisclosed
  targets), JavaScript affine mission (four undisclosed targets).
- ReAct and Review, Hashline and declared strategy, standard and budget hints.
- Omission, handoff and recovery-only. The non-omitted position remains fixed
  before history. Action-silent is not included in this panel.
- DeepSeek V4.1 Flash, GPT-OSS 120B, GLM 5.3 Flash, MiMo V2.6 Pro.
  Gemma is deferred after repeated low success, and Beam remains excluded.
- Two repetitions, 24 separately declared SDK-only harness sources; 576
  trials, up to 24 physical POSTs per trial (13824 total), USD 20 ceiling,
  10 concurrent tests and a separate pool of 10 model call slots.

Increasing the complexity changes both the count of targets and whether
they are disclosed, so short versus long is a composite difficulty
contrast, not identification of either intervention alone. Every comparison
within a case is fully crossed. A longer tool budget is also not a proof of
greater autonomy, and the test concerns bounded repair, not general software
engineering. Broad shell and real subagent execution are still outside this
panel. The approved verification process is real, but is not an unrestricted
shell.

Preparation checks negative/positive oracles, exact source digests between
independent Nim and Python generators, missing-final-verification controls,
and long Hashline/ReAct and declared/Review scripted runs on both new cases.
Receipt validators derive the target set from the frozen fixture. Trace
exports preserve the target cardinality and the credit dataset requires all
four verified edits and a subsequent verified snapshot, then credits only
individual valid read/edit chains;
legacy two-target labels retain their prior meaning.

The campaign ledger's advisory read snapshots no longer acquire the SQLite
reserved writer lock. Reservation, settlement and closing remain serialized
write transactions. This removes one source of contention without relaxing
either budget or uncertainty accounting; the single `invalid_budget_state`
in 534 does not establish that this was its cause.
