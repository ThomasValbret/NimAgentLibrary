## Lot D4: one projection test on a lease fixture. Nothing else.
import std/[json, os, strutils, tempfiles, unittest]
import ../src/nimagent
import ../src/nimagent/scheduler
import ../src/nimagent/utils/platform

type
  FakeClock = ref object
    ms*: int64

proc clockProc(c: FakeClock): ScheduleClockProc =
  result = proc(): int64 = c.ms

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 4

suite "D4 schedule projection":
  test "projects missions, leases, age, and next due from fixture":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_d4_proj_", "")
      defer: removeDir(root)
      let store = newFileStorageBackend(root / "store", "sess_d4", syncPolicy = sspFsync)
      defer: store.close()
      let agent = newAgent(offline = true, storage = store, config = cfg())
      let clock = FakeClock(ms: 1_000_000)
      let ttl = DefaultLeaseTtlMs
      let scheduleId = "sched_fixture_d4"
      let goalId = "goal_fixture_d4"
      let nextDue = clock.ms + 15_000
      let leaseExpires = clock.ms + ttl - 5_000  # written 5s ago under ttl
      let board = %*{
        "schemaVersion": ScheduleBoardSchemaVersion,
        "entries": {
          scheduleId: {
            "id": scheduleId,
            "goalId": goalId,
            "intervalMs": 60_000,
            "nextDueAtMs": nextDue,
            "deadlineMs": 0,
            "maxAdvances": 0,
            "advancesUsed": 0,
            "envelope": {
              "maxInferences": 0,
              "maxProviderPosts": 0,
              "inferencesUsed": 0,
              "providerPostsUsed": 0,
              "costPerExecution": 1,
              "costCeiling": 100,
              "costUsed": 0
            },
            "state": $seActive,
            "suspensionReason": "",
            "resumeCondition": "",
            "lastLease": {
              "ownerId": "owner_fixture",
              "epoch": 2,
              "expiresAtMs": leaseExpires
            },
            "createdAtMs": clock.ms - 60_000,
            "updatedAtMs": clock.ms - 5_000
          }
        }
      }
      agent.session.setFact(SchedulesFact, $board)

      # Plant on-disk lease fixture (same as lastLease).
      ensureLeasesDir(store)
      let leasePath = leasePath(store, scheduleId)
      writeFile(leasePath, $leaseToJson(ScheduleLeaseInfo(
        ownerId: "owner_fixture",
        epoch: 2,
        expiresAtMs: leaseExpires
      )))

      let proj = projectSchedules(agent, clockProc(clock), leaseTtlMs = ttl)
      check proj.atMs == clock.ms
      check proj.leaseTtlMs == ttl
      check proj.rows.len == 1
      let row = proj.rows[0]
      check row.scheduleId == scheduleId
      check row.goalId == goalId
      check row.state == seActive
      check row.nextDueAtMs == nextDue
      check row.dueInMs == 15_000
      check row.leasePresence == slpLive
      check row.leaseFromDisk
      check row.leaseOwnerId == "owner_fixture"
      check row.leaseEpoch == 2
      check row.leaseExpiresAtMs == leaseExpires
      check row.leaseAgeMs == 5_000

      let text = renderScheduleProjection(proj)
      check "atMs=1000000" in text
      check "scheduleId=" & scheduleId in text
      check "goalId=" & goalId in text
      check "state=active" in text
      check "nextDueAtMs=" & $nextDue in text
      check "dueInMs=15000" in text
      check "leasePresence=live" in text
      check "leaseAgeMs=5000" in text
      check "leaseOwnerId=owner_fixture" in text

      # Same inputs → identical rendered text (stable / diffable).
      let again = renderScheduleProjection(
        projectSchedules(agent, clockProc(clock), leaseTtlMs = ttl))
      check again == text
