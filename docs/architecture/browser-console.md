# Experimental local browser console

The optional browser console is a host application adapter, not an SDK
default or a new execution engine. It binds **IPv4 loopback only**, never
0.0.0.0, and starts only on an explicit host call. It is not imported by
nimagent. Its generic HTTP server does not import trace, operator control
or application-layer cryptography. Each endpoint is explicitly assembled
from its own adapter. The no-network profile refuses the HTTP module.

## Composition

```nim
import nimagent/experimental/browser_console
import nimagent/experimental/console_trace
import nimagent/runtime/trace_feed

let feed = newTraceFeed(agent.journal, agent.session.sessionId)
let console = startBrowserConsole([
  traceConsoleEndpoint("local-trace", "My agent", feed)
])
# Trusted host displays console.consoleUrl() and console.accessToken().
# Keep the Nim async dispatcher running.
# console.close(); await console.waitClosed()
# The feed remains owned by the host.
```

For control, separately import console_control and operator_link, configure
cmRemote explicitly, construct an OperatorLink with the desired grants,
and pass controlConsoleEndpoint("control", "My agent", link).
An array may contain up to 32 uniquely named endpoints, for one or more
agents or feeds. No agent, provider, session or tool is constructed by
the server. Only a selected control endpoint opens a control connection.
A trace-only endpoint cannot submit commands; control-only has no trace
subscription. Explicitly assign the same `agentId` to group a controller and
trace in one fleet card. Each endpoint keeps an independent cursor.
Ungrouped endpoints are separate entries. Selecting Observe opens the feed
without creating a control lease. While controlling an agent the telemetry
tab leaves its control lease intact.
Do not attach multiple controllers to an agent or run another interface
concurrently with an active OperatorLink. Host labels are descriptive;
the host is responsible for matching a trace to the intended agent.

A runnable local example (no real model or paid calls):

```sh
nim c --path:src -o:build/browser_console examples/browser_console.nim
./build/browser_console trace
# or: ./build/browser_console control
# or: ./build/browser_console both
```

Open the displayed loopback URL and type the displayed temporary access
token. The example runs in the foreground; stop it locally with Ctrl-C.
The sample has only a synthetic heartbeat and an explicitly declared
status command, not a secretly configured coding agent. For real turns
provide a real provider and explicitly grant turn/text/intervention as
needed when constructing the link.

## Browser behavior

The static HTML/CSS/JS is embedded at compilation; no external assets,
CDNs, build system or frontend package dependency. The page lists
registered capabilities, shows actual command declarations, can send
turns, invoke controls, cancel, queue an intervention and explicitly
continue after drain. Acknowledgment is distinct from a terminal receipt.
Approvals are displayed only when the link produces a correlated pending
event; an affirmative decision requires the separate host gate and a
trusted view of the exact private action. A user must not approve merely
from the correlation IDs. Trace display and JSON export of the currently
displayed trace records are available independently. The DOM uses
textContent, never renders model/tool content as HTML. Local display
history is bounded to 100 records; clearing the display is not deletion
of the source journal.

All API requests use POST /api with exact same-origin Host/Origin,
application/json and a 256-bit random bearer credential supplied by the
trusted host. The token is not embedded in URLs, assets, browser storage,
cookies or API responses; the browser holds it in memory. Public static
assets contain no session data. No CORS grant, no externally served paths,
no redirect, restrictive CSP, no framing and no cache. Request body,
nesting and response sizes are bounded; the server does not claim
resilience against local resource-exhaustion attacks or compromised
local processes. It is not a hardened public HTTP service.

The connection lease defaults to 30 seconds; valid control polling and
submission renew it. Closing a tab sends a best-effort disconnect;
lease expiration independently requests cooperative cancellation and
denies outstanding approval. A trace feed is not affected. Reconnection
rotates the underlying connection epoch; the UI never retries an
uncertain command and displays the last receipt/gaps. A reconnect may
cancel a preceding connection controlled with the same token; this is a
single trusted operator credential, not multi-user authorization.
The HTTP token grants access to the exact endpoint list registered by
the host; separate consoles/tokens are needed for distinct principals.
For shutdown call close and join the console; the host separately joins
any cancelled agent work and owns the trace/link lifetime.

The local HTTP link is not encrypted. This is intentionally limited to
trusted loopback. Neither application-layer asymmetric_transfer nor any
other encryption implementation is required or loaded. The developer can
instead use trace_feed/operator_link directly with their own transport,
TLS, IPC, VPN or optional public-key protection. Do not expose this HTTP
console via a public reverse proxy or tunnel. The [fleet companion](remote-composition.md) runs this loopback HTTP
adapter on the operator workstation and forwards requests asynchronously
to host-configured HTTP or TCP destinations. It requires authenticated
encryption for all non-loopback agent channels.

## Qualification

tests/test_browser_console.nim uses actual loopback HTTP and checks trace
only, control only, both, no token in assets, missing/foreign origin,
wrong Host, malformed/deep JSON, no remote mutation through trace, replay,
receipts and lease expiry. The test checks the actual hostile trace
payload and text-only rendering source, but is not a browser automation
test or proof of browser security. No paid inference or Python dependency.
Full browser interaction, long-lived socket/adversarial load and real
model/provider tests remain separate qualification tasks.
