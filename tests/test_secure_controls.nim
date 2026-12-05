import std/[options, strutils, unittest, terminal]
import nimagent
import nimagent/controls/declarations
import nimagent/secrets/enrollment
import nimagent/cli/[agentcli, secure_terminal]

const canary = "synthetic-credential-canary"
suite "Dedicated local secure controls":
  test "module declares names independently; ordinary dispatch cannot enroll":
    var reads, stores = 0
    var matched = false
    let m = secretModule(@["API_KEY"], proc(a: Agent, name, value: string): bool =
      inc stores
      matched = name == "API_KEY" and value == canary
      matched)
    let catalog = moduleCatalog(m)
    check catalog.len == 1 and catalog[0].secureInput
    check catalog[0].choices == @["API_KEY"]
    let a = newAgent("local", offline=true, config=AgentConfig(control: some(
      ControlPolicy(modes: {cmInteractive, cmArguments}, modules: @[m]))))
    let reader: SecureInputReader = proc(value: var string): SecureInputStatus =
      inc reads
      value = canary
      sisAccepted
    check a.controlCatalog(cmArguments).len == 0
    check "/secret API_KEY" in a.cliHelpText
    expect ValueError: discard waitFor a.invokeControl("secret", "API_KEY", cmInteractive)
    expect ValueError: discard a.invokeSecureControl("secret", "API_KEY extra", reader)
    check reads == 0 and stores == 0
    check a.session.tryAcquireSessionRun("busy")
    expect ValueError: discard a.invokeSecureControl("secret", "API_KEY", reader)
    a.session.releaseSessionRun("busy")
    check reads == 0 and stores == 0
    check a.invokeSecureControl("secret", "API_KEY", reader) == "Secret accepted by host"
    check matched and reads == 1 and stores == 1
    check a.session.entries.len == 0
  test "cancel, failures and disabled channels do not leak callback errors":
    var stores = 0
    let m = secretModule(@["KEY"], proc(a: Agent, name, value: string): bool =
      inc stores
      raise newException(ValueError, value))
    let a = newAgent("local", offline=true, config=AgentConfig(control: some(
      ControlPolicy(modes: {cmInteractive}, modules: @[m]))))
    let cancelled: SecureInputReader = proc(value: var string): SecureInputStatus =
      value = canary
      sisCancelled
    let accepted: SecureInputReader = proc(value: var string): SecureInputStatus =
      value = canary
      sisAccepted
    check a.invokeSecureControl("secret", "KEY", cancelled) == "Secure input cancelled"
    check stores == 0
    check a.invokeSecureControl("secret", "KEY", accepted) == "Secret rejected by host"
    check stores == 1
    let headless = newAgent("headless", offline=true, config=AgentConfig(control: some(
      ControlPolicy(modes: {cmEmbedded}, modules: @[m]))))
    expect ValueError: discard headless.invokeSecureControl("secret", "KEY", accepted)
    check stores == 1
    let unsafeReader: SecureInputReader = proc(value: var string): SecureInputStatus = sisUnsafe
    expect SecureInputUnsafeError: discard a.invokeSecureControl("secret", "KEY", unsafeReader)
  test "native reader refuses redirected input":
    if not stdin.isatty() or not stderr.isatty():
      var value = canary
      check readSecureTerminal(value) == sisUnavailable
      check value.len == 0
