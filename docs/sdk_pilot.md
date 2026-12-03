# First SDK pilot sheet

> **Language.** This is the English translation. The French text in [`sdk_pilot.fr.md`](sdk_pilot.fr.md) is the reference if the two diverge.

Plan for two or three developers discovering NimAgent. Fill one sheet per person. The fields below are blank. The technical reference is the [consolidated main](https://github.com/ThomasValbret/NimAgentLibrary/commit/4ff0a71e4633d27416b20896d2c0bfd41fa7dd57).

## Procedure

1. Hand over the identified checkout and the [getting started guide](getting_started.md#first-steps-with-explicit-construction). Note the environment, missing prerequisites, and help given. Start the timer when the participant receives the guide and access to the sources.
2. Follow the three constructions outside the checkout. Record the first successful Slate launch. For the first tool call, record the first verified result and its origin. With Atlas, the witness is the `edition` field equal to `v2` after dispatch. For the exchange via provider, separately record the success of the Metronome fixture that verifies `seconds(3) → 180`.
3. Ask the participant to predict the result of an attempt to set `depth` to 9. Have them try the command and re-read the session value. Then ask which declaration allows choosing Atlas’s role and whether changing role allows acquiring a tool. After the reference recipe, they may select `reader` in their copy of Atlas, adjust the expected-role assertion, and recompile.
4. Collect difficulties before suggesting a solution. On abandonment or blockage, note the step and elapsed time. Leave unreached measures empty.

To try the refusal in the same shell as the guide, use the already configured session directory:

```bash
if "$PILOT/bin/metronome" --resume=clock --depth=9; then
  echo "Modification inattendue"
else
  echo "Code de sortie : $?"
fi
"$PILOT/bin/metronome" --resume=clock --show-depth
```

Record the prediction before the attempt. The facilitator’s oracle is a refusal with exit code 64 and a re-read value of 4.

## Individual record

| Field | To fill in |
|---|---|
| Participant identifier, date, familiarity with Nim/Nimble | |
| OS, architecture, Nim/Nimble versions, C compiler, SHA | |
| Installation, missing dependency, step that required help | |
| Start time / time of first successful Slate compilation / minutes elapsed | |
| First Slate launch, observed output | |
| Time to first verified tool call, name, origin, result | |
| Time to first tool round-trip via the fixture, success evidence | |
| Permissions understood? Prediction, observation, explanation in the participant’s words | |
| Preference modified and re-read after resume? Value before/after refusal | |
| Selected role, identified revisioned source, ease of configuration from 1 to 5 and reason | |
| Exact error, command, step, workaround, help and time lost | |
| Capability actually missing, blocked task, API tried | |
| End of the path or blocking step | |

Keep only the outputs needed for reproduction. Remove secrets, personal paths, and private content before sharing. Installation remains local. The fixture requires no spend and no package publication.

## Synthesis after the sessions

Report the number of participants who reached each step, individual times, recurring blockers, and the distinction between an SDK gap and a documentation difficulty. For each obstacle, attach a reproducible command or observation. No participant measurement is available before the pilot.
