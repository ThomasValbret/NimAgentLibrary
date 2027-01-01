# Independent optional trace, control and transfer security

The SDK does not attach or import a remote interface, trace exporter or
transfer cryptography by default. Local execution journal semantics are
unchanged. These are three independently composed capabilities, not a
remote-management stack that all agents must link.

## HTTP and framed TCP (experimental v1)

[French setup guide](../guides/remote.fr.md) · [Agent module](../../src/nimagent/remote.nim) · [Transport](../../src/nimagent/remote/transport.nim) · [Fleet bridge](../../src/nimagent/remote/controller.nim)

A host declares one optional control service and one optional telemetry
service. Each has one to four independent routes, each with a separate token and optional directional keys.
`startRemote` starts only the declared listeners. Construction and import
open no ports. A control host holds the interactive operator claim until
`close` and `waitClosed` finish. Keep the event loop responsive. The local
TUI and CLI can be compiled into that program and used in a separate mode.
A read-only service does not claim the operator slot.

The fleet bridge accepts only a host-defined registry of numeric IPv4
addresses. A browser can select an endpoint id and an allowed action.
It cannot submit a destination, transport, token or key to the bridge.
The [loopback console](browser-console.md) has a separate short-lived
credential. The fleet checks authenticated `status` on all configured routes without
opening a control lease. Each open tab owns isolated session, receipt,
draft, telemetry cursor and calibration state. Each service shares its
operator epoch or trace feed across all routes. A fresh server instance
identifier guards route changes. Network settings on the console select
only host-approved addresses.
A telemetry outage cannot abort an operator poll or replay a command.
One browser credential grants the whole configured registry. Use separate
processes and secret environments for different principals.

### Initiator and authentication

The agent normally connects out to distinct controller and collector
addresses. `--direction=agent` and `--direction=controller` restrict the
build. The default `both` permits either. Port zero requests an ephemeral
agent listener. Control and telemetry are independent in all layouts.

In agent-initiated mode the agent posts `offer` with the channel and a
fresh 24-byte value. The console responds with its own 24-byte challenge.
The agent submits a `wait` proof. The controller checks it before releasing
one pending browser call, or returns an empty object after 1.5 seconds.
The agent validates the command and sends `result` with its request id
on that connection. Each step after the challenge uses HMAC-SHA-256 of
the phase context, NUL and the wire payload, using the route token. The
context includes both challenges, the direction and the request id for
results. Optional pinned encryption is applied before authentication.
No bearer token is sent in this mode. HTTP uses POST on `/v1/offer`,
`/v1/wait` and `/v1/result`. TCP uses length-prefixed frames. An inbox
holds eight pending calls. Reconnection reopens the rendezvous only.
Submitted commands are never put back in the queue.

### Controller-initiated wire sequence

Call `remotePeer(id, kind, transport, token, host, port, crypto)` then
`await peer.call(action, payload)` for the supplied client. Each call opens
a fresh TCP connection and carries exactly two request/response pairs.

1. The client sends `nimagent/v1/{id}/{control|telemetry}/{http|socket}`.
   The listener requires its exact channel and replies with 24 random
   bytes represented as 48 hex characters. This public challenge is valid
   only on this connection, for its single call.
2. The request body is a UTF-8 JSON object with `id` (a fresh 48-digit hex
   request id), `token`, `action` and `payload`. The response contains that
   `id` and a JSON object `data`. Pinned authenticated protection, when
   configured, wraps the entire body. Its contexts are
   `{channel}/{challenge}/request` and
   `{channel}/{challenge}/response/{id}`. Use separate keys per service.
   A non-loopback peer requires authenticated protection in both directions.
   Invalid frames, failed authentication and timeouts close the connection.
   The client never retries a submission.
3. HTTP uses `POST /v1/challenge`, then `POST /v1/call` on the same connection,
   with HTTP/1.1, explicit Content-Length, Host and
   `application/octet-stream`. Responses use HTTP 200 on success. A narrow
   header allowlist excludes transfer coding, proxies and upgrades. TCP
   uses an unsigned big-endian four-byte length before each body. Limits
   are 4096 header bytes, 64 KiB per call, 2 MiB per reply, 16 simultaneous
   client connections per listener and five seconds per exchange.

Both channels accept a passive `status` with an empty object. Only control
with text rights can return module inventory and allowed folder aliases.
Control accepts `connect` with an empty object, `poll` with `connection, after`,
`submit` with `connection, frame` and `disconnect` with `connection`. The
inner [operator protocol](operator-link.md) checks the active session,
epoch, request sequence and grants. Idle connect/poll replies can include
the live level and public settings when text and settings were granted.
Remote composition controls keep local bounds, permissions and durable
receipts. Protected prompts, CLI-only startup controls and arbitrary
endpoints are unavailable. A failed reply can follow an accepted action.
Reconcile from the receipt and durable journal before acting again.

Beyond `status`, telemetry accepts only `read` with `after`. Records come from the bounded
trace feed below. The visible list and filtered JSON download are views
of that feed. Neither can replace durable state or replay an operation.

### Inference relay

A third, independent, agent-initiated `inference` route is available only
when explicitly compiled and configured. It uses the two-exchange protocol
above, accepts `profile` and `generate`, and never exposes control or telemetry.
The optional `consoleInference()` resolver attaches to the host policy. The
`inference` control accepts `agent` or `console/<alias>`. The console checks
the credential envelope and permits a metadata lookup for 30 seconds with
`relay-prepare`. That lookup returns only the profile name, family, model,
context size and output cap over the authenticated inference route.
The current generation profile remains active during validation.

The agent acquires the session guard, checks locks, capabilities and history
and uses the standard journal and selection ledger. Only after a matching
successful receipt does the selected interface enable the new relay profile or stop
the previous one on return. A disconnect can leave the two sides out of
sync. Delegated generation checks the selected alias, family and model
against the enabled profile and fails closed on mismatch. The operator
can reapply the selection. No automatic retry or fallback is performed.
The fixed `relayModel` path retains its original model-only wire format.

The agent reserves the send before delegating, never retries the call
and keeps tool execution, journal and effect decisions. The trusted local
console receives model inputs, selects an enabled host profile, uses a
single scoped credential grant for one POST and returns the assistant
message, tool requests and reported usage. All three operator interfaces can enroll a named
key into a local encrypted envelope. These operations are consumed locally
before any dispatch to the agent. Provider calls use no redirects, retries
or raw HTTP capture. Store secrets outside the workspace and limit access
to the console principal. A relay timeout may leave a billed upstream call.
The relay supports non-streaming generation, up to 64 KiB for the framed
request, a two-minute provider timeout and a 125-second exchange deadline.

### Console-local profiles and interface settings

The separate [desktop application](../../packages/desktop/README.md) runs the same bridge with a native file picker and a masked callback for missing channel tokens. The standard controller path has no callback and retains environment-only authentication. A native WebKitGTK or WebView2 view receives the temporary console credential once after a successful top-level load of the exact loopback document. It never appears in a URL or command line. External navigations and popup windows are blocked. The application owns the bridge lifetime. Closing a desktop window terminates that instance.

The [terminal client](../../src/nimagent/remote/terminal.nim) starts alongside the loopback bridge or attaches to an existing one. The attached terminal and Web interface use the same local authorization token, API, route catalog and agent grants. Standalone mode passes the token in memory. Attach mode accepts a literal loopback URL and a masked token, with redirects disabled. The status projection includes `occupied` for agents supporting the control lease indicator. The terminal checks it before requesting a connection. This is advisory. Explicit acquisition still rotates the operator epoch and the agent remains authoritative.

With the relay compiled and configured, `relay-info` advertises compiled adapter destinations and same-family fleet aliases. `relay-create` takes a name, family, origin, model and optional limits and named credential. The bridge resolves the URL and validates the resulting profile under the same rules as preconfigured entries. It never accepts a URL from either interface. An empty `relay.providers` list is valid. The combined profile limit is 16 per agent. Enrollment leaves the active selection unchanged.

The optional vault comes from `relay.vault` or `NIMAGENT_RELAY_VAULT`. Use a private directory per fleet. Newly enrolled records bind the encrypted key to agent, profile, family, model, key name and exact destination. Public metadata and the envelope are published together. A record is revalidated against the available destinations on startup. A missing destination or conflicting name blocks loading. No activation is restored. Without a vault the controller generates a transient encryption key and keeps the new records in memory. Existing fleet-provisioned keys still use their original vault envelopes.

The [preference handler](../../src/nimagent/remote/preferences.nim) intercepts `preferences-save` and `preferences-load` on the console. The key combines the absolute fleet path, agent ID and frontend. A bounded schema permits display options, calibration numbers, repeat count and the Web or desktop mismatch policy. Each save replaces one local file. No prompt, API key, transport credential, active model or agent command is part of this format. Preferences are manually restored. The interfaces share the operator’s privileges, so separate settings provide no access isolation.

### Build and tests

`nimble agent examples/remote/workshop.nim` builds a matching console per
agent by default. It runs the SDK build driver, which checks retained
factory markers before building the companion. Raw `nim c` keeps its
single-target behavior. Use `--agent-only` to skip companion compilation or
`--separate` to compile isolated profiles. `--gui-only` omits the native operator terminal. `nimble remote_acceptance`
checks standalone processes, split credentials, mixed transports and two
agents on loopback. Set `NIMAGENT_TEST_CHROMIUM` to a trusted executable
with Playwright installed for the optional DOM test. `tests/test_remote.nim`
exercises real pinned encryption when `NIMAGENT_TEST_SODIUM_PATH` is set.
These local checks do not qualify a WAN deployment or a multi-tenant host.

## Read-only trace

```nim
import nimagent
import nimagent/runtime/trace_feed

let a = newAgent("local", offline = true)
let feed = newTraceFeed(a.journal, a.session.sessionId,
  fullKinds = {jekRunStarted, jekInferenceCompleted, jekRunCompleted})
# Run the agent normally, from any existing local interface.
let batch = feed.readTrace(0)
# The application owns the returned JSON, transport and destination.
feed.close()
```

No cmRemote, approval handler, control link or network client required.
The default is metadata; explicit fullKinds selects full payload only for
specified journal event kinds. Full records can contain sensitive prompts,
model responses, arguments, or other payloads that the journal actually
recorded. This does not enable additional provider raw capture or expose
unavailable hidden reasoning. Existing journal_http, usage_costs_http and
observe APIs remain independent; applications can also consume journal
listeners or existing custom sinks directly.

The feed has independent sequence numbers, a bounded count and byte ring,
explicit overrun gaps and oversized-record omission markers. Reads return
copies. The byte limit bounds retained serialized records, not transient
serialization allocations or the complete outer JSON envelope. Close stops
capture, not execution; it does not erase retained data. The application
chooses filtering, transformation, batching, encryption, delivery, storage
and deletion. No HTTP response can become an agent command through this API.

## Control without trace export

See [operator-link](operator-link.md). The optional control link does not
subscribe to the journal. It emits only its own command lifecycle, approvals,
receipts and explicitly granted turn text. A browser or another host may
assemble a trace feed, a control link, both, or neither, with different
destinations, authorization and retention for each.

## Optional application-layer asymmetric protection

`nimagent/experimental/asymmetric_transfer` is a standalone adapter that
dynamically loads a host-selected trusted libsodium binary via an absolute
path. No library is loaded automatically and neither trace nor control
imports it. No change to the pure Nim AES-GCM credential envelope.
Developers can bypass this adapter completely, use their own crypto,
authenticated TLS, VPN, IPC, or transfer raw bytes to a trusted local
consumer. No extra cryptographic work is performed when not selected.

- `sealForRecipient`: encrypt bytes to a recipient public key (libsodium
  sealed box). The sender does not require the recipient private key.
  Confidentiality and integrity, but no sender authentication; authenticate
  the trace origin independently or use the authenticated peer API.
- `protectPeerFrame` / `openPeerFrame`: authenticated public-key boxes,
  with a pinned peer public key and local private key, random 192-bit nonce,
  and an encrypted, validated context prefix. Use distinct contexts for
  channel, connection and direction. A recipient can also create a valid
  authenticated box; this is not a public signature or non-repudiation.
  No forward secrecy guarantee for long-lived static keys.
- Both APIs accept bounded arbitrary binary data, so they can be applied
  to a serialized trace batch or a control frame. Authentication failure
  refuses the frame; no plaintext fallback. The host chooses whether and
  when to encrypt. No automatic keys, key persistence or key discovery.

Example sender:
```nim
import std/json
import nimagent/experimental/asymmetric_transfer

let crypto = openAsymmetricTransfer(trustedAbsoluteLibraryPath)
# Provision recipientPublicKey through an authenticated external channel.
let encrypted = crypto.sealForRecipient(recipientPublicKey,
  "trace/session-id", $feed.readTrace(0))
# Send encrypted via a host-selected transport, then close when finished.
crypto.close()
```

For control, decrypt/authenticate the peer frame BEFORE invoking submit,
and bind the inner request to the authenticated session/connection. Encrypt
the response separately. The host must authenticate the handshake, ensure
key custody and expected context, reject replay and handle gaps, reorder,
truncation, or lost frames. Individual encrypted frames do not establish
stream completeness or authenticate a network endpoint by themselves.
Do not expose a plaintext remote-control listener on an untrusted network.
The future browser transport must enforce authentication and safe origin
policy regardless of the choice of application-layer encryption.

References: [libsodium public-key authenticated encryption](https://doc.libsodium.org/public-key_cryptography/authenticated_encryption)
and [sealed boxes](https://doc.libsodium.org/public-key_cryptography/sealed_boxes).

## Qualification

The trace and control tests run independently. The public-key adapter has
a dependency-free compile/refusal test and an optional real-backend test
requiring NIMAGENT_TEST_SODIUM_PATH to point to a trusted libsodium binary.
The latter tests real key generation, recipient/peer isolation, context,
nonce diversity and tampering; no fake encryption fallback.
```sh
nim c --path:src -d:nimagentProfile=offline -r tests/test_asymmetric_transfer.nim
# Explicitly provision the optional backend and rerun for real crypto tests.
```
The platform CI can use an already installed system libsodium on Linux; it
does not install a runtime dependency for ordinary SDK users. The actual
authenticated browser transport and end-to-end wire qualification remain
separate. No Python dependency is added.
