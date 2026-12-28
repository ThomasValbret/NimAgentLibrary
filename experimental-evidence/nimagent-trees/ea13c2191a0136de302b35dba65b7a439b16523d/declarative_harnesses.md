# Independent harness qualification

A consumer executable must not contain its test mission, source corpus,
expected answer, test observer or credentials. The ordinary source file
imports only `nimagent`, declares capabilities and chooses its entry point.
The operator/tester controls the task and environment.

The seven executables under [examples/harnesses](../../examples/harnesses/)
are compiled independently:

| Harness | Construction | Input |
|---|---|---|
| basic | newAgent() defaults | argument |
| code_review | read-only workspace catalogue + review | argument or TUI |
| document_meta | read-only documentary catalogue + metacognition | argument or TUI |
| terminal | review, no workspace tools | argument or TUI |
| tui_only | default capabilities, interactive only | terminal, no argv |
| structured | final object contract | argument or TUI |
| structured_tui_only | final object contract, interactive only | terminal, no argv |

Run `nimble harness_acceptance` or `python3 tests/harness_binary_acceptance.py --compile build/harnesses` (the latter does not require the Nimble package registry). The external Python test creates the
source files separately, drives the actual executables with argument tasks,
checks their actual HTTP wire requests and tool declarations, then opens a
real POSIX pseudo-terminal, waits for the prompt, supplies a task to the
TUI-only executable (no command-line arguments), observes the answer,
and exits. The loopback server is a deterministic protocol fixture, not an
Ollama instance or a real model. No credentials or paid requests are used.
The same recipe runs through Omnitest's ordinary command card; proof depths
2 and 3 receive typed summary/observations without raw transport or terminal
buffers. The structured examples assert independently the completed and
validated object, exit 65 on format refusal with no final object on stdout,
exit 2 on truncation, and a real streaming TUI session displaying both an
accepted object and a refusal. Build failures remain in Omnitest's normal error report.

`tests/test_declarative_harnesses.nim` separately exercises the same public
constructors using a scripted provider; it verifies actual catalogue
admission, refuses invalid authority/reader composition and tests the
new diagnostic observer. No test-specific system prompt enters the example.
The catalogue worker uses the same public documentary module and cognitive
presets; it now uses the generic application prompt, with the test mission
supplied as user input. This changes future experimental conditions;
existing frozen 506/507 revisions do not change.

The existing cloud budgeted worker still owns a multi-question trial and
uses embedded run calls. This lot proves the independent executable/PTY
boundary, not a new fully budgeted live PTY campaign. A subsequent live
operator must attach its gateway and correlate the real terminal,
journal and usage receipts without putting the oracle inside the agent.


## Normalization boundaries

Normalization is an ordinary default capability of the SDK, not a harness
module. A developer can change it on the already constructed agent:
`agent.config.normalize = false` or `agent.config.normalizationLevel =
nlWhitespace`. The same values can be supplied in `buildConfig` and shared
between agents. Per-run policy is read before inference; no model is called
to repair the representation.

| Level | Allowed transformation |
|---|---|
| `nlValidate` | None: validate strict JSON and preserve original bytes |
| `nlWhitespace` | Trim only outer JSON whitespace |
| `nlEnvelope` (default) | Outer whitespace, exact JSON Markdown fences, independently guarded tool patch terminators, and explicitly opted-in read-only integer representations |

For assistant tool calls the SDK uses the currently presented schema, does
not infer a new tool or change permissions, and retains private preimages
when arguments change. Explicit legacy custom registries are still supported
at the envelope level (and must be reattached on recovery); the configuration
switch disables transformations, including legacy custom rules. With
normalization disabled, strict structural validation and the existing dispatch
validator still apply. The ordinary envelope level accepts canonical decimal
strings only for `Tool.integerStringFields`, declared integer properties of
explicit read-only tools. The built-in pager opts in for line numbers, not
identifiers. The whole effective object must pass its schema and the same
authorization path. If recovery is refused, the model receives bounded
schema-derived correction hints and public proof records fixed categories,
not argument values. This has no effect on typed final results or procedural
decision normalization.
Custom rules keep their own declared bound; implicit rules use
`normalizationMaxBytes` (64 KiB by default). Procedural LLM decisions also
use the configured ceiling and level: the historical procedure-specific
envelope/inline response recovery is available only at `nlEnvelope`;
lower levels accept directly parseable JSON decisions. Its declaration,
dispatch, proof and suspension contracts are unchanged; truncated decisions
are withheld. Existing explicitly configured procedural format retries are
separate from deterministic normalization.

The existing `runStructured[T]` obtains its schema automatically. The typed
entry strictly validates and deserializes at the selected level, including
non-object JSON values. `runStructuredRaw` preserves the raw return value,
and records the structural assessment independently. Ordinary runs use the
explicit request/provider response schema, the optional
`agent.config.responseSchema` or, for explicitly forced JSON, a generic
object contract. An ordinary free-text task without a known schema is
not normalized. No heuristic infers schema or task intent from the prompt.
Final schema validation uses the SDK's structural subset (as generated by
`schemaForType`: types, optional null, enums, properties, required fields,
boolean additionalProperties and recursively typed arrays); unsupported
keywords yield an explicit refusal rather than false validation.

`RunResult.text` and session history retain the raw reply. The ordinary
run's `finalObject` records validation, normalization, or refusal separately
from protocol status. `presentedText` selects the validated representation on
success; it falls back to raw text otherwise, so inspect `finalObject.status`
before consuming machine output. Historical string adapters report the
refusal explicitly when a structured output contract is present. Partial,
blocked, suspended and failed model runs are never transformed. CLI uses exit
65 for a completed protocol response refused by the structured contract;
the interactive terminal displays the refusal with the original reply and
continues. Streaming chunks remain provisional raw output.

Canonical storage and full diagnostic mode contain `finalObjectBefore`,
`finalObjectAfter` (null on refusal), the level, contract hash and rule
receipts. Metadata mode contains only status, level, contract hash, receipt
count and allowlisted refusal code—no before/after content. No repair
promotes oracle failure, semantic error, truncation or grants authority.
