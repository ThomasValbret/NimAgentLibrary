import std/[os, json]
import nimagent

let path = paramStr(1)
let a = newOfflineAgent("mémo", systemPrompt = "Classer les pièces.")
if paramStr(2) == "save":
  discard a.session.appendMessage(userMsg("Pièce B-73"))
  a.session.setFact("decision", "requiert un justificatif")
  a.memory.saveToDisk(path)
  doAssert not parseFile(path).hasKey("workingMemory")
else:
  doAssert fileExists(path)
  let restored = loadHistoryFromDisk(path)
  let b = newOfflineAgent("mémo repris", memory = restored)
  doAssert b.session.systemPrompt == "Classer les pièces."
  doAssert b.session.entries.len == 1 and b.session.entries[0].message.content == "Pièce B-73"
  doAssert b.session.getFact("decision").len == 0
  echo "Message et prompt restaurés; fait de travail absent."
