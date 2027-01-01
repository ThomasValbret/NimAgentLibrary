## Direction-specific, pinned libsodium keys. No library is loaded on import.
import std/[strutils, os]
import ../experimental/asymmetric_transfer
export asymmetric_transfer

type
  PeerKeys* = ref object
    sodium: AsymmetricTransfer
    local: TransferPrivateKey
    peer: TransferPublicKey
  RemoteCrypto* = object
    incoming*, outgoing*: PeerKeys

proc peerKeys*(sodium: AsymmetricTransfer, local: TransferPrivateKey,
    peer: TransferPublicKey): PeerKeys =
  if sodium == nil or peer == default(TransferPublicKey) or
      cast[TransferPublicKey](local) == default(TransferPublicKey):
    raise newException(ValueError, "Pinned keys required")
  PeerKeys(sodium: sodium, local: local, peer: peer)

proc peerKeysFromEnv*(sodium: AsymmetricTransfer, privateEnv, peerEnv: string): PeerKeys =
  proc key(name: string): TransferPublicKey =
    let raw = getEnv(name)
    if raw.len != 64 or not raw.allCharsInSet(HexDigits):
      raise newException(ValueError, "Expected a 32-byte key encoded as hex")
    for i in 0..<32: result[i] = byte(parseHexInt(raw[2*i..2*i+1]))
  peerKeys(sodium, TransferPrivateKey(key(privateEnv)), key(peerEnv))

proc duplex*(keys: PeerKeys): RemoteCrypto =
  if keys == nil: raise newException(ValueError, "Missing peer keys")
  RemoteCrypto(incoming: keys, outgoing: keys)

proc protect*(keys: PeerKeys, context, payload: string): string =
  if keys == nil: return payload
  keys.sodium.protectPeerFrame(keys.peer, keys.local, context, payload)

proc unprotect*(keys: PeerKeys, context, payload: string): string =
  if keys == nil: return payload
  keys.sodium.openPeerFrame(keys.peer, keys.local, context, payload)
