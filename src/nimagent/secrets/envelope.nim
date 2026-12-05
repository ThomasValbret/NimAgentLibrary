## Optional host-owned AES-256-GCM envelope. No provider, Agent, UI or journal.
## Native OpenSSL 3 loaded only from an explicit trusted host path.
import std/[dynlib, os, base64, strutils]
import ./broker
export SecretRef, SecretScope, SecretSource

const
  Magic = "NAE1"
  NonceBytes = 12
  TagBytes = 16
  MaxSecretBytes* = 4096
  MaxEnvelopeBytes* = 8192
  GcmGetTag = 0x10.cint
  GcmSetTag = 0x11.cint

type
  SecretEnvelopeError* = object of CatchableError
  EnvelopeKeySource* = proc(): string {.closure.}
  EnvelopeReader* = proc(): string {.closure.}
  EnvelopeWriter* = proc(encoded: string): bool {.closure.}
  NewContext = proc(): pointer {.cdecl.}
  FreeContext = proc(ctx: pointer) {.cdecl.}
  Cipher = proc(): pointer {.cdecl.}
  InitCipher = proc(ctx, cipher, impl, key, iv: pointer): cint {.cdecl.}
  UpdateCipher = proc(ctx, output: pointer, written: ptr cint,
                      input: pointer, count: cint): cint {.cdecl.}
  FinalCipher = proc(ctx, output: pointer, written: ptr cint): cint {.cdecl.}
  ControlCipher = proc(ctx: pointer, op, arg: cint, value: pointer): cint {.cdecl.}
  RandomBytes = proc(output: pointer, count: cint): cint {.cdecl.}
  Cleanse = proc(output: pointer, count: csize_t) {.cdecl.}
  VersionMajor = proc(): cuint {.cdecl.}
  SecretCipher* = ref object
    lib: LibHandle
    ctxNew: NewContext
    ctxFree: FreeContext
    aes: Cipher
    encryptInit, decryptInit: InitCipher
    encryptUpdate, decryptUpdate: UpdateCipher
    encryptFinal, decryptFinal: FinalCipher
    ctrl: ControlCipher
    random: RandomBytes
    cleanse: Cleanse

proc fail() {.noreturn.} =
  raise newException(SecretEnvelopeError, "Secret envelope unavailable or authentication failed")

proc newSecretCipher*(libraryPath: string): SecretCipher =
  ## Host must supply an absolute path to a trusted OpenSSL 3 binary and
  ## trusted dependency directories. Never resolve a model-provided path.
  if not libraryPath.isAbsolute or '\0' in libraryPath or not fileExists(libraryPath):
    fail()
  var lib: LibHandle
  try: lib = loadLib(libraryPath)
  except CatchableError: fail()
  if lib == nil: fail()
  var ready = false
  defer:
    if not ready: unloadLib(lib)
  template bindSymbol(field, typ, symbol: untyped) =
    block:
      let p = symAddr(lib, symbol)
      if p == nil: fail()
      result.field = cast[typ](p)
  let version = symAddr(lib, "OPENSSL_version_major")
  if version == nil or cast[VersionMajor](version)() != 3: fail()
  new(result)
  result.lib = lib
  bindSymbol(ctxNew, NewContext, "EVP_CIPHER_CTX_new")
  bindSymbol(ctxFree, FreeContext, "EVP_CIPHER_CTX_free")
  bindSymbol(aes, Cipher, "EVP_aes_256_gcm")
  bindSymbol(encryptInit, InitCipher, "EVP_EncryptInit_ex")
  bindSymbol(decryptInit, InitCipher, "EVP_DecryptInit_ex")
  bindSymbol(encryptUpdate, UpdateCipher, "EVP_EncryptUpdate")
  bindSymbol(decryptUpdate, UpdateCipher, "EVP_DecryptUpdate")
  bindSymbol(encryptFinal, FinalCipher, "EVP_EncryptFinal_ex")
  bindSymbol(decryptFinal, FinalCipher, "EVP_DecryptFinal_ex")
  bindSymbol(ctrl, ControlCipher, "EVP_CIPHER_CTX_ctrl")
  bindSymbol(random, RandomBytes, "RAND_bytes")
  bindSymbol(cleanse, Cleanse, "OPENSSL_cleanse")
  # Keep the native library loaded for the lifetime of the process.
  # Sources may retain the cipher; no unsafe unload while a source is live.
  ready = true

proc wipe(cipher: SecretCipher, value: var string) =
  if value.len > 0:
    cipher.cleanse(addr value[0], csize_t(value.len))
    value.setLen(0)

proc metadata(reference: SecretRef, scope: SecretScope): string =
  let name = reference.referenceText()
  try: discard secretRef(name)
  except CatchableError: fail()
  result = Magic
  for field in [name, scope.sessionId, scope.provider, scope.operation, scope.destination]:
    if field.len notin 1..2048: fail()
    for c in field:
      if ord(c) < 33 or ord(c) == 127: fail()
    # Canonical, unambiguous length framing; no delimiter collisions.
    result.add($field.len & ":" & field)

proc getKey(cipher: SecretCipher, source: EnvelopeKeySource): string =
  if cipher == nil or source == nil: fail()
  try: result = source()
  except CatchableError: fail()
  if result.len != 32:
    cipher.wipe(result)
    fail()

proc sealSecret*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, value: string): string =
  ## Host-only, returns a versioned encoded envelope, never a key.
  if value.len notin 1..MaxSecretBytes or '\0' in value: fail()
  let aad = metadata(reference, scope)
  var key = cipher.getKey(keySource)
  defer: cipher.wipe(key)
  var nonce: array[NonceBytes, char]
  if cipher.random(addr nonce[0], NonceBytes.cint) != 1: fail()
  let ctx = cipher.ctxNew()
  if ctx == nil: fail()
  defer: cipher.ctxFree(ctx)
  let algorithm = cipher.aes()
  if algorithm == nil or cipher.encryptInit(ctx, algorithm, nil, addr key[0], addr nonce[0]) != 1:
    fail()
  var n, tail: cint
  if cipher.encryptUpdate(ctx, nil, addr n, unsafeAddr aad[0], cint(aad.len)) != 1: fail()
  var encrypted = newString(value.len + 16)
  if cipher.encryptUpdate(ctx, addr encrypted[0], addr n, unsafeAddr value[0], cint(value.len)) != 1 or
      n < 0 or int(n) > value.len: fail()
  if cipher.encryptFinal(ctx, addr encrypted[int(n)], addr tail) != 1 or
      tail < 0 or int(n) + int(tail) != value.len: fail()
  encrypted.setLen(value.len)
  var tag: array[TagBytes, char]
  if cipher.ctrl(ctx, GcmGetTag, TagBytes.cint, addr tag[0]) != 1: fail()
  var raw = Magic
  for c in nonce: raw.add(c)
  raw.add(encrypted)
  for c in tag: raw.add(c)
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
  defer: cipher.wipe(key)
  let ctx = cipher.ctxNew()
  if ctx == nil: fail()
  defer: cipher.ctxFree(ctx)
  let algorithm = cipher.aes()
  if algorithm == nil or cipher.decryptInit(ctx, algorithm, nil, addr key[0], addr raw[Magic.len]) != 1:
    fail()
  var n, tail: cint
  if cipher.decryptUpdate(ctx, nil, addr n, unsafeAddr aad[0], cint(aad.len)) != 1: fail()
  let size = raw.len - overhead
  var plain = newString(size + 16)
  defer: cipher.wipe(plain)
  if cipher.decryptUpdate(ctx, addr plain[0], addr n, addr raw[Magic.len + NonceBytes], cint(size)) != 1 or
      n < 0 or int(n) > size: fail()
  if cipher.ctrl(ctx, GcmSetTag, TagBytes.cint, addr raw[raw.len - TagBytes]) != 1: fail()
  # No plaintext escapes the buffer before authenticated finalization.
  if cipher.decryptFinal(ctx, addr plain[int(n)], addr tail) != 1 or
      tail < 0 or int(n) + int(tail) != size: fail()
  for i in 0..<size:
    if plain[i] == '\0': fail()
  result = newString(size)
  copyMem(addr result[0], addr plain[0], size)

proc envelopeSource*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, reader: EnvelopeReader): SecretSource =
  ## Bind expected identity at construction; use only as trusted broker source.
  ## Reader is called at use time, not when the grant is registered.
  if cipher == nil or keySource == nil or reader == nil: fail()
  discard metadata(reference, scope)
  result = proc(): string =
    var encoded: string
    try: encoded = reader()
    except CatchableError: fail()
    openEnvelope(cipher, reference, scope, keySource, encoded)

proc storeSecret*(cipher: SecretCipher, reference: SecretRef, scope: SecretScope,
    keySource: EnvelopeKeySource, value: string, writer: EnvelopeWriter): bool =
  ## The writer only receives ciphertext. Its atomicity, permissions, size
  ## limits and rollback policy are the trusted host storage contract.
  if writer == nil: fail()
  let encoded = sealSecret(cipher, reference, scope, keySource, value)
  try: result = writer(encoded)
  except CatchableError: fail()
