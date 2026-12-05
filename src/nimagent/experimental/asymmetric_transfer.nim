## Optional application-layer public-key protection for arbitrary binary payloads.
## Explicitly imported and loaded by a trusted host; no link-time sodium dependency.
## No transport or Agent dependencies. Does not replace peer authentication/replay policy.
import std/[dynlib, os, strutils, sysrand]

const
  MaxTransferBytes* = 16_777_216
  MaxContextBytes = 256
  MaxPlainBytes = MaxTransferBytes+MaxContextBytes+32
  SealOverhead = 48
  MacBytes = 16
  NonceBytes = 24

type
  TransferCryptoError* = object of CatchableError
  TransferPublicKey* = array[32,byte]
  TransferPrivateKey* = distinct array[32,byte]
  TransferKeyPair* = object
    publicKey*: TransferPublicKey
    privateKey*: TransferPrivateKey
  SodiumInit = proc():cint {.cdecl.}
  KeypairProc = proc(pk,sk:pointer):cint {.cdecl.}
  SealProc = proc(c,m:pointer,n:culonglong,pk:pointer):cint {.cdecl.}
  SealOpenProc = proc(m,c:pointer,n:culonglong,pk,sk:pointer):cint {.cdecl.}
  BoxProc = proc(c,m:pointer,n:culonglong,nonce,pk,sk:pointer):cint {.cdecl.}
  SizeProc = proc():csize_t {.cdecl.}
  AsymmetricTransfer* = ref object
    library: LibHandle
    keypair: KeypairProc
    seal: SealProc
    sealOpen: SealOpenProc
    box,boxOpen: BoxProc

proc fail() {.noreturn.} =
  raise newException(TransferCryptoError,"Public-key transfer protection unavailable or authentication failed")

proc close*(c:AsymmetricTransfer) =
  if c!=nil and c.library!=nil:
    unloadLib(c.library)
    c.library=nil

proc symbol[T](lib:LibHandle,name:string):T =
  let p=symAddr(lib,name)
  if p==nil: fail()
  cast[T](p)

proc openAsymmetricTransfer*(trustedLibraryPath:string):AsymmetricTransfer =
  ## The path is fixed by the host, never remote input, environment discovery,
  ## automatic download or fallback. Trust the selected binary and dependencies.
  if not trustedLibraryPath.isAbsolute(): fail()
  let lib=loadLib(trustedLibraryPath)
  if lib==nil: fail()
  result=AsymmetricTransfer(library:lib)
  try:
    if symbol[SodiumInit](lib,"sodium_init")()<0: fail()
    for entry in [("crypto_box_publickeybytes",32),("crypto_box_secretkeybytes",32),
        ("crypto_box_noncebytes",NonceBytes),("crypto_box_macbytes",MacBytes),
        ("crypto_box_sealbytes",SealOverhead)]:
      if symbol[SizeProc](lib,entry[0])()!=csize_t(entry[1]): fail()
    result.keypair=symbol[KeypairProc](lib,"crypto_box_keypair")
    result.seal=symbol[SealProc](lib,"crypto_box_seal")
    result.sealOpen=symbol[SealOpenProc](lib,"crypto_box_seal_open")
    result.box=symbol[BoxProc](lib,"crypto_box_easy")
    result.boxOpen=symbol[BoxProc](lib,"crypto_box_open_easy")
  except CatchableError:
    result.close()
    fail()

proc ensure(c:AsymmetricTransfer) =
  if c==nil or c.library==nil: fail()

proc clearPrivateKey*(key:var TransferPrivateKey) =
  ## Best effort only; caller/compiler copies may persist.
  var p=cast[ptr array[32,byte]](addr key)
  for i in 0..<32: p[][i]=0

proc wipe(s:var string) =
  for i in 0..<s.len: s[i]='\0'
  s.setLen(0)

proc generateTransferKeyPair*(c:AsymmetricTransfer):TransferKeyPair =
  c.ensure()
  if c.keypair(addr result.publicKey,addr result.privateKey)!=0:
    result.privateKey.clearPrivateKey()
    fail()

proc prefix(mode,context:string):string =
  if context.len notin 1..MaxContextBytes or '\0' in context: fail()
  "NAT1:" & mode & ":" & $context.len & ":" & context

proc pack(mode,context,payload:string):string =
  if payload.len notin 1..MaxTransferBytes: fail()
  prefix(mode,context) & payload

proc unpack(mode,context,plain:string):string =
  let p=prefix(mode,context)
  if not plain.startsWith(p) or plain.len<=p.len or plain.len-p.len>MaxTransferBytes: fail()
  plain[p.len..^1]

proc sealForRecipient*(c:AsymmetricTransfer,recipient:TransferPublicKey,
    context,payload:string):string =
  ## Sealed box: sender needs only the public key. NO sender authentication.
  ## Appropriate for confidential trace delivery with separate source auth.
  c.ensure()
  var plain=pack("sealed",context,payload)
  defer: wipe(plain)
  result=newString(plain.len+SealOverhead)
  if c.seal(addr result[0],unsafeAddr plain[0],culonglong(plain.len),unsafeAddr recipient)!=0: fail()

proc openForRecipient*(c:AsymmetricTransfer,recipient:TransferKeyPair,
    context,ciphertext:string):string =
  c.ensure()
  if ciphertext.len notin (SealOverhead+1)..(MaxPlainBytes+SealOverhead): fail()
  var plain=newString(ciphertext.len-SealOverhead)
  defer: wipe(plain)
  if c.sealOpen(addr plain[0],unsafeAddr ciphertext[0],culonglong(ciphertext.len),
      unsafeAddr recipient.publicKey,unsafeAddr recipient.privateKey)!=0: fail()
  unpack("sealed",context,plain)

proc protectPeerFrame*(c:AsymmetricTransfer,recipient:TransferPublicKey,
    sender:TransferPrivateKey,context,payload:string):string =
  ## Authenticated box with pinned peer public keys. Random 192-bit nonce.
  ## Use distinct expected contexts for direction/channel/connection. The
  ## caller must reject replay, authenticate the connection and rotate keys.
  c.ensure()
  var plain=pack("peer",context,payload)
  defer: wipe(plain)
  var nonce:array[NonceBytes,byte]
  if not urandom(nonce): fail()
  result=newString(NonceBytes+MacBytes+plain.len)
  for i in 0..<NonceBytes: result[i]=char(nonce[i])
  if c.box(addr result[NonceBytes],unsafeAddr plain[0],culonglong(plain.len),
      addr nonce,unsafeAddr recipient,unsafeAddr sender)!=0: fail()

proc openPeerFrame*(c:AsymmetricTransfer,sender:TransferPublicKey,
    recipient:TransferPrivateKey,context,ciphertext:string):string =
  c.ensure()
  if ciphertext.len notin (NonceBytes+MacBytes+1)..(MaxPlainBytes+NonceBytes+MacBytes): fail()
  var plain=newString(ciphertext.len-NonceBytes-MacBytes)
  defer: wipe(plain)
  if c.boxOpen(addr plain[0],unsafeAddr ciphertext[NonceBytes],
      culonglong(ciphertext.len-NonceBytes),unsafeAddr ciphertext[0],
      unsafeAddr sender,unsafeAddr recipient)!=0: fail()
  unpack("peer",context,plain)
