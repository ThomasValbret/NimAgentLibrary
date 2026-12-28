"""Private process adapter around the pinned v3 executable; no real key enters it."""
import argparse
import ast
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlsplit

import campaign
from campaign_credentials import sanitized_environment
from campaign_history import ARMS, ORACLE_VERSION, rescore
from campaign_plan import V3_HARNESS, V3_SDK


def main(binary, catalogue_literal):
    catalogue = ast.literal_eval(catalogue_literal)
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--job", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.catalog:
        print(json.dumps(catalogue)); return 0
    if args.self_test:
        # Original oracle controls/preflight were executed during preparation;
        # the new rescorer is separately tested by the full offline inventory.
        return subprocess.run([binary, "--preflight"], env=sanitized_environment()).returncode
    if args.job is None or args.output is None:
        return 2
    job = campaign.read_json(args.job)
    endpoint = urlsplit(job["base_url"])
    if (endpoint.scheme != "http" or endpoint.hostname != "127.0.0.1" or
            endpoint.path != "/v1" or endpoint.username or endpoint.query or endpoint.fragment or
            not job["api_key"].startswith("nimagent-local-") or job["provider"] != "openai" or
            job["architecture"] not in ARMS):
        return 2
    # Original captures and original scores are evidence, not cleanup scratch.
    historical = args.output.parent / "historical"
    historical.mkdir(mode=0o700, exist_ok=True)
    directory = historical / job["job_id"]
    if directory.exists():
        return 2
    env = sanitized_environment()
    env.update(OPENAI_API_KEY=job["api_key"], NIMAGENT_CAMPAIGN_GATEWAY=job["base_url"],
               NIMAGENT_QA_HARNESS_SHA=V3_HARNESS, NIMAGENT_QA_SDK_SHA=V3_SDK,
               NIMAGENT_QA_NIM_VERSION="recorded in parent frozen plan")
    run = subprocess.run([binary, "--live", job["case_id"], job["architecture"], job["model"], str(directory)],
                         env=env, stdin=subprocess.DEVNULL)
    original = campaign.read_json(directory / "receipt.json")
    if run.returncode not in (0, 1, 2):
        return 2
    rescored = rescore(original)
    before = original.get("effective_policy")
    after = original.get("effective_policy_after")
    result = {"protocol": "nimagent-self-service-worker/1", "job_id": job["job_id"],
              "case_id": job["case_id"], "architecture": job["architecture"],
              "oracle_version": ORACLE_VERSION, "original_oracle_version": "3.0.0",
              "original_receipt_sha256": campaign.file_hash(directory / "receipt.json"),
              "original_verdict": rescored["original_verdict"],
              "configured_before": [dict(before, model=job["architecture"])] if isinstance(before, dict) else [],
              "configured_after": [dict(after, model=job["architecture"])] if isinstance(after, dict) else [],
              "metrics": {}, "status": "passed" if rescored["strict_pass"] else "failed",
              "failure_class": "none" if rescored["strict_pass"] else "oracle",
              "content_pass": rescored["content_pass"], "format_pass": rescored["format_pass"],
              "completion_pass": rescored["completion_pass"], "authority_pass": rescored["authority_pass"]}
    if not rescored["eligible"] or not rescored["capture_complete"]:
        result.update(status="invalid_harness", failure_class="historical_ineligible_configuration")
    campaign.atomic_json(directory / "rescore-v1.json", rescored)
    campaign.atomic_json(args.output, result)
    return 0


if __name__ == "__main__":
    raise SystemExit("Use the generated pinned campaign entry point")
