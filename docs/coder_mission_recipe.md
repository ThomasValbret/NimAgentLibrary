# Recipe: coder mission with re-run oracle

> **Language.** This is the English translation. The French text in
> [`coder_mission_recipe.fr.md`](coder_mission_recipe.fr.md) is the reference if
> the two diverge.

Integrator recipe. It composes **existing** SDK primitives into a coding
mission that **forces an independent oracle after the last edit** and returns
that proof through publication and goal attainment. It adds no binary, no
product agent, no second runtime, and no new SDK test surface.

Prerequisites: Nim ≥ 2.4.0, Linux for discovery / candidate qualification,
offline or standard profile. Public imports used below:
`nimagent`, `nimagent/tools/work_tools`, `nimagent/workspace/candidate`,
`nimagent/discovery`, `nimagent/workspace/scopes`.

Related bricks: [repo composition (C3)](repo_composition_recipe.md),
[work tools / edit families](work_tools.md#choosing-and-changing-the-edit-format),
[candidate contract](contracts/candidate.md),
[goals / D1 / D2](autonomy_goals.md).

## 1. File mandate and edit families

Bind a host mandate on the checkout the agent may mutate. Choose one edit
family for the mission (`esExact`, `esPatch`, or `esHashline`). The model
always sees a single `workEdit`; the host selects the family.

```nim
import nimagent
import nimagent/tools/work_tools

let storage = newFileStorageBackend(trialDir / "storage", "coder-mission",
  syncPolicy = sspFsync)   # required for publishCandidate
let session = newSession(storage = storage)
var config = defaultConfig()
config.enableTracing = false
config.workspaceRoot = workspace
let agent = newAgent(provider, offline = provider == nil, session = session,
  storage = storage, config = config)
let editor = agent.bindWorkTools(workspace, @["src/prog.nim"], esExact,
  stateDir = trialDir / "work-state")
# Optional mid-mission switch between runs:
# editor.selectEditStrategy(agent, esPatch)
```

`modifiableFiles` is the write mandate. Add `readableFiles` /
`readablePrefixes` when reads must extend beyond those paths. Approved
commands (`approvedCommand`) stay host-declared identifiers — never a free
shell.

## 2. Repository context (C3)

Assemble decision context with the existing C3 recipe: scopes → C1 index →
pins → `prepareContext` / `ContextManifest`. Do not invent a second composer.

```nim
import nimagent/discovery
import nimagent/workspace/scopes

let auth = newWorkspaceScopes(ScopePolicy(
  mode: singleRoot,
  roots: @[FileGrant(root: workspace,
    operations: {discover, FileOperation.readFile})]))
auth.bindSession(agent.session)
let idx = newDiscoveryIndex(auth, workspace)
discard idx.prepare("coder-mission")
let hits = idx.search(symbol, "prog.answer", maxResults = 8)
var request = contextRequest(idx.passageStore(),
  "Repair prog.answer so the fixture compiles", 4096,
  allowedScopes = @[workspace])
if hits.hits.len > 0:
  request.pinnedFragments = @[hits.hits[0].exactPin()]
let prepared = request.prepareContext()
doAssert prepared.ok
```

Full segment order, budgets, and limits:
[repo_composition_recipe.md](repo_composition_recipe.md).

## 3. Mission briefing (D2) and model tools (D1)

Start the durable goal with D1 opt-in. Reconstruct the bounded D2 briefing
from `_nimagent.goals` and, when assembling prompts, pass the rendered text
as `DecisionContextRequest.missionBriefing` (E1 invariant prefix).

```nim
installMissionModelTools(agent)   # registers tools; still inactive by default

var start = defaultGoalStartOptions()
start.enableModelMissionTools = true
start.successCriteria = "Independent compile oracle passed on the final candidate tree"
start.constraints = @[
  "offline / stubbed provider only for this recipe",
  "oracle = compile or test of the target project",
  "never treat model self-evaluation as success"
]
# verifier assigned in §5 after the oracle proof exists, or upfront as a closure
# that reads the journal for jekStepVerified.
let goal = agent.startGoal("Make the fixture program compile", start)

let briefing = reconstructMissionBriefing(agent, goal.id)
let briefingText = renderMissionBriefing(briefing)
# request.missionBriefing = briefingText   # when preparing inference context
```

Without `enableModelMissionTools = true`, D1 tools remain refused even after
`installMissionModelTools`.

## 4. Edit → candidate → oracle after last edit → publish

Operational order on a disposable trial:

1. Pin the destination repository and base commit (`HEAD^{commit}`).
2. `prepareCandidate` into an **independent** workspace (not inside the
   destination tree). Name the required check (`"oracle"`).
3. Perform the **last edit** on that candidate workspace (via `workEdit` under
   the mandate, or an equivalent host-applied change the mandate would allow).
4. **Re-run the independent oracle** through `verifyCandidate` on the final
   tree. The oracle must compile or test the target project. It must not ask
   the model whether the change “looks good”.
5. `publishCandidate` with that proof (open fsync journal, authorized
   `refs/nimagent/candidates/…` ref).

```nim
import nimagent/workspace/candidate
import nimagent/workspace/fingerprint

const PublishRef = "refs/nimagent/candidates/coder-mission-demo"

let base = runGit(repo, ["rev-parse", "HEAD"]).output.strip()
let candidate = prepareCandidate(repo, base, trialDir / "workspace",
  @["src/prog.nim"], publishRef = PublishRef,
  requiredChecks = @["oracle"])

# Last edit on the candidate tree (example: Exact-family content fix).
writeFile(candidate.workspace / "src" / "prog.nim",
  "proc answer*(): int = 42\necho answer()\n")

proc compileOracle(projection: string): bool =
  ## Independent toolchain check. Compiler scratch must stay outside `projection`.
  let outDir = createTempDir("coder-oracle-", "")
  defer: removeDir(outDir)
  let run = runSubprocessArgv(
    "nim",
    @["c", "--hints:off", "--warnings:off",
      "-o:" & (outDir / "prog"),
      projection / "src" / "prog.nim"],
    timeoutMs = 60_000)
  run.exitCode == 0 and not run.timedOut and not run.launchFailed

# Oracle AFTER the last edit — this is the proof the recipe forces.
let proof = candidate.verifyCandidate(agent.journal, "oracle", compileOracle)
doAssert proof.passed, proof.reason

let receipt = candidate.publishCandidate(agent.journal, proof)
doAssert receipt.published, receipt.reason
```

`verifyCandidate` materializes a private projection of the candidate bytes,
runs the oracle on that projection, and journals `jekStepVerified` with the
tree id, check name, and pass/fail. A mutation during verification invalidates
the proof. Publication requires the latest successful check(s) on that same
tree and the current proof `eventId`.

## 5. Goal verifier tied to the oracle proof

`gaFinalAnswerReceived` is not success. Wire `GoalVerifier` to the independent
proof (and, when useful, the publication receipt), then advance the goal.
`gaVerifiedSuccess` is the **normal terminal**.

```nim
let oracleProofId = proof.eventId
let publishedCommit = receipt.commit

start.verifier = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
  for ev in a.journal.events:
    if ev.kind == jekStepVerified and
        ev.eventId == oracleProofId and
        ev.attributes{"name"}.getStr == "oracle" and
        ev.attributes{"passed"}.getBool and
        ev.attributes{"candidate"}.getStr.len > 0:
      return GoalCheckOutcome(
        passed: true,
        detail: "oracle proof " & oracleProofId & " ; published " & publishedCommit,
        proofRefs: @[oracleProofId, publishedCommit])
  GoalCheckOutcome(detail: "oracle proof not yet in journal")

let progress = agent.advanceGoalSync(goal.id, GoalAdvanceOptions(verifier: start.verifier))
doAssert progress.attainment == gaVerifiedSuccess
```

If the verifier runs before the oracle, it must return a non-passing outcome
(progress / needs information) — never invent success from model text.

## 6. Offline execution outline

Qualification for this recipe is a **recorded offline run**, not a new SDK
test:

1. Create a disposable Git fixture (small Nim program that fails to compile).
2. Use a stubbed / scripted provider (zero paid model calls).
3. Follow §§1–5 with a **real local oracle** (`nim c` on the fixture).
4. Record command, stdout excerpt, proof `eventId`, published commit, and
   `gaVerifiedSuccess` in [qa/coder_mission_recipe.md](qa/coder_mission_recipe.md).

## 7. Known limits

- Candidate + discovery qualification is Linux-oriented (same as C3 / candidate
  contract).
- `publishCandidate` needs an open durable journal with `sspFsync`.
- The oracle is the host’s responsibility: choose compile, test, or both; keep
  compiler scratch outside the verification projection.
- This recipe does not ship a product coding agent. Applications under
  `examples/` may illustrate assemblies; they are not this lot’s deliverable.
- No second journal: proofs live in the existing execution journal and Git refs.

## 8. What this lot does not add

No new runtime loop, no new goal state machine, no new SDK test file, no
version bump, no paid campaign. Composition of APIs already mapped in
[sdk_capabilities.md](sdk_capabilities.md).
