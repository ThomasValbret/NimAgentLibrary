# Independent harness qualification

A consumer executable must not contain its test mission, source corpus,
expected answer, test observer or credentials. The ordinary source file
imports only `nimagent`, declares capabilities and chooses its entry point.
The operator/tester controls the task and environment.

The five executables under [examples/harnesses](../../examples/harnesses/)
are compiled independently:

| Harness | Construction | Input |
|---|---|---|
| basic | newAgent() defaults | argument |
| code_review | read-only workspace catalogue + review | argument or TUI |
| document_meta | read-only documentary catalogue + metacognition | argument or TUI |
| terminal | review, no workspace tools | argument or TUI |
| tui_only | default capabilities, interactive only | terminal, no argv |

Run `nimble harness_acceptance` or `python3 tests/harness_binary_acceptance.py --compile build/harnesses` (the latter does not require the Nimble package registry). The external Python test creates the
source files separately, drives the actual executables with argument tasks,
checks their actual HTTP wire requests and tool declarations, then opens a
real POSIX pseudo-terminal, waits for the prompt, supplies a task to the
TUI-only executable (no command-line arguments), observes the answer,
and exits. The loopback server is a deterministic protocol fixture, not an
Ollama instance or a real model. No credentials or paid requests are used.
The same recipe runs through Omnitest's ordinary command card; proof depths
2 and 3 receive typed summary/observations without raw transport or terminal
buffers. Build failures remain in Omnitest's normal error report.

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
