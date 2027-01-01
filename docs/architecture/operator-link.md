# Experimental operator link (protocol v1)

Explicitly import `nimagent/experimental/operator_link`. No journal listener, HTTP
server, UI, authentication service or extra capabilities are installed.
The trusted application authenticates its peer, owns the Agent exclusively
on one async event loop, and calls this adapter. Do not expose it directly
to an unauthenticated process, run other interfaces against the same Agent
concurrently, or share it across threads. See the [HTTP and TCP adapters](remote-composition.md) for transport authentication and browser isolation.

## Assembly

```nim
import std/options
import nimagent
import nimagent/experimental/operator_link

var cfg = baseConfig()
cfg.control = some(ControlPolicy(modes: {cmRemote}))
let agent = newAgent("controlled", provider, config = cfg)
let link = newOperatorLink(agent, OperatorGrant(
  allowTurn: true, allowCancel: true, allowIntervention: true))
let hello = link.connect() # only AFTER authentication by the host
# link.submit(frame); link.poll(connection, afterSeq)
# link.disconnect(connection); await link.waitIdle(); link.close()
```

cmRemote is disabled without an explicit ControlPolicy. A remote control
must also declare cmRemote and appear in the host's additional controls
allowlist. No local/embedded authority is inherited. Startup-only, prompted and
secure-input controls are refused even if allowlisted. A typed public
setting marked for live remote use can also serve as a CLI startup
setting. It must still be declared on cmRemote and in the operator grant. Catalogue discovery
uses inert declarations, not handlers or dynamic suggestions. Ordinary
runResult and invokeControl are reused; the adapter never installs shell,
research, goal or secret modules. The host must review any custom control
it grants, including its effects and output. A turn is still subject to the
agent's existing tools, budgets and effect policy, not a new tool grant.

## Wire contract

Client requests are UTF-8 JSON objects, bounded to 16 KiB, with
`version: 1, session: SESSION, connection: EPOCH, request: INTEGER, kind: STRING`.
The adapter supplies session, epoch and next request number in connect().
Use exactly the next number, including after a correlated rejection. The
high-water mark persists across reconnect for the lifetime of this link.
No implicit replay, and a process restart requires reconciliation against
the durable operational journal, not reuse of an old link.

| kind | Additional fields | Effect |
|---|---|---|
| turn | text | Start the configured Agent run |
| test | text, sampling | One consecutive calibration turn with explicit turn, text and calibration grants |
| control | control, optional text | Invoke an explicitly granted declaration |
| cancel | target | Request cooperative stop of exact active request |
| intervene | target, text | Retain one update and request stop |
| continue | none | Start a new turn with the retained update after drain/reconciliation |
| discard-intervention | none | Discard update only; does not reconcile effects |
| approval | target, run, action, approved | Decide exact pending request if separately granted |

Unknown extra fields are refused. An ack means acceptance, NOT completion.
A bounded ring contains monotonically sequenced accepted,
approval, text (opt-in), receipt and disconnect events. poll() returns
oldest/latest sequence, explicit gap, current active request and last
terminal receipt; a lagging consumer must reconcile, not assume all events
arrived. The link allows one active command/turn, and rejects others rather
than accumulating an unbounded queue. Control status is available during work. Journal trace capture requires a separate explicit TraceFeed or existing journal sink.
Input text is bounded to 4096 bytes; no arbitrary objects or code are decoded.
Disconnect requests cooperative stop, denies pending remote approval and
discards unconsumed intervention. Reconnect rotates epoch; old frames cannot
control the new connection. No claim that a blocked native call immediately
stops; waitIdle joins the actual future. An unresolved journal effect blocks
new work, including continuation. No automatic replay of interrupted tools,
procedures or goals. The intervention is a new conversational turn, not an
exact resumption of a prior program counter. The host must not replace the
Agent's session or run a second controller while the link owns it.

## Calibration

Only `allowCalibration` with `allowText`, `allowTurn` and an installed model
permits a test. The browser sequences a bounded plan, one correlated
receipt at a time. Each frame carries one instruction and an object with
optional `temperature` (0…2), `topP` (0 exclusive to 1 inclusive),
`maxTokens`, `timeoutMs`, `maxRetries` and supported `effort`. The provider
and context limits are checked before running. A provider with an unlimited
timeout allows an explicit timeout of up to 600 000 ms. Unknown keys fail.
Sampling applies to one run through the request snapshot, with no change to
shared provider defaults. Receipts add requested sampling, model and elapsed
time. These are live turns with normal budgets, effects and context. Tests
deny requests for interactive approval before any approval callback. Other
allowed tools can run. Test plans never grant new capabilities.

## Confidentiality and approval

Default control events contain only correlation IDs, status and reported usage counters. No prompt, response body, raw tool
arguments, attributes or hidden reasoning. Text is opt-in and not a universal
DLP guarantee: host must review the provider and all custom control outputs
before enabling this grant. Secret entry is not a wire feature. The control protocol does not subscribe to the journal. No network transport or authentication is supplied here.

Without an approvalGate, the existing trusted local approval handler
or confirmation handler is used, or the action is denied. Remote approval
requires a distinct trusted host callback authorizing the exact private
request, and the host must present the exact arguments on a separately
trusted display. Metadata-only wire approval is not informed approval on its
own. A pending action is correlated to session/connection/target/run/action;
a late, duplicate or wrong decision cannot approve another effect. The
remote approval wait is bounded (30 seconds by default, configurable up to
120 seconds), and disconnect/cancellation refuses it. Sudo approval is
refused through this adapter. The SDK's existing mandate and confirmation
checks remain authoritative. Do not attach this adapter to a host whose
custom control handlers bypass those checks.

## Tests and limits

Nim tests exercise explicit channel/grants, malformed frames, duplicate and
stale requests, reconnect gaps, actual async cooperative interruption and
explicit continuation, correlated approval and disconnect denial, and private
canaries excluded from metadata. CI exercises the same tests on Linux/macOS/
Windows. No network or Python dependency is added. See [remote composition](remote-composition.md) for the separate
HTTP, TCP and browser qualification.
