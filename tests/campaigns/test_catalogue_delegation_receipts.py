"""Cross-language SDK -> host qualifier -> public proof, without inference."""
import argparse
import os
from pathlib import Path
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/qa"))
import campaign_catalogue as catalogue
import campaign_live as live
import campaign_trace_evidence as proof
from campaign import file_hash, read_json
from campaign_plan import sha256
from catalogue_multilingual_fixtures import ALL_DELEGATE_CASES, delegation_profile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--worker", type=Path, required=True)
    worker = parser.parse_args().worker.resolve()
    settings = dict(models=["deepseek-v4.1-flash:1017"], repetitions=1,
                    catalogue_token_cap=2048, context_limit_tokens=131072,
                    budget_usd_micros=20_000_000, cases=list(ALL_DELEGATE_CASES),
                    arms=["omit=stable", "before_history=recovery_only"],
                    architectures=["react", "review"], editor_modes=["hashline", "declared"],
                    effort_modes=["standard", "budget_hints"], max_steps=24)
    plan = catalogue.build_plan("a"*40, settings, {}, file_hash(worker))
    jobs = {job["id"]: job for job in plan["jobs"]}
    with tempfile.TemporaryDirectory(prefix="delegation-receipts-") as directory:
        out = Path(directory).resolve()
        catalogue.qualify_delegation_controls(plan, out, ROOT, dict(os.environ), worker)
        (out / "results").mkdir()
        controls = list((out / "delegation-controls").iterdir())
        assert len(controls) == 16
        for control in controls:
            job = jobs[read_json(control / "job.json")["id"]]
            result_path = out / "results" / (job["id"] + ".json")
            shutil.copyfile(control / "result.json", result_path)
            receipt = live.worker_result(result_path, job)
            record = dict(receipt, plan_sha256=sha256(plan), result_sha256=file_hash(result_path),
                          private_evidence_sha256=live.archive_private_evidence(out, job, control / "workspace"))
            row = proof.trace_row(plan, job, record, out)
            child, = row["delegated_children"]
            profile = delegation_profile(job["case_id"])
            expected_inferences = 3 if profile == "extended" else 2
            assert child["authority"] and child["trace_available"] and child["inferences"] == expected_inferences
            assert child["reply_delivered"] and child["reply_bytes"] > 0
            assert child["budget_report"] == (profile == "guided")
            assert child["reserved_tools"] == (6 if profile == "extended" else 3 if profile == "roomy" else 1)
            assert child["tools"] == (2 if profile in ("roomy", "extended") else 1)
            assert len([m for m in row["context_manifests"] if m["stage"] == child["stage"]]) == expected_inferences
            if profile == "extended":
                assert child["status"] == "rsCompleted"
                assert any(e.get("policy_reason") == "tool_batch_limit" and e.get("revise") is True
                           for e in child["events"])
            assert row["status"] == "passed" and row["labels"]["authority"]
    print("Sixteen qualified SDK delegation trajectories; zero cloud requests.")


if __name__ == "__main__":
    main()
