## Shared input status and local buffer cleanup. No terminal or agent dependency.
type
  SecureInputStatus* = enum
    sisUnavailable, sisCancelled, sisAccepted, sisUnsafe

proc clearSecureInput*(value: var string) =
  ## Best effort for this local buffer, not for native/GC/OS copies.
  for i in 0..<value.len: value[i] = '\0'
  value.setLen(0)
