import std/[unittest, monotimes, times]
import nimagent/secrets/broker

const canary = "synthetic-secret-fixture"
proc scope(): SecretScope =
  SecretScope(sessionId: "session-a", provider: "provider-a",
    operation: "send", destination: "https://example.invalid/v1")

suite "Optional host credential broker":
  test "exact scope, reservation, and revocation":
    let b = newSecretBroker()
    let reference = secretRef("secret://provider/a")
    var reads, sends = 0
    var matched = false
    b.registerSecret(reference, scope(), 60, 1,
      proc(): string =
        inc reads
        return canary,
      proc(value: string): bool =
        inc sends
        matched = value == canary
        return matched)
    for i in 0..3:
      var wrong = scope()
      case i
      of 0: wrong.sessionId = "session-b"
      of 1: wrong.provider = "provider-b"
      of 2: wrong.operation = "other"
      else: wrong.destination = "https://other.invalid"
      check b.useSecret(reference, wrong) == surScopeDenied
    check reads == 0 and sends == 0
    check b.useSecret(reference, scope()) == surUsed
    check matched and reads == 1 and sends == 1
    check b.useSecret(reference, scope()) == surExhausted
    b.revokeSecret(reference)
    check b.useSecret(reference, scope()) == surUnavailable
    check reads == 1 and sends == 1

  test "expired grants do not resolve":
    let start = getMonoTime()
    var now = start
    let b = newSecretBroker(proc(): MonoTime = now)
    let reference = secretRef("secret://provider/b")
    var called = false
    b.registerSecret(reference, scope(), 1, 2,
      proc(): string =
        called = true
        return canary,
      proc(value: string): bool = true)
    now = start + initDuration(seconds = 1)
    check b.useSecret(reference, scope()) == surExpired
    check not called

  test "source and consumer failures return only fixed statuses and consume a use":
    let b = newSecretBroker()
    let a = secretRef("secret://source")
    let c = secretRef("secret://consumer")
    b.registerSecret(a, scope(), 60, 1,
      proc(): string = raise newException(ValueError, canary),
      proc(value: string): bool = true)
    b.registerSecret(c, scope(), 60, 1,
      proc(): string = canary,
      proc(value: string): bool = raise newException(ValueError, value))
    check b.useSecret(a, scope()) == surSourceFailed
    check b.useSecret(c, scope()) == surConsumerFailed
    check b.useSecret(a, scope()) == surExhausted
    check b.useSecret(c, scope()) == surExhausted

  test "reentrant revocation stops dispatch":
    let b = newSecretBroker()
    let reference = secretRef("secret://revoked")
    var sent = false
    b.registerSecret(reference, scope(), 60, 1,
      proc(): string =
        b.revokeSecret(reference)
        return canary,
      proc(value: string): bool =
        sent = true
        return true)
    check b.useSecret(reference, scope()) == surUnavailable
    check not sent

  test "invalid references and duplicate grants are refused":
    expect ValueError: discard secretRef("plaintext")
    let b = newSecretBroker()
    let reference = secretRef("secret://duplicate")
    let source: SecretSource = proc(): string = canary
    let consumer: SecretConsumer = proc(value: string): bool = true
    b.registerSecret(reference, scope(), 60, 1, source, consumer)
    expect ValueError:
      b.registerSecret(reference, scope(), 60, 1, source, consumer)
    check b.useSecret(reference, scope()) == surUsed
