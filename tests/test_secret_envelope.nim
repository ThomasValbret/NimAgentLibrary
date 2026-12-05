import std/[os, strutils, base64, unittest, tempfiles, options]
import nimagent
import nimagent/controls/declarations
import nimagent/secrets/encrypted_enrollment
import nimagent/secrets/[broker, envelope]

proc cryptoPath(): string =
  let explicit = getEnv("NIMAGENT_TEST_LIBCRYPTO")
  if explicit.len > 0: return explicit
  # Test fixture discovery only. Production requires explicit trusted path.
  for path in [
      "/usr/lib/x86_64-linux-gnu/libcrypto.so.3",
      "/usr/lib/aarch64-linux-gnu/libcrypto.so.3",
      "/usr/lib64/libcrypto.so.3",
      "/usr/lib/libcrypto.so.3",
      "/lib/x86_64-linux-gnu/libcrypto.so.3",
      "/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib",
      "/usr/local/opt/openssl@3/lib/libcrypto.3.dylib",
      "C:\\Program Files\\Git\\mingw64\\bin\\libcrypto-3-x64.dll",
      "C:\\Program Files\\OpenSSL-Win64\\bin\\libcrypto-3-x64.dll",
      "C:\\Program Files\\OpenSSL\\bin\\libcrypto-3-x64.dll"]:
    if fileExists(path): return path
  raise newException(IOError, "Provision OpenSSL 3; set NIMAGENT_TEST_LIBCRYPTO to its absolute path")

let cipher = newSecretCipher(cryptoPath())
const canary = "synthetic-fixture"
let reference = secretRef("secret://provider/a")
let scope = SecretScope(sessionId: "session-a", provider: "provider-a",
  operation: "send", destination: "https://example.invalid/v1")
proc key(): string =
  result = newString(32)
  for i in 0..<32: result[i] = char(i)
proc wrongKey(): string = repeat('x', 32)

proc use(encoded: string, expected: SecretScope, keys: EnvelopeKeySource,
    name = reference): tuple[status: SecretUseResult, matched: bool, calls: int] =
  let b = newSecretBroker()
  var calls = 0
  var matched = false
  b.registerSecret(name, expected, 60, 1,
    cipher.envelopeSource(name, expected, keys, proc(): string = encoded),
    proc(value: string): bool =
      inc calls
      matched = value == canary
      matched)
  let status = b.useSecret(name, expected)
  (status, matched, calls)

suite "Authenticated secret envelope":
  test "independent AES-GCM vector; expected metadata and key":
    # Python cryptography AESGCM, key bytes 0..31, nonce bytes 0..11.
    const vector = "TkFFMQABAgMEBQYHCAkKCzR7uG+tgLZy7mzx4smdDR/mnUL2aVsUTSJCjHU3Vyw1Eg=="
    check use(vector, scope, key) == (surUsed, true, 1)
    check use(vector, scope, wrongKey) == (surSourceFailed, false, 0)
  test "fresh nonce and file persistence through ciphertext-only callbacks":
    let dir = createTempDir("nimagent-secret-", "")
    defer: removeDir(dir)
    let path = dir / "envelope"
    let first = cipher.sealSecret(reference, scope, key, canary)
    let second = cipher.sealSecret(reference, scope, key, canary)
    check first != second
    check canary notin decode(first)
    check cipher.storeSecret(reference, scope, key, canary,
      proc(encoded: string): bool =
        writeFile(path, encoded)
        true)
    check canary notin readFile(path)
    check use(readFile(path), scope, key) == (surUsed, true, 1)
  test "wrong identity, destination, operation and session fail authentication":
    let encoded = cipher.sealSecret(reference, scope, key, canary)
    for i in 0..3:
      var changed = scope
      case i
      of 0: changed.sessionId = "session-b"
      of 1: changed.provider = "provider-b"
      of 2: changed.operation = "other"
      else: changed.destination = "https://other.invalid"
      check use(encoded, changed, key) == (surSourceFailed, false, 0)
    check use(encoded, scope, key, secretRef("secret://provider/b")) == (surSourceFailed, false, 0)
  test "tampering and absent key refuse before consumer":
    let encoded = cipher.sealSecret(reference, scope, key, canary)
    let raw = decode(encoded)
    for i in 0..<raw.len:
      var mutated = raw
      mutated[i] = char(ord(mutated[i]) xor 1)
      check use(encode(mutated), scope, key) == (surSourceFailed, false, 0)
    check use(encoded[0..^2], scope, key) == (surSourceFailed, false, 0)
    check use(encoded, scope, proc(): string = "") == (surSourceFailed, false, 0)
  test "failed key and storage callbacks expose no exception content":
    expect SecretEnvelopeError:
      discard cipher.sealSecret(reference, scope, proc(): string = "short", canary)
    try:
      discard cipher.storeSecret(reference, scope, key, canary,
        proc(encoded: string): bool = raise newException(ValueError, canary))
      check false
    except SecretEnvelopeError as err:
      check canary notin err.msg
    expect SecretEnvelopeError: discard newSecretCipher("relative-libcrypto")

  test "enrollment stores ciphertext and broker resolves only authorized scope":
    let session = newSession()
    var scoped = scope
    scoped.sessionId = session.sessionId
    var persisted = ""
    var writes = 0
    let m = encryptedSecretModule(cipher, @[EncryptedEnrollment(name: "KEY",
      reference: reference, scope: scoped, keySource: key,
      writer: proc(encoded: string): bool =
        inc writes
        persisted = encoded
        true)])
    let config = AgentConfig(control: some(ControlPolicy(modes: {cmInteractive}, modules: @[m])))
    let a = newAgent("local", offline=true, session=session, config=config)
    let reader: SecureInputReader = proc(value: var string): SecureInputStatus =
      value = canary
      sisAccepted
    check a.invokeSecureControl("secret", "KEY", reader) == "Secret accepted by host"
    check writes == 1 and persisted.len > 0 and canary notin persisted
    check a.session.entries.len == 0
    check use(persisted, scoped, key) == (surUsed, true, 1)
    let other = newAgent("other", offline=true, config=config)
    check other.invokeSecureControl("secret", "KEY", reader) == "Secret rejected by host"
    check writes == 1
