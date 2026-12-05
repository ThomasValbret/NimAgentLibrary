## Standalone Nim known-answer and envelope tests, no SSL or Python.
import std/[strutils, unittest]
import nimagent/secrets/[crypto_gcm, envelope, broker]

proc hex(data: openArray[byte]): string =
  for x in data: result.add(toHex(x,2).toLowerAscii())
proc bytesHex(data: string): string =
  for c in data: result.add(toHex(ord(c),2).toLowerAscii())

suite "Portable AES-256-GCM":
  test "known answers: zero key, zero 96-bit IV, empty and one-block payload":
    var key: AesKey
    var nonce: AesNonce
    let empty = aesGcmSeal(key,nonce,"","")
    check hex(empty.tag) == "530f8afbc74536b9a963b4f1c4cb738b"
    let plain = repeat('\0',16)
    let sealed = aesGcmSeal(key,nonce,"",plain)
    check bytesHex(sealed.ciphertext) == "cea7403d4d606b6e074ec5d3baf39d18"
    check hex(sealed.tag) == "d0d1c8a799996bf0265b98b5d48ab919"
    var opened: string
    check aesGcmOpen(key,nonce,"",sealed.ciphertext,sealed.tag,opened)
    check opened == plain
    check aesGcmOpen(key,nonce,"",empty.ciphertext,empty.tag,opened)
    check opened.len == 0
  test "NIST GCM-AES256 96-bit IV, nonempty AAD, partial final block":
    const keyHex = "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308"
    const ivHex = "cafebabefacedbaddecaf888"
    const aadHex = "feedfacedeadbeeffeedfacedeadbeefabaddad2"
    const ptHex = "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39"
    const ctHex = "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662"
    var key: AesKey
    var nonce: AesNonce
    for i in 0..<key.len: key[i] = byte(parseHexInt(keyHex[2*i..2*i+1]))
    for i in 0..<nonce.len: nonce[i] = byte(parseHexInt(ivHex[2*i..2*i+1]))
    let aad = parseHexStr(aadHex)
    let plain = parseHexStr(ptHex)
    let sealed = aesGcmSeal(key,nonce,aad,plain)
    check bytesHex(sealed.ciphertext) == ctHex
    check hex(sealed.tag) == "76fc6ece0f4e1768cddf8853bb2d551b"
    var opened = "old value"
    check not aesGcmOpen(key,nonce,aad & "x",sealed.ciphertext,sealed.tag,opened)
    check opened.len == 0
    check aesGcmOpen(key,nonce,aad,sealed.ciphertext,sealed.tag,opened)
    check opened == plain
  test "compiled key and runtime key interoperate with versioned envelope":
    const fixtureKey = "0123456789abcdef0123456789abcdef"
    let embedded = embeddedKeySource(fixtureKey)
    let external: EnvelopeKeySource = proc(): string = fixtureKey
    let cipher = newSecretCipher()
    let refId = secretRef("secret://example")
    let scope = SecretScope(sessionId:"s",provider:"p",operation:"send",destination:"d")
    let encoded = cipher.sealSecret(refId,scope,embedded,"fixture")
    var matched = false
    let broker = newSecretBroker()
    broker.registerSecret(refId,scope,60,1,
      cipher.envelopeSource(refId,scope,external,proc(): string = encoded),
      proc(value: string): bool =
        matched = value == "fixture"
        matched)
    check broker.useSecret(refId,scope) == surUsed
    check matched
    check generateSecretKey().len == 32
