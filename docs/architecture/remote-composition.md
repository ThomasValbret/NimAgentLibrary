# Independent optional trace, control and transfer security

The SDK does not attach or import a remote interface, trace exporter or
transfer cryptography by default. Local execution journal semantics are
unchanged. These are three independently composed capabilities, not a
remote-management stack that all agents must link.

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
