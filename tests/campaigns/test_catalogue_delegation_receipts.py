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
        assert len(controls) == 12
        for control in controls:
            job = jobs[read_json(control / "job.json")["id"]]
            result_path = out / "results" / (job["id"] + ".json")
            shutil.copyfile(control / "result.json", result_path)
            receipt = live.worker_result(result_path, job)
            record = dict(receipt, plan_sha256=sha256(plan), result_sha256=file_hash(result_path),
                          private_evidence_sha256=live.archive_private_evidence(out, job, control / "workspace"))
            row = proof.trace_row(plan, job, record, out)
            child, = row["delegated_children"]
            assert child["authority"] and child["trace_available"] and child["inferences"] == 2
            assert child["reply_delivered"] and child["reply_bytes"] > 0
            assert child["budget_report"] == (delegation_profile(job["case_id"]) == "guided")
            assert child["reserved_tools"] == (3 if delegation_profile(job["case_id"]) == "roomy" else 1)
            assert child["tools"] == (2 if delegation_profile(job["case_id"]) == "roomy" else 1)
            assert len([m for m in row["context_manifests"] if m["stage"] == child["stage"]]) == 2
            assert row["status"] == "passed" and row["labels"]["authority"]
    print("Twelve qualified SDK delegation trajectories; zero cloud requests.")


if __name__ == "__main__":
    main()
