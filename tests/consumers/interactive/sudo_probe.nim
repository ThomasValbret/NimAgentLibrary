## Exercise the terminal protocol against a test double without configuring a
## replacement sudo path in the public SDK. The production path is fixed.
include nimagent/core/sudo_auth
when isMainModule:
  when defined(linux):
    echo "authenticated=", authenticateWith(paramStr(1))
