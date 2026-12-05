# Optional authenticated secret envelopes

Import `nimagent/secrets/envelope` explicitly. The SDK's default profile and
the broker do not import this module. The host chooses an absolute trusted
OpenSSL 3 library path and a runtime key source. No subprocess, default key,
environment lookup, key derivation from passwords, or automatic fallback.

Format v1: canonical Base64 of ASCII NAE1 + 12-byte random nonce + AES-256-GCM
ciphertext + 16-byte tag. Associated data is NAE1 followed by byte-length
framed reference, session, provider, operation and destination. Expected
metadata is supplied independently by trusted host state, not read from the
untrusted ciphertext. Secret size is bounded to 4096 bytes. Nonces come from
OpenSSL RAND_bytes, and authentication must succeed before plaintext reaches
the broker source. Wrong key, identity or altered bytes fail closed. No custom
cipher, MAC or random number generator. Host must rotate keys before reaching
2^32 encryption invocations per key across all processes and restarts.

`sealSecret` returns the encrypted envelope; `storeSecret` sends only this
envelope to a host-provided writer. `envelopeSource` binds a reader, runtime key
source and expected scope for use with the existing broker. Readers and writers
may use a private file, keychain or other trusted store. The host is responsible
for atomic persistence, file permissions, rollback protection, rotation,
key custody, bounded reads and trusted library/dependency paths. No automatic
filesystem storage, migration, key embedding, or cross-session grant.

An embedded ciphertext is acceptable only with a separately provisioned runtime
key. Do not embed the key in the same binary. A 32-byte high-entropy key is
required; human passwords need a separately designed KDF and are not accepted
as a password mode. The module cannot assess entropy of caller-supplied bytes.
The native library stays loaded for process lifetime. Callbacks and native
code are trusted; memory cleanup is best effort, not a guarantee against OS
paging, compiler copies, malicious native code or authorized endpoints. AEAD
does not by itself prevent replay of a previously valid envelope.

Tests: independent Python cryptography AESGCM vector, actual OpenSSL operations,
randomized sealing, ciphertext-only file round trip, wrong key/scope, each
envelope byte tampered, missing key, fixed failures and no consumer on denial.
CI requires provisioned OpenSSL 3, not a mocked cryptographic backend.
Provider/connector HTTP integration and real terminal-to-vault-to-network
canary qualification are a separate increment.

## Explicit enrollment composition

The optional `nimagent/secrets/encrypted_enrollment` adapter composes the prior
`secretModule` with the envelope writer. Each `EncryptedEnrollment` binds a
public name, exact session scope, reference, runtime key source and writer.
It refuses a foreign session before writing, and passes only ciphertext to
the writer. Attach it explicitly as a ControlPolicy module. The broker still
requires a separate explicit grant whose source is `envelopeSource`; enrollment
does not confer access, modify provider selection or automatically register a
grant. A host should use a separate credential directory with restricted access,
not its ordinary workspace, conversation storage or journal. A real network
consumer and the OS-level storage policy remain to be qualified.
