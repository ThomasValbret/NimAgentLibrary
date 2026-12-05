import std/[os, strutils, unittest]
import nimagent/experimental/asymmetric_transfer

suite "Optional public-key protection":
  test "no automatic library discovery or fallback":
    expect TransferCryptoError:
      discard openAsymmetricTransfer("relative-library")
    expect TransferCryptoError:
      discard sealForRecipient(nil,default(TransferPublicKey),"trace","payload")

  if getEnv("NIMAGENT_TEST_SODIUM_PATH").len>0:
    test "real backend: recipient only, peer authenticity, domain and tampering":
      let c=openAsymmetricTransfer(getEnv("NIMAGENT_TEST_SODIUM_PATH"))
      defer: c.close()
      var alice=c.generateTransferKeyPair()
      var bob=c.generateTransferKeyPair()
      var other=c.generateTransferKeyPair()
      defer:
        alice.privateKey.clearPrivateKey()
        bob.privateKey.clearPrivateKey()
        other.privateKey.clearPrivateKey()
      const payload="USER_PROMPT_AND_REPLY_CANARY"
      let sealed=c.sealForRecipient(bob.publicKey,"trace/session",payload)
      check payload notin sealed
      check sealed!=c.sealForRecipient(bob.publicKey,"trace/session",payload)
      check c.openForRecipient(bob,"trace/session",sealed)==payload
      expect TransferCryptoError:
        discard c.openForRecipient(other,"trace/session",sealed)
      expect TransferCryptoError:
        discard c.openForRecipient(bob,"different/session",sealed)
      var damaged=sealed
      damaged[^1]=char(ord(damaged[^1]) xor 1)
      expect TransferCryptoError:
        discard c.openForRecipient(bob,"trace/session",damaged)
      let frame=c.protectPeerFrame(bob.publicKey,alice.privateKey,"control/client-to-host/1",payload)
      check payload notin frame
      check frame!=c.protectPeerFrame(bob.publicKey,alice.privateKey,"control/client-to-host/1",payload)
      check c.openPeerFrame(alice.publicKey,bob.privateKey,"control/client-to-host/1",frame)==payload
      expect TransferCryptoError:
        discard c.openPeerFrame(other.publicKey,bob.privateKey,"control/client-to-host/1",frame)
      expect TransferCryptoError:
        discard c.openPeerFrame(alice.publicKey,bob.privateKey,"control/host-to-client/1",frame)
      var altered=frame
      altered[0]=char(ord(altered[0]) xor 1)
      expect TransferCryptoError:
        discard c.openPeerFrame(alice.publicKey,bob.privateKey,"control/client-to-host/1",altered)
      c.close()
      expect TransferCryptoError:
        discard c.openPeerFrame(alice.publicKey,bob.privateKey,"control/client-to-host/1",frame)
  else:
    echo "Optional sodium backend not provisioned; real crypto test not run."
