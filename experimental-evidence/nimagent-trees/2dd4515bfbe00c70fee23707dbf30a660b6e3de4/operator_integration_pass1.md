# Operator integration — first review and manual acceptance

Baseline: main 0d60b32482416a9402d706d5e62805ee7d0dfeba (merged #158).
This is a targeted source audit and integration pass, not a new release or
a certification of all SDK features. The maintainer will perform interactive
tests before the next corrections and final documentation.

## Findings and changes

| Priority | Observed state | Disposition |
|---|---|---|
| P1 | OperatorLink poll returned historic approval events but no authoritative live approval state; submit did not check the actual deadline | Expose pendingApproval snapshot and refuse a decision after deadline even before the wait loop resumes; browser uses current state rather than historic events. |
| P1 | An unavailable companion trace endpoint threw through the entire browser polling loop, disconnecting control | Handle trace failure independently; keep the control session, allow explicit trace reselection. |
| P1 | Main README installation selects v0.5.1; recent optional modules are post-tag | Add explicit development-test entry, do not move tag or edit historical installation receipts. |
| P2 | Browser command list only provided identifier and parameter; no argument guidance | Project inert declaration descriptions and static choices; display them, clear old values when switching commands, disable input for no-argument declarations. |
| P2 | Browser example demonstrated heartbeat and status, but not actual turn/interrupt flow | Add operator_integration executable with explicitly synthetic slow streaming provider and real Agent lifecycle. |
| P2 | Recent examples absent from nimble examples compile list | Include browser_console, research_qualification and operator_integration. |
| P2 | TUI is inline CLI presentation, not yet full-screen editor | Test current behavior first. Resizable viewport, independent scrollback/draft and richer command interaction are still gaps. |
| P2 | Core goal/model/config/security commands and local modules are not automatically remote declarations | Intentional authority boundary. Explicitly assemble and allowlist suitable commands; no remote privilege inheritance. |
| P2 | Native Anthropic/Gemini scoped providers are JSON-only; OpenAI scoped SSE has offline fixtures | Live protocol/HTTPS and native streaming remain unqualified or unimplemented as stated. |
| P2 | Deep research has deterministic orchestration and a live evaluation runner | Real-provider/web semantic qualification still unexecuted. Do not equate fixture success with research quality. |
| P2 | Browser HTTP tests do not exercise real DOM/runtime | Actual browser interaction and hostile rendering remain manual tests; installed-package assets also need confirmation. |

No new dependencies, default interface attachment, extra grants, release or
paid calls. Optional asymmetric transfer stays independent. The fix pass
does not change the default agent execution policy or expose secure input
over HTTP. Existing journal/storage semantics remain authoritative.

## Prepare a fresh checkout

Do not overwrite your working project. Use a separate directory; run the
candidate after its CI is green. Nim 2.4+ is required; build with the
standard profile (not nimagentProfile=offline for HTTP).

```sh
git clone --branch fix/operator-integration-pass1 https://github.com/ThomasValbret/NimAgentLibrary.git nimagent-integration
cd nimagent-integration
git rev-parse HEAD
nim --version
mkdir -p build
nim c --path:src -d:ssl -o:build/operator_integration examples/operator_integration.nim
```

If the branch has been merged/deleted, use main at the corresponding merge
commit. Record the SHA. The synthetic fixture deliberately takes about four
seconds per complete inference, has no external model or shell tools, and
does not claim to test reasoning quality.

## Manual acceptance order

| ID | Test | Expected |
|---|---|---|
| T1 | Run `./build/operator_integration tui`, type /help, /commands, /fixture-status, /fixture-echo hello; try Tab on POSIX | Declared commands discoverable, argument preserved, no undeclared optional modules. |
| T2 | Submit a sentence, type /interrupt new instruction during the response | Cancellation requested, actual prior turn drains, update starts before ordinary queued turns; no overlapping work. Platform-specific terminal behavior must be recorded. |
| T3 | Use /verbose on, /verbose off, /clear and /quit | Local module controls work; clearing display does not erase session. |
| T4 | Run `./build/operator_integration cli --fixture-echo=hello` | Typed command yields hello; report any parser/exit-code discrepancy. |
| B1 | Run `./build/operator_integration trace`, open displayed URL and enter token | Trace-only catalog; real synthetic agent runs locally; no control UI. Export displayed trace JSON. |
| B2 | Run control mode; send a turn, observe fragments, invoke fixture-status and fixture-echo | One active request, fragments then terminal receipt; no trace selector. |
| B3 | During a slow turn use Interrupt + update, then Continue once idle | Update retained, no premature continuation, new turn reflects update. Test Cancel separately. |
| B4 | Run both mode, select control and companion trace | Independent cursors, observe trace during a turn, deselect trace without disconnecting control. |
| B5 | Close tab during run, wait beyond 30-second lease, reconnect with token | Cooperative cancellation requested; no replay, last receipt available. |
| B6 | Enter wrong token, then correct token; send literal HTML-like text in synthetic turn | Wrong token denied, hostile text remains text; no HTML execution. |
| B7 | Open two tabs with same token, reconnect in second | Single operator epoch rotates, stale connection refused, earlier work drains. |
| S1 | Run test_secret_broker, test_secret_envelope, test_secret_crypto, test_scoped_secret_http, test_scoped_secret_stream | Synthetic canaries only; no real API secret used. |
| R1 | Run test_web_research and research_qualification --self-test | Offline evidence-driven orchestration and independent oracle only. |
| R2 | If explicitly authorized/provisioned, execute controlled real-model cases A/B/conflict then web mode | Use the separate live qualification protocol; record actual citations, model, cost counters, quality and failure. |

Windows: use the appropriate .exe path and PowerShell equivalent; do not
assume POSIX Tab or terminal behavior. Do not test remote approval using
opaque identifiers alone. The approval fixture remains an automated
host-gated test; this demonstration does not grant remote approvals.

Run selected native tests without the larger existing Python QA suite:

```sh
for t in test_operator_link test_trace_feed test_browser_console test_secret_broker test_secret_envelope test_secret_crypto test_scoped_secret_http test_scoped_secret_stream test_web_research; do
  nim c -d:ssl --path:src -o:build/$t -r tests/$t.nim || break
done
nim c -d:ssl --path:src -o:build/research_qualification -r examples/research_qualification.nim --self-test
```

For installed-package validation, run `nimble -y install` in the exact
candidate checkout, copy the example to a directory outside the repository
and compile without --path:src. Verify browser static assets compile from
the package, not the checkout. This modifies the user's Nimble package
installation; use an isolated Nimble directory if preserving the current
installation matters.

## Feedback template

Record SDK SHA, Nim version, OS/architecture, terminal/browser, test ID,
expected/observed behavior, exact command, status/receipt and scrubbed
output. Classify blocking, ergonomics or desired feature. Do not include
API keys, access tokens, private prompts or unredacted full traces.
Mark unperformed tests as NOT RUN rather than PASS.

Next pass: address actual maintainer feedback, qualify full terminal/browser
interaction, review installed-consumer behavior, then finalize the API and
user documentation. Do not start a new feature campaign before feedback.
