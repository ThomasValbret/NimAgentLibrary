## Run "write" and "read" in separate processes against the same directory.
import std/os
import nimagent

let dir = paramStr(1)
let storage = newFileStorageBackend(dir, "catalog")
let session = recoverSession(storage, "catalog", "Check editions.")
let snapshot = dir / "history.json"
case paramStr(2)
of "write":
  doAssert session.entries.len == 0
  let agent = newAgent("catalog", session = session, offline = true, executionMode = emDirect, config = defaultConfig())
  discard session.appendMessage(userMsg("Check B-73"))
  session.setFact("edition", "2026A")
  agent.memory.saveToDisk(snapshot)
of "read":
  let history = loadHistoryFromDisk(snapshot)
  doAssert history.session.sessionId == session.sessionId
  doAssert history.session.systemPrompt == "Check editions."
  doAssert history.messages.len == 1 and history.messages[0].content == "Check B-73"
  doAssert history.session.getFact("edition") == ""
  doAssert session.entries.len == 1 and session.entries[0].message.content == "Check B-73"
  doAssert session.getFact("edition") == "2026A"
else:
  quit("Expected write or read", 64)
storage.close()
