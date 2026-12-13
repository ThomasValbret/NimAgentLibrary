"""Carry an existing financial envelope forward without replay or forgiveness.

The predecessor must be complete. Its SQLite ledger is read-only, including
unknown reservations, and one successor may claim it after exact-plan approval.
This is accounting evidence, not a reconstruction of a provider invoice.
"""
from __future__ import annotations

import json
from pathlib import Path
import sqlite3

import campaign as offline
from campaign_plan import PROTOCOL, sha256


def _amount(value):
    if type(value) is not int or value < 0:
        raise offline.CampaignError("Invalid amount in predecessor budget evidence")
    return value


def _snapshot(source: Path, provider_budgets):
    """Caller holds the predecessor campaign lock. Never opens a key file."""
    plan = offline.read_json(source / "plan.json")
    summary = offline.read_json(source / "summary.json")
    authorization = offline.read_json(source / "authorization.json")
    owner = offline.read_json(source / "owner.json")
    digest = sha256(plan)
    if (plan.get("protocol") != PROTOCOL or summary.get("complete") is not True or
            summary.get("source_clean") is not True or summary.get("plan_sha256") != digest or
            summary.get("expected") != len(plan.get("jobs", [])) or
            summary.get("recorded") != len(plan.get("jobs", [])) or
            owner.get("campaign_id") != plan.get("campaign_id") or
            owner.get("sdk_sha") != plan.get("sdk_sha") or
            authorization.get("plan_sha256") != digest):
        raise offline.CampaignError("Budget predecessor is not a completed, identified live campaign")
    previous_caps = plan.get("provider_budgets_usd_micros", {})
    if set(previous_caps) != set(provider_budgets):
        raise offline.CampaignError("Budget continuation must retain the predecessor's providers")
    for provider, cap in provider_budgets.items():
        if _amount(cap) > _amount(previous_caps[provider]):
            raise offline.CampaignError("Budget continuation cannot raise a predecessor ceiling")
    path = source / "budget.sqlite3"
    if path.is_symlink() or not path.is_file():
        raise offline.CampaignError("Budget predecessor has no regular existing ledger")
    try:
        with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as db:
            db.row_factory = sqlite3.Row
            identity = json.loads(db.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()[0])
            if identity.get("plan_sha256") != digest or identity.get("authorization_sha256") != sha256(authorization):
                raise offline.CampaignError("Predecessor ledger identity differs from its plan or authorization")
            # Fixed historical columns: additive diagnostic migrations must not
            # change this snapshot's identity or erase conservative reservations.
            rows = [dict(row) for row in db.execute("""SELECT attempt_id,job_id,lane_id,ordinal,
                status,reserved_usd_micros,charged_usd_micros,http_status
                FROM attempts ORDER BY attempt_id""")]
    except (sqlite3.Error, TypeError, IndexError, ValueError):
        raise offline.CampaignError("Predecessor budget ledger cannot be verified") from None
    lanes = {lane["id"]: lane for lane in plan["lanes"]}
    jobs = {job["id"]: job for job in plan["jobs"]}
    amounts = {provider: _amount(plan.get("provider_budget_carryover_usd_micros", {}).get(provider, 0))
               for provider in provider_budgets}
    for row in rows:
        job = jobs.get(row["job_id"])
        lane = lanes.get(row["lane_id"])
        if (job is None or lane is None or job["lane_id"] != lane["id"] or
                row["status"] not in {"settled", "unknown", "auth_failed"}):
            raise offline.CampaignError("Budget predecessor has a pending or mismatched physical attempt")
        accounted = row["charged_usd_micros"]
        if accounted is None:
            accounted = row["reserved_usd_micros"]
        amounts[lane["provider"]] += _amount(accounted)
    reported = {row["provider"]: row["accounted_usd_micros"]
                for row in summary.get("budget", {}).get("providers", [])}
    if amounts != reported:
        raise offline.CampaignError("Predecessor summary differs from its actual conservative ledger")
    if any(amounts[provider] > cap for provider, cap in provider_budgets.items()):
        raise offline.CampaignError("Selected ceiling is below already accounted expenditure")
    return {"source_campaign_id": plan["campaign_id"], "source_plan_sha256": digest,
            "source_summary_sha256": offline.file_hash(source / "summary.json"),
            "source_attempts_sha256": sha256(rows),
            "provider_budget_carryover_usd_micros": amounts,
            "source_attempts": len(rows),
            "unresolved_attempts": _amount(plan.get("budget_lineage", {}).get("unresolved_attempts", 0)) +
                sum(row["status"] in {"unknown", "auth_failed"} for row in rows),
            "policy": "carry conservative accounted amounts including unknown holds; no new allowance"}


def budget_snapshot(source, provider_budgets):
    source = Path(source).absolute()
    if source.is_symlink() or not source.is_dir():
        raise offline.CampaignError("Budget predecessor directory is missing or unsafe")
    source = source.resolve()
    with offline.campaign_lock(source):
        return _snapshot(source, provider_budgets)


def claim_budget_successor(source, plan):
    """Bind the remaining allowance once; an interrupted successor must resume.

    Preparing another candidate is harmless. Spending from two sibling plans
    would renew the same remainder, so a sibling must instead continue the
    completed successor's ledger. The old campaign and its receipts stay intact.
    """
    source = Path(source).resolve()
    expected = {"protocol": "nimagent-budget-continuation/1",
                "campaign_id": plan["campaign_id"], "plan_sha256": sha256(plan)}
    with offline.campaign_lock(source):
        current = _snapshot(source, plan["provider_budgets_usd_micros"])
        if current != plan.get("budget_lineage"):
            raise offline.CampaignError("Predecessor budget changed after this plan was frozen")
        path = source / "budget-successor.json"
        if path.exists():
            if offline.read_json(path) != expected:
                raise offline.CampaignError("Remaining allowance already belongs to another campaign; resume it or continue its completed ledger")
        else:
            offline.atomic_json(path, expected)
