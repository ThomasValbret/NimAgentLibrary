## Independent public consumer: durable reservations cannot be reset by fresh handles.
import std/[os, tempfiles]
import nimagent

proc main() =
  let root = createTempDir("wave2-Q-budget-", "")
  defer: removeDir(root)
  let storage = newFileStorageBackend(root, "Q-budget", syncPolicy = sspFsync)
  let session = newSession(storage = storage, sessionId = "Q-budget")
  let first = newAgent(offline = true, session = session, config = AgentConfig(enableTracing: false))
  first.toolCallBudget = newProviderSendRegistry(2)
  first.ensureProviderSendRegistry()
  doAssert first.toolCallBudget.tryReservePost("already-consumed") == psrReservedNew
  storage.close()
  let reopened = newFileStorageBackend(root, "Q-budget", syncPolicy = sspFsync)
  defer: reopened.close()
  let second = newAgent(offline = true, session = recoverSession(reopened, "Q-budget"),
    config = AgentConfig(enableTracing: false))
  # An innocent new controller requests a larger ceiling; durable authority wins.
  second.toolCallBudget = newProviderSendRegistry(5)
  second.ensureProviderSendRegistry()
  doAssert second.toolCallBudget.maxPosts == 2, "persisted ceiling must not grow on reopen"
  doAssert second.toolCallBudget.hasReservation("already-consumed"), "durable consumed quota must survive a fresh registry"
  doAssert second.toolCallBudget.tryReservePost("last-slot") == psrReservedNew
  doAssert second.toolCallBudget.tryReservePost("must-refuse") == psrExhausted
  echo "PASS shared runtime contracts"

main()
