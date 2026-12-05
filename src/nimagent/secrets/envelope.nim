## Optional host-owned AES-256-GCM envelope, implemented in Nim.
## No provider, Agent, UI, journal, Python or external crypto library.
import std/[base64, strutils, sysrand]
import ./[broker, crypto_gcm]
export SecretRef, SecretScope, SecretSource

const
  Magic = "NAE1"
  NonceBytes = 12
  TagBytes = 16
  MaxSecretBytes* = 4096
  MaxEnvelopeBytes* = 8192

type
  SecretEnvelopeError* = object of CatchableError
  EnvelopeKeySource* = proc(): string {.closure.}
  EnvelopeReader* = proc(): string {.closure.}
  EnvelopeWriter* = proc(encoded: string): bool {.closure.}
  SecretCipher* = ref object
    initialized: bool

proc fail() {.noreturn.} =
  raise newException(SecretEnvelopeError, "Secret envelope unavailable or authentication failed")

proc newSecretCipher*(): SecretCipher =
  SecretCipher(initialized: true)

proc wipe(value: var string) =
  for i in 0..<value.len: value[i] = '\0'
  value.setLen(0)

proc generateSecretKey*(): string =
  ## Generate once in a trusted provisioning/build process; never log it.
  var raw: AesKey
  defer: clearBytes(raw)
  if not urandom(raw): fail()
  result = newString(raw.len)
  for i in 0..<raw.len: result[i] = char(raw[i])

template embeddedKeySource*(key: static[string]): EnvelopeKeySource =
  ## Explicit opt-in local protection. Extractable from the compiled binary.
  ## Use a private build input (e.g. staticRead on a non-repository key file).
  block:
    static:
      doAssert key.len == 32, "AES-256 requires 32 key bytes"
    let source: EnvelopeKeySource = proc(): string =
      result = newString(32)
      for i in 0..<32: result[i] = key[i]
    source

proc metadata(reference: SecretRef, scope: SecretScope): string =
  let name = reference.referenceText()
  try: discard secretRef(name)
  except CatchableError: fail()
  result = Magic
  for field in [name, scope.sessionId, scope.provider, scope.operation, scope.destination]:
    if field.len notin 1..2048: fail()
    for c in field:
      if ord(c) < 33 or ord(c) == 127: fail()
    result.add($field.len & ":" & field)

proc getKey(cipher: SecretCipher, source: EnvelopeKeySource): AesKey =
  if cipher == nil or not cipher.initialized or source == nil: fail()
  var value: string
  defer: wipe(value)
  try: value = source()
  except CatchableError: fail()
  if value.len != 32: fail()
  for i in 0..<32: result[i] = byte(ord(value[i]))

proc sealSecret*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, value: string): string =
  if value.len notin 1..MaxSecretBytes or '\0' in value: fail()
  let aad = metadata(reference, scope)
  var key = cipher.getKey(keySource)
  defer: clearBytes(key)
  var nonce: AesNonce
  if not urandom(nonce): fail()
  let sealed = aesGcmSeal(key,nonce,aad,value)
  var raw = Magic
  for c in nonce: raw.add(char(c))
  raw.add(sealed.ciphertext)
  for c in sealed.tag: raw.add(char(c))
  encode(raw)

proc openEnvelope(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, encoded: string): string =
  if encoded.len notin 1..MaxEnvelopeBytes: fail()
  var raw: string
  try: raw = decode(encoded)
  except CatchableError: fail()
  const overhead = Magic.len + NonceBytes + TagBytes
  if raw.len notin (overhead + 1)..(overhead + MaxSecretBytes) or
      not raw.startsWith(Magic) or encode(raw) != encoded: fail()
  let aad = metadata(reference, scope)
  var key = cipher.getKey(keySource)
  defer: clearBytes(key)
  var nonce: AesNonce
  var tag: AesTag
  for i in 0..<nonce.len: nonce[i] = byte(ord(raw[Magic.len+i]))
  for i in 0..<tag.len: tag[i] = byte(ord(raw[raw.len-TagBytes+i]))
  var plain: string
  defer: wipe(plain)
  if not aesGcmOpen(key,nonce,aad,raw[Magic.len+NonceBytes..<raw.len-TagBytes],tag,plain):
    fail()
  if '\0' in plain: fail()
  result = newString(plain.len)
  for i in 0..<plain.len: result[i] = plain[i]

proc envelopeSource*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, reader: EnvelopeReader): SecretSource =
  if cipher == nil or keySource == nil or reader == nil: fail()
  discard metadata(reference, scope)
  result = proc(): string =
    var encoded: string
    try: encoded = reader()
    except CatchableError: fail()
    openEnvelope(cipher, reference, scope, keySource, encoded)

proc storeSecret*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, value: string, writer: EnvelopeWriter): bool =
  ## Writer sees ciphertext only. The host owns atomicity and rollback policy.
  if writer == nil: fail()
  let encoded = sealSecret(cipher, reference, scope, keySource, value)
  try: result = writer(encoded)
  except CatchableError: fail()
