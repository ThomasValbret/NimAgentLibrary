import std/strutils

const Sha256K: array[64, uint32] = [
  0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
  0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
  0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
  0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
  0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
  0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
  0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
  0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
  0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
  0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
  0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
  0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
  0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
  0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
  0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
  0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32
]

proc rotr32(x: uint32, n: uint32): uint32 {.inline.} =
  (x shr n) or (x shl (32'u32 - n))

proc sha256Hex*(data: string): string =
  ## Pure-Nim FIPS 180-4 SHA-256 hex digest for portable artifact/input fingerprinting.
  var h0 = 0x6a09e667'u32
  var h1 = 0xbb67ae85'u32
  var h2 = 0x3c6ef372'u32
  var h3 = 0xa54ff53a'u32
  var h4 = 0x510e527f'u32
  var h5 = 0x9b05688c'u32
  var h6 = 0x1f83d9ab'u32
  var h7 = 0x5be0cd19'u32

  let bitLen = uint64(data.len) * 8'u64
  var msg = newSeq[byte](data.len + 1)
  for i in 0 ..< data.len:
    msg[i] = byte(ord(data[i]))
  msg[data.len] = 0x80'u8
  while (msg.len mod 64) != 56:
    msg.add(0'u8)
  for shift in countdown(56, 0, 8):
    msg.add(byte((bitLen shr uint64(shift)) and 0xff'u64))

  var w: array[64, uint32]
  var chunkIdx = 0
  while chunkIdx < msg.len:
    for i in 0 ..< 16:
      let base = chunkIdx + i * 4
      w[i] = (uint32(msg[base]) shl 24) or
             (uint32(msg[base + 1]) shl 16) or
             (uint32(msg[base + 2]) shl 8) or
             uint32(msg[base + 3])
    for i in 16 ..< 64:
      let s0 = rotr32(w[i - 15], 7) xor rotr32(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = rotr32(w[i - 2], 17) xor rotr32(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1

    var a = h0; var b = h1; var c = h2; var d = h3
    var e = h4; var f = h5; var g = h6; var h = h7
    for i in 0 ..< 64:
      let s1 = rotr32(e, 6) xor rotr32(e, 11) xor rotr32(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let temp1 = h + s1 + ch + Sha256K[i] + w[i]
      let s0 = rotr32(a, 2) xor rotr32(a, 13) xor rotr32(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let temp2 = s0 + maj
      h = g; g = f; f = e; e = d + temp1
      d = c; c = b; b = a; a = temp1 + temp2

    h0 += a; h1 += b; h2 += c; h3 += d
    h4 += e; h5 += f; h6 += g; h7 += h
    chunkIdx += 64

  result = newStringOfCap(64)
  for word in [h0, h1, h2, h3, h4, h5, h6, h7]:
    result.add(toHex(BiggestInt(word), 8).toLowerAscii())

proc lineAnchor*(number: int, line: string): string =
  ## Edition-bound line locator; the complete file revision remains mandatory.
  $number & ":" & sha256Hex(line)[0..<8]
