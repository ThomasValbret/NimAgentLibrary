import std/[unittest, os, tempfiles, json, times]
import nimagent/memory

suite "Prospective memory":
  test "time trigger, cancel distinct from complete":
    let pm = newProspectiveMemory(checkIntervalMs = 1.0)
    let now = epochTime()
    discard pm.addTimeBasedIntention("i1", "remind me", now - 1.0, "remind")
    let fired = pm.checkAndTrigger(now)
    check fired.len == 1
    check fired[0].intention.status == psTriggered
    pm.cancelIntention("i1")
    check pm.getIntention("i1").status == psCancelled
    # cancel is not complete
    check pm.getIntention("i1").completedAt == 0.0

  test "persist and reload intentions":
    let dir = createTempDir("nimagent-pros-", "")
    defer: removeDir(dir)
    let path = dir / "pros.json"
    let pm = newProspectiveMemory()
    let now = epochTime()
    discard pm.addTimeBasedIntention("later", "follow up", now + 3600.0, "nudge")
    pm.saveToDisk(path)
    let pm2 = newProspectiveMemory()
    pm2.loadFromDisk(path)
    check pm2.getIntention("later").description == "follow up"
    check pm2.getPendingCount() == 1
