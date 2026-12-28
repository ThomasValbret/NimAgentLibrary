"""Owner-authorized, monotone campaign exclusions. Never alter the frozen plan.

The current physical POST may settle. Subsequent POSTs and new jobs matching an
exclusion are refused. No replay, refund, retry, PID signal or change of budget.
"""
from __future__ import annotations

import argparse
import fcntl
import json
import os
from pathlib import Path
import stat

from campaign import atomic_json
from campaign_plan import sha256

SCHEMA = "nimagent.campaign-operator-exclusions/1"


class ControlError(ValueError):
    pass


def private_json(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, "r", encoding="utf-8") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ControlError("Unsafe control file")
        return json.load(stream)


class Control:
    def __init__(self, output, plan, *, enable=False):
        self.output = Path(output)
        self.plan = plan
        self.identity = {"schema": SCHEMA, "plan_sha256": sha256(plan)}
        self.jobs = {job["id"]: job for job in plan["jobs"]}
        self.marker = self.output / "operator-control-enabled.json"
        self.path = self.output / "operator-exclusions.json"
        info = self.output.stat()
        if info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ControlError("Campaign output must be owner-only")
        if enable and not self.marker.exists():
            atomic_json(self.marker, self.identity)
        if private_json(self.marker) != self.identity:
            raise ControlError("Campaign does not support live exclusions")

    def snapshot(self):
        try:
            value = private_json(self.path)
        except FileNotFoundError:
            return set()
        if not isinstance(value, dict) or set(value) != set(self.identity) | {"excluded_jobs"}:
            raise ControlError("Invalid operator control")
        ids = value["excluded_jobs"]
        if (any(value[k] != v for k,v in self.identity.items()) or not isinstance(ids, list)
                or not all(isinstance(jid, str) and jid in self.jobs for jid in ids)
                or len(set(ids)) != len(ids)):
            raise ControlError("Invalid operator control identity")
        return set(ids)

    def excluded(self, job_id):
        # A corrupt control file must not enable an unapproved extra request.
        try:
            return job_id in self.snapshot()
        except (OSError, ValueError):
            return True

    def exclude(self, job_ids):
        selected = set(job_ids)
        if not selected or not selected <= self.jobs.keys():
            raise ControlError("No matching frozen jobs")
        lock = self.output / "operator-control.lock"
        fd = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            info = os.fstat(fd)
            if info.st_uid != os.geteuid() or info.st_mode & 0o077 or not stat.S_ISREG(info.st_mode):
                raise ControlError("Unsafe operator-control lock")
            fcntl.flock(fd, fcntl.LOCK_EX)
            prior = self.snapshot()
            updated = prior | selected
            atomic_json(self.path, {**self.identity, "excluded_jobs": sorted(updated)})
            return {"matched": len(selected), "newly_excluded": len(updated-prior),
                    "total_excluded": len(updated), "plan_sha256": self.identity["plan_sha256"]}
        finally:
            os.close(fd)


def select(plan, model=None, architecture=None, case=None, ranking=None, placement=None, job_id=None):
    lanes = {lane["id"]: lane["model"] for lane in plan["lanes"]}
    if not any((model, architecture, case, ranking, placement, job_id)):
        raise ControlError("An explicit selector is required")
    return [job["id"] for job in plan["jobs"]
            if (model is None or lanes[job["lane_id"]] == model)
            and (architecture is None or job.get("architecture") == architecture)
            and (case is None or job.get("case_id") == case)
            and (ranking is None or job.get("catalogue_ranking", "stable") == ranking)
            and (placement is None or job.get("placement") == placement)
            and (job_id is None or job["id"] == job_id)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--model")
    parser.add_argument("--architecture")
    parser.add_argument("--case")
    parser.add_argument("--ranking")
    parser.add_argument("--placement")
    parser.add_argument("--job-id")
    parser.add_argument("--apply", action="store_true", help="Without this flag, preview only")
    args = parser.parse_args()
    plan = json.loads((args.output / "plan.json").read_bytes())
    control = Control(args.output, plan)
    ids = select(plan, args.model, args.architecture, args.case, args.ranking, args.placement, args.job_id)
    if not ids:
        raise ControlError("No matching frozen jobs")
    result = control.exclude(ids) if args.apply else {"matched": len(ids), "preview": True,
                                                     "plan_sha256": control.identity["plan_sha256"]}
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
