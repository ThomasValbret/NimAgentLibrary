# Optional authenticated secret envelopes

Import `nimagent/secrets/envelope` explicitly. Neither the SDK's default profile
nor the broker imports this module. AES-256 and GCM are implemented in Nim
according to [FIPS 197](https://csrc.nist.gov/pubs/fips/197/final) and
[SP 800-38D](https://csrc.nist.gov/pubs/sp/800/38/d/final).
The implementation uses bounded inputs, fixed-loop arithmetic rather than
secret-indexed AES tables, and compares all tag bytes before deciding. It has
not been independently audited, certified or proven constant-time at machine
code level. No OpenSSL, Python, external crypto package or subprocess is
required by this module or its standalone tests. OS entropy is obtained
through Nim's standard `std/sysrand.urandom`; entropy failure refuses sealing.

Format v1 is unchanged: canonical Base64 of ASCII NAE1 + 12-byte random nonce
+ AES-256-GCM ciphertext + 16-byte tag. Associated data is NAE1 followed by
byte-length framed reference, session, provider, operation and destination.
Expected metadata is independently supplied by the trusted host. The secret
is bounded to 4096 bytes; authentication is checked before CTR decryption.
Rotate before 2^32 encryption invocations per key across all processes and
restarts. The low-level primitive accepts a caller-selected nonce for
known-answer tests and trusted uses; ordinary envelope sealing generates
its own nonce and never accepts one from the model.

## Key provisioning modes

A key is exactly 32 bytes, not a complicated memorized password.
`generateSecretKey()` generates 32 random bytes once during trusted
provisioning. Do not write a real key to the source repository, logs or argv.
There is no SDK-wide default key, implicit discovery or human-password mode.

- External: pass an `EnvelopeKeySource` closure that returns the 32 key
  bytes from a trusted runtime source.
- Compiled: pass `embeddedKeySource(staticRead("private.key"))` in the
  application build, using a private 32-byte input outside version control.
  This is an explicit opt-in for protection against casual inspection and
  accidental disclosure of stored configuration. The key can be extracted
  from the binary (without host compromise); distributing a binary with
  the key and ciphertext together does not provide key separation. Protect
  build inputs, generated C/cache/debug files, binaries and access to them.
  Never embed a shared SDK key. An external key is preferable against theft
  of both binary and envelope.

```nim
import nimagent/secrets/envelope

let cipher = newSecretCipher()
# In an application build with an externally provisioned private input:
# let keys = embeddedKeySource(staticRead("private.key"))
# Runtime alternative: let keys: EnvelopeKeySource = yourTrustedKeyReader
```

`sealSecret` returns the encrypted envelope; `storeSecret` sends only this
envelope to a host-provided writer. `envelopeSource` binds a reader, key source
and expected scope for use with the existing broker. The host owns atomic
persistence, file permissions, rollback protection, rotation, key custody
and bounded reads. AEAD does not prevent replay of a previously valid envelope.
Memory clearing is best effort, not a guarantee against compiler copies,
paging, malicious native code or authorized endpoints.

## Explicit enrollment composition

The optional `nimagent/secrets/encrypted_enrollment` adapter composes the prior
`secretModule` with the envelope writer. Each `EncryptedEnrollment` binds a
public name, exact session scope, reference, key source and writer. It refuses
foreign sessions, sends only ciphertext to the writer, and requires explicit
assembly. Enrollment does not confer access or modify provider selection.
The broker requires a separate explicit grant whose source is
`envelopeSource`. The host should use a separate credential directory with
restricted access, not an ordinary workspace or journal.

## Qualification

Standalone: `nim c --path:src -d:nimagentProfile=offline -r tests/test_secret_crypto.nim`.
No SSL flag, Python package or native crypto library. Tests use frozen
AES-256-GCM known-answer vectors (including NIST GCM-AES256 with AAD and
partial blocks), compiled/runtime key interoperability and OS randomness.
Envelope integration tests preserve the previous independently computed
format vector, check nonce diversity, ciphertext-only file persistence,
each-byte tampering, scope/key substitution and enrollment denial.
CI compiles the standalone test on Linux/macOS/Windows. This is conformance
testing, not a formal security audit. Provider/connector HTTP integration
and terminal-to-network non-leakage qualification remain separate.
