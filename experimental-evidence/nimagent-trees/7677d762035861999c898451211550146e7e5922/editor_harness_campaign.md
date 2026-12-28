# C06q: independent editor harnesses and Hashline diagnosis (530)

## Evidence and scope

Historical catalogue campaigns (503–529) showed model-, task-, placement- and
cognition-dependent outcomes, not a universal placement winner. In 527 (1200
planned trials), DeepSeek's progressive history repair arm improved 11/24 to
20/24 relative to omit; GPT-OSS went from 20/24 to 5/24 in that comparison.
Gemma's strict and recoverable outcomes diverged sharply. Beam's latency is
not needed in this panel. These results motivate an omit control, progressive
history and decision placements, handoff and recovery-only. The 529 MiMo pilot
directly motivates the editor panel: 55/144 strict successes, by editor
declared 27/36, exact 17/36, patch 11/36, Hashline 0/36. All 56 successful
declared edits chose exact. Hashline had 51 applied edits across 25 trials
and all 24 observed verifier commands failed. This is not a proof of which
bytes were emitted: public historical artifacts do not contain postimages.

529 published evidence (Omnitest results):
[comparison](https://github.com/ThomasValbret/Omnitest/blob/results/runs/run-20261225T014453-757b12535cfa59a7/evidence/attempt-20261225T014453-c58e403d91aac262/2/catalogue-comparison.json),
[trajectories](https://github.com/ThomasValbret/Omnitest/blob/results/runs/run-20261225T014453-757b12535cfa59a7/evidence/attempt-20261225T014453-c58e403d91aac262/3/catalogue-trajectories.jsonl.gz).
Replaying 144 observations restores 36 complete, verified, editor-specific
blocks; placement learning, tradeoffs, family transfer and trajectory
contrasts no longer reject this panel as duplicate repetitions. With one
repetition per profile, the shadow learning rules correctly abstain.

## Corrective interventions

Hashline inclusive replacement formerly consumed the line delimiter and
blindly appended model replacement bytes: omitting final LF could join two
lines or remove the file's terminal LF. The strict repair oracle correctly
rejects this changed fixture grammar. Preserve the consumed terminator for
nonempty replacements unless explicitly literal. Empty deletes and before/after
insertion semantics are unchanged. Test exact, LF omitted, CRLF, missing
terminal LF, literal escape, deletion and byte limits. The scripted Hashline
and declared controls now omit LF rather than relying on an artificially
ideal payload. The strict oracle is unchanged; final target counts distinguish
exact bytes, only missing final LF, and other discrepancies without publishing
source. A historical root cause remains a hypothesis, not a confirmed attribution.

## Frozen panel

- 3 architectures: ReAct, review, metacognition.
- 4 editors: exact, Hashline, patch, declared.
- 5 catalogue arms: omit/stable, history/progressive, decision/progressive,
  history/handoff, history/recovery-only.
- 60 generated, distinct SDK consumer modules, each imports only nimagent and
  constructs its own agent; no fixture, oracle, provider identity or objective
  in their sources. A test dispatcher selects the compiled constructor for the
  planned cell. Frozen job identity names the source and result validation
  checks it. No separate compilation per trial; the single benchmark binary
  contains all mutually independent builders.
- Four Ollama Cloud models, DeepSeek flash, GPT-OSS 120B, Gemma 31B, MiMo pro;
  no Beam. Runtime provider/model binding is separate from harness configuration.
- Three repair cases (two Python, one TypeScript), each one matched block per
  configuration/model; second distinct fixture seed for Hashline only.
- 900 planned trials: 360 Hashline, 180 each of exact, patch and declared.
  14,400 maximum posts; aggregate accounted budget USD 20, not an invoice.
  Full budget censoring remains explicit; no promise that all 900 finish.
- Independent Omnitest test capacity, ten model workers and a host-managed
  `inference-ollama` pool limited to ten physical simultaneously in-flight calls.
  No paid runs in this change. A two-seed Hashline panel is exploratory, not
  sufficient to automatically select a general-purpose policy.

Generate/check sources with
`python3 scripts/qa/generate_editor_harnesses.py [--check]`.
The external worker owns fixture installation, mission prompt, verification,
budget and observation; harnesses remain SDK-only.
