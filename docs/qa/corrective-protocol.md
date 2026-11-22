# Corrective behavior evaluation

The historical development corpus and its byte oracles are frozen at PR #29.
Both winning traces contain two identical refusals followed by a changed proposal.
Gemma trial-3RhXKtyZ then changes error class and applies a patch. Qwen
trial-RbF6KbHY tries a different invalid anchor and reads the same revision
before applying a different edit. Neither a changed proposal nor re-reading the
same bytes establishes business progress.

Freeze these additional acceptance cases before implementing the policy:

* A lookup tool returns an ambiguous observation. A clarified lookup obtains
  a value. Only an independent, reference-bearing verifier can attest success.
* A stale read followed by a new revision and then the original proposal must
  preserve the new bytes. Changing the order of JSON keys provides no evidence.
* A command refusal and a confirmed read in the same turn must still suspend.
* An unmodified file can already meet the oracle, fail it, or lack an oracle.
* A JSON-shaped text response with a tool schema must produce zero tool effects.

P0 is the unmodified fixed path. P1 is the PR #29 reactive implementation.
P2 and P3 share corrective decisions, with optional explanatory feedback on
or off. Score actual resulting bytes independently. Recorded continuations
following altered model inputs are mechanical playback. A new response is
unknown. Do not attribute unconsumed historical replies to API savings.
