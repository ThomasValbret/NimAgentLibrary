## Portable AES-256 / GCM for bounded credential envelopes.
## FIPS 197 (2023), SP 800-38D (2007), 96-bit IV, 128-bit tag.
## No lookup tables indexed by secret bytes; no early tag comparison exit.
## Source-level precautions only: not a certified constant-time implementation.

type
  AesKey* = array[32, byte]
  AesNonce* = array[12, byte]
  AesTag* = array[16, byte]
  AesBlock = array[16, byte]
  RoundKeys = array[240, byte]

const
  MaxGcmData = 4096
  MaxGcmAad = 16384

proc clearBytes*[N: static[int]](value: var array[N, byte]) =
  ## Best effort: compiler, OS and caller copies are not covered.
  for i in 0..<N: value[i] = 0

func mask(bit: byte): byte {.inline.} =
  byte(255 * int(bit and 1'u8))

func xtime(x: byte): byte {.inline.} =
  byte((uint16(x) shl 1) and 255'u16) xor (0x1b'u8 and mask(x shr 7))

func mul8(a, b: byte): byte =
  var x = a
  var y = b
  for i in 0..<8:
    result = result xor (x and mask(y))
    x = xtime(x)
    y = y shr 1

func rot8(x: byte, n: int): byte {.inline.} =
  byte(((uint16(x) shl n) or (uint16(x) shr (8-n))) and 255'u16)

func subByte(x: byte): byte =
  # Multiplicative inverse x^254, with 0 mapping to 0; FIPS 197 affine map.
  let x2 = mul8(x, x)
  let x4 = mul8(x2, x2)
  let x8 = mul8(x4, x4)
  let x16 = mul8(x8, x8)
  let x32 = mul8(x16, x16)
  let x64 = mul8(x32, x32)
  let x128 = mul8(x64, x64)
  let y = mul8(mul8(mul8(x2,x4),mul8(x8,x16)),mul8(mul8(x32,x64),x128))
  y xor rot8(y,1) xor rot8(y,2) xor rot8(y,3) xor rot8(y,4) xor 0x63'u8

proc expandKey(key: AesKey): RoundKeys =
  for i in 0..<32: result[i] = key[i]
  var used = 32
  var rcon = 1'u8
  var word: array[4,byte]
  defer: clearBytes(word)
  while used < result.len:
    for i in 0..<4: word[i] = result[used-4+i]
    if used mod 32 == 0:
      let first = word[0]
      for i in 0..<3: word[i] = subByte(word[i+1])
      word[3] = subByte(first)
      word[0] = word[0] xor rcon
      rcon = xtime(rcon)
    elif used mod 32 == 16:
      for i in 0..<4: word[i] = subByte(word[i])
    for i in 0..<4:
      result[used] = result[used-32] xor word[i]
      inc used

proc encryptBlock(keys: RoundKeys, input: AesBlock): AesBlock =
  var state = input
  var shifted: AesBlock
  defer:
    clearBytes(state)
    clearBytes(shifted)
  for i in 0..<16: state[i] = state[i] xor keys[i]
  for round in 1..14:
    for col in 0..<4:
      for row in 0..<4:
        shifted[4*col+row] = subByte(state[4*((col+row) mod 4)+row])
    state = shifted
    if round != 14:
      for col in 0..<4:
        let i = col*4
        let a = state[i]
        let b = state[i+1]
        let c = state[i+2]
        let d = state[i+3]
        let total = a xor b xor c xor d
        state[i] = a xor total xor xtime(a xor b)
        state[i+1] = b xor total xor xtime(b xor c)
        state[i+2] = c xor total xor xtime(c xor d)
        state[i+3] = d xor total xor xtime(d xor a)
    for i in 0..<16: state[i] = state[i] xor keys[16*round+i]
  result = state

proc ghashBlock(y: var AesBlock, h: AesBlock, data: AesBlock) =
  # SP 800-38D Algorithm 1: multiply in GF(2^128), MSB-first.
  var x, z: AesBlock
  var v = h
  defer:
    clearBytes(x)
    clearBytes(z)
    clearBytes(v)
  for i in 0..<16: x[i] = y[i] xor data[i]
  for bit in 0..<128:
    let m = mask(x[bit div 8] shr (7-bit mod 8))
    for j in 0..<16: z[j] = z[j] xor (v[j] and m)
    let reduce = mask(v[15])
    for j in countdown(15,1):
      v[j] = (v[j] shr 1) or byte((uint16(v[j-1]) shl 7) and 255'u16)
    v[0] = (v[0] shr 1) xor (0xe1'u8 and reduce)
  y = z

proc ghashData(y: var AesBlock, h: AesBlock, data: string) =
  var offset = 0
  while offset < data.len:
    var chunk: AesBlock
    let n = min(16, data.len-offset)
    for i in 0..<n: chunk[i] = byte(ord(data[offset+i]))
    ghashBlock(y,h,chunk)
    clearBytes(chunk)
    offset += n

proc initialCounter(nonce: AesNonce): AesBlock =
  for i in 0..<nonce.len: result[i] = nonce[i]
  result[15] = 1

proc counterCrypt(keys: RoundKeys, nonce: AesNonce, input: string): string =
  var counter = initialCounter(nonce)
  var stream: AesBlock
  defer:
    clearBytes(counter)
    clearBytes(stream)
  result = newString(input.len)
  var offset = 0
  var index = 1'u32
  while offset < input.len:
    inc index # bounded by MaxGcmData; no counter wrap possible
    for i in 0..<4: counter[12+i] = byte((index shr (8*(3-i))) and 255'u32)
    stream = encryptBlock(keys,counter)
    let n = min(16,input.len-offset)
    for i in 0..<n:
      result[offset+i] = char(byte(ord(input[offset+i])) xor stream[i])
    offset += n

proc authenticationTag(keys: RoundKeys, nonce: AesNonce, aad, ciphertext: string): AesTag =
  var zero, y, lengths: AesBlock
  var h = encryptBlock(keys,zero)
  var tagMask = encryptBlock(keys,initialCounter(nonce))
  defer:
    clearBytes(h)
    clearBytes(y)
    clearBytes(tagMask)
  ghashData(y,h,aad)
  ghashData(y,h,ciphertext)
  let aBits = uint64(aad.len)*8'u64
  let cBits = uint64(ciphertext.len)*8'u64
  for i in 0..<8:
    lengths[i] = byte((aBits shr (8*(7-i))) and 255'u64)
    lengths[8+i] = byte((cBits shr (8*(7-i))) and 255'u64)
  ghashBlock(y,h,lengths)
  for i in 0..<16: result[i] = y[i] xor tagMask[i]

proc aesGcmSeal*(key: AesKey, nonce: AesNonce, aad, plaintext: string):
    tuple[ciphertext: string, tag: AesTag] =
  ## Internal primitive: caller must never reuse a nonce under the same key.
  if plaintext.len > MaxGcmData or aad.len > MaxGcmAad:
    raise newException(ValueError,"GCM input exceeds envelope bounds")
  var keys = expandKey(key)
  defer: clearBytes(keys)
  result.ciphertext = counterCrypt(keys,nonce,plaintext)
  result.tag = authenticationTag(keys,nonce,aad,result.ciphertext)

proc aesGcmOpen*(key: AesKey, nonce: AesNonce, aad, ciphertext: string,
    tag: AesTag, plaintext: var string): bool =
  ## Authenticate before CTR decryption. No unauthenticated output.
  for i in 0..<plaintext.len: plaintext[i] = '\0'
  plaintext.setLen(0)
  if ciphertext.len > MaxGcmData or aad.len > MaxGcmAad: return false
  var keys = expandKey(key)
  defer: clearBytes(keys)
  var expected = authenticationTag(keys,nonce,aad,ciphertext)
  defer: clearBytes(expected)
  var diff = 0'u8
  for i in 0..<16: diff = diff or (tag[i] xor expected[i])
  if diff != 0: return false
  plaintext = counterCrypt(keys,nonce,ciphertext)
  true
