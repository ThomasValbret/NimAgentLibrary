## Optional composition of the independent enrollment and envelope modules.
import ../core/runtime
import ../memory/session
import ../controls/declarations
import ./[enrollment, envelope]

type EncryptedEnrollment* = object
  name*: string
  reference*: SecretRef
  scope*: SecretScope
  keySource*: EnvelopeKeySource
  writer*: EnvelopeWriter

proc encryptedSecretModule*(cipher: SecretCipher, bindings: seq[EncryptedEnrollment]): ControlModule =
  ## Exact session and scope are chosen by the trusted host. No implicit
  ## grant, key lookup, storage path or provider configuration.
  if cipher == nil: raise newException(ValueError, "Missing secret cipher")
  let approved = @bindings
  var names: seq[string]
  for item in approved:
    if item.keySource == nil or item.writer == nil:
      raise newException(ValueError, "Missing secret storage binding")
    names.add(item.name)
  secretModule(names, proc(agent: Agent, name, value: string): bool =
    for item in approved:
      if item.name != name: continue
      if agent.session.sessionId != item.scope.sessionId: return false
      return cipher.storeSecret(item.reference, item.scope, item.keySource, value, item.writer)
    false)
