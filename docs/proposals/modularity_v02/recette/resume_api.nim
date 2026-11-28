import std/[os, sequtils]
import nimagent

doAssert not dirExists(paramStr(2))
let db = newFileStorageBackend(paramStr(1), "lecture")
doAssert db.hasStoredState()
let s = recoverSession(db, "lecture")
let j = recoverJournal(s.sessionId, db)
let a = newOfflineAgent("inspecteur", session = s, journal = j)
let id = a.session.getFact("run-verifie")
doAssert id.len > 0 and a.session.sessionId == "lecture"
doAssert a.session.entries.anyIt(it.messageId == s.getFact("entree-verifiee") and it.message.role == Role.Assistant and it.message.content == "notice validée")
doAssert a.journal.events.anyIt(it.sessionId == "lecture" and it.runId == id and it.kind == jekRunCompleted)
db.close()
echo "Session et terminal corrélés retrouvés sans mémoire de corpus."
