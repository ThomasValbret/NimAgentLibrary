"""Financial and recovery boundary for the fixed 550 qualification."""
from __future__ import annotations

from collections import Counter
from contextlib import ExitStack, nullcontext

from campaign import atomic_json, private_subdirectory
from campaign_budget import Ledger, cost
from campaign_plan import sha256
from transport_550_episode import Episode, TERMINAL, continuation, initial, interactive, ledger_rows
from transport_550_plan import ALIASES, CONTEXT, OUTPUT, require


class BlockLedger(Ledger):
    """Durably fence the entire block. The campaign lock gives it one owner.

    Only Gateway.reserve debits physical POSTs. This commitment checks the
    full remaining block against the same caps and creates a restart fence in
    the same SQLite transaction. A new process never inherits that permission.
    """
    def hold_block(self, block, jobs):
        limits, counts = Counter(), Counter()
        for job in jobs:
            lane = self.lanes[job["lane_id"]]
            limits[lane["id"]] += job["max_posts"] * cost(lane, CONTEXT, OUTPUT)
            counts[lane["id"]] += job["max_posts"]
        with self._transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS blocks (
                block_id TEXT PRIMARY KEY, admitted INTEGER NOT NULL,
                reserved_usd_micros INTEGER NOT NULL, planned_posts INTEGER NOT NULL)""")
            if db.execute("SELECT 1 FROM blocks WHERE block_id=?", (block["id"],)).fetchone():
                return "interrupted"
            existing = self._rows(db)
            ids = {job["id"] for job in jobs}
            require(not any(row["job_id"] in ids for row in existing), "posts_without_block_fence")
            used, existing_counts = Counter(), Counter()
            for row in existing:
                used[row["lane_id"]] += (row["charged_usd_micros"] if row["charged_usd_micros"] is not None
                                        else row["reserved_usd_micros"])
                existing_counts[row["lane_id"]] += 1
            ceiling = min(self.plan["budget_usd_micros"], self.plan["provider_budgets_usd_micros"]["ollama"])
            admitted = (sum(used.values()) + sum(limits.values()) <= ceiling and
                        len(existing) + sum(counts.values()) <= self.plan["max_posts"] and
                        all(used[k] + v <= self.lanes[k]["budget_usd_micros"] and
                            existing_counts[k] + counts[k] <= self.lanes[k]["max_posts"]
                            for k, v in limits.items()) and
                        not any(row["status"] == "auth_failed" for row in existing))
            db.execute("INSERT INTO blocks VALUES(?, ?, ?, ?)",
                       (block["id"], admitted, sum(limits.values()) if admitted else 0, sum(counts.values())))
        return "admitted" if admitted else "budget_refused"

    def commitments(self):
        with self._transaction(write=False) as db:
            return [dict(row) for row in db.execute("SELECT * FROM blocks ORDER BY rowid")]


def empty(ledger, job, status, reason):
    return dict(job=job["id"], status=status, layer="host", reason=reason,
                effects=None, turns=[], attempts=ledger_rows(ledger.close_job(job["id"])))


def support(job, model, profile, availability):
    if not availability[model]["available"]:
        return ("blocked", "model_unavailable")
    row = profile[model]
    if row["digest"] != availability[model]["model_digest"]:
        return ("blocked", "model_identity_changed")
    policy = "false" if job["arm"] == "false" else "omit"
    if not row[policy]:
        return ("incompatible", "think_profile_unsupported")
    if job["phase"] == "D" and not row["thinking"]:
        return ("incompatible", "continuity_profile_unsupported")
    return None


def load_receipt(kit, file, ledger, job):
    wrapper = kit.read_json(file)
    record = wrapper["receipt"]
    require(wrapper["plan_sha256"] == ledger.plan_sha256 and wrapper["receipt_sha256"] == sha256(record)
            and record["job"] == job["id"] and record["status"] in TERMINAL
            and record["attempts"] == ledger_rows(ledger.job_attempts(job["id"])), "invalid_resume_receipt")
    return record


def execute(kit, plan, output, authorization, key, profile, availability,
            *, transport=None, lease=nullcontext, observe=True):
    """Caller owns the exclusive campaign lock from plan verification to publication."""
    state = private_subdirectory(output / "state")
    ledger = BlockLedger(state / "budget.sqlite", plan, authorization)
    worker = output / "worker" / "transport-550"
    receipts, comparisons = [], []
    for block in plan["blocks"]:
        jobs = [ledger.jobs[key] for key in block["jobs"]]
        paths = {job["id"]: state / (job["id"] + ".json") for job in jobs}
        fence = ledger.hold_block(block, jobs)
        if all(path.exists() for path in paths.values()):
            receipts.extend(load_receipt(kit, paths[job["id"]], ledger, job) for job in jobs)
            saved = state / (block["id"] + "-comparison.json")
            if saved.exists():
                wrapper = kit.read_json(saved)
                require(wrapper["plan_sha256"] == ledger.plan_sha256 and
                        wrapper["sha256"] == sha256(wrapper["comparison"]) and
                        wrapper["comparison"]["block"] == block["id"], "invalid_resume_comparison")
                comparisons.append(wrapper["comparison"])
            elif jobs[0]["phase"] != "D":
                comparisons.append({"block": block["id"], "status": "not_observed"})
            continue
        model = ledger.lanes[jobs[0]["lane_id"]]["model"]
        histories = {}
        common = None
        continuations_unsupported = None
        try:
            # One named grant for the entire admitted block, one job at a time.
            with ExitStack() as stack:
                lease_blocked = False
                if fence == "admitted":
                    try:
                        stack.enter_context(lease())
                    except kit.Refusal:
                        lease_blocked = True
                for job in jobs:
                    path = paths[job["id"]]
                    if path.exists():
                        record = load_receipt(kit, path, ledger, job)
                    elif fence == "interrupted":
                        attempts = ledger.job_attempts(job["id"])
                        record = empty(ledger, job, "indeterminate" if attempts else "not_run",
                                       "interrupted_block_not_replayed")
                    elif fence == "budget_refused":
                        record = empty(ledger, job, "blocked", "block_budget_refused")
                    elif lease_blocked:
                        record = empty(ledger, job, "blocked", "resource_lease_unavailable")
                    elif (reason := support(job, model, profile, availability)) is not None:
                        record = empty(ledger, job, *reason)
                    elif job["phase"] == "D" and job["arm"] != "initial" and common is None:
                        record = empty(ledger, job, *(continuations_unsupported or ("not_run", "initial_branch_unavailable")))
                    else:
                        episode = Episode(ledger, ledger.lanes[job["lane_id"]], job, key, worker,
                                          transport=transport, observe=observe)
                        if job["phase"] != "D":
                            result, effects = interactive(episode)
                            histories[job["arm"]] = episode.bodies
                        elif job["arm"] == "initial":
                            result, effects, common = initial(episode)
                            if common is not None and "thinking" not in common[1]:
                                common = None
                                continuations_unsupported = ("incompatible", "thinking_absent_or_empty")
                        else:
                            result, effects = continuation(episode, common)
                        record = episode.receipt(result, effects)
                    if not path.exists():
                        atomic_json(path, dict(plan_sha256=ledger.plan_sha256,
                                               receipt_sha256=sha256(record), receipt=record))
                    receipts.append(record)
        finally:
            common = None
        if jobs[0]["phase"] != "D":
            comparison = compare_histories(block, histories)
            atomic_json(state / (block["id"] + "-comparison.json"),
                        dict(plan_sha256=ledger.plan_sha256, comparison=comparison, sha256=sha256(comparison)))
            comparisons.append(comparison)

    index = {job["id"]: job for job in plan["jobs"]}
    by_phase = {phase: Counter() for phase in ("B", "C", "D")}
    by_arm = Counter()
    pairs = {}
    for receipt in receipts:
        job = index[receipt["job"]]
        for field in ("case", "arm", "phase", "block", "repetition"):
            receipt[field] = job[field]
        receipt["model"] = ledger.lanes[job["lane_id"]]["model"]
        by_arm[(job["phase"], job["arm"], receipt["status"])] += 1
        pairs.setdefault(job["block"], {})[job["arm"]] = receipt["status"]
        by_phase[index[receipt["job"]]["phase"]][receipt["status"]] += 1
    budget = ledger.summary()
    return dict(plan_sha256=ledger.plan_sha256, sdk_sha=plan["sdk_sha"],
                worker_sha256=plan["artifacts"]["worker/transport-550"]["sha256"],
                model_availability={key: availability[key] for key in ALIASES},
                settings=plan["settings"], outcomes={p: dict(by_phase[p]) for p in by_phase},
                budget={k: budget[k] for k in ("accounted_usd_micros", "remaining_usd_micros", "reserved_posts")},
                by_arm=[dict(phase=p, arm=a, status=s, n=n) for (p, a, s), n in sorted(by_arm.items())],
                paired_outcomes=pairs, comparisons=comparisons, block_commitments=ledger.commitments(), receipts=receipts)


def compare_histories(block, histories):
    if "native" not in histories or "sdk" not in histories:
        return {"block": block["id"], "status": "not_observed"}
    reference, sdk = histories["native"], histories["sdk"]
    seen = min(len(reference), len(sdk))
    first = next((i for i in range(seen) if reference[i] != sdk[i]), None)
    matched_prefix = seen if first is None else first
    return dict(block=block["id"], status="observed", matched_prefix=matched_prefix,
                first_difference=None if first is None else first + 1,
                lengths=[len(reference), len(sdk)])
