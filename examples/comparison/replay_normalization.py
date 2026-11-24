"""Validate pinned journals and replay isolated Qwen proposals using the offline Nim worker."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import subprocess
from ten_edits import fixtures


def digest(data):
    return hashlib.sha256(data).hexdigest()


def run(root, index, worker, destination):
    rows = []
    missing = []
    cases = {name: (old, new) for name, old, new, _ in fixtures()}
    for row in csv.DictReader(index.open()):
        model, strategy = row["model"], row["strategy"]
        patch = model == "qwen3.5:4b" and strategy == "Patch"
        text = model == "qwen2.5-coder:7b" and row["firstReply"] == "call-shaped-text"
        if not (patch or text):
            continue
        sid = row["session"]
        paths = list(root.glob(f"*/{row['task']}/{sid}/storage/{sid}/records.jsonl"))
        if not paths:
            missing.append(sid)
            continue
        if len(paths) != 1 or digest(paths[0].read_bytes()) != row["journalSha256"]:
            raise ValueError(f"Journal mismatch {sid}")
        jobdir = paths[0].parents[3]
        report_raw = (jobdir / f"{strategy}.json").read_bytes()
        if digest(report_raw) != row["reportSha256"]:
            raise ValueError(f"Report mismatch {sid}")
        report = json.loads(report_raw)
        job = json.loads((jobdir / "job.json").read_bytes())
        old, new = cases[row["task"]]
        if (digest(old), digest(new), report["base"]) != (job["before"], job["after"], job["base"]):
            raise ValueError(f"Unverified base or oracle {sid}")
        turns = []
        codes = []
        finish = ""
        for line in paths[0].read_bytes().splitlines():
            record = json.loads(line)
            body = record["payload"]
            if body.get("kind") == "jekInferenceCompleted":
                finish = body["attributes"].get("finishReason", "")
            if record["kind"] != "srkEntry":
                continue
            msg = body["message"]
            if msg["role"] == "Tool" and msg["toolName"] == "workEdit":
                outcome = json.loads(msg["content"])
                if outcome.get("applied") or not outcome.get("code"):
                    raise ValueError(f"Initial state insufficient for independent replay {sid}")
                codes.append((msg["toolCallId"], outcome["code"]))
            if msg["role"] != "Assistant":
                continue
            if text and not msg["toolCalls"]:
                try:
                    obj = json.loads(msg["content"])
                except ValueError:
                    continue
                if isinstance(obj, dict) and obj.get("name") and "arguments" in obj:
                    turns.append(dict(msg, finishReason=finish))
            elif patch:
                turns.extend(dict(msg, toolCalls=[call], finishReason=finish)
                             for call in msg["toolCalls"] if call["name"] == "workEdit")
        if patch and len(turns) != len(codes):
            raise ValueError(f"Unpaired dispatch results {sid}")
        for i, turn in enumerate(turns):
            payload = dict(job, turn=turn, strategy=strategy)
            pair = dict(trial=sid, ordinal=i, journalSha256=row["journalSha256"])
            for mode in ("original", "normalized"):
                proc = subprocess.run([worker, jobdir / "seed", destination, mode],
                                      input=json.dumps(payload), text=True, capture_output=True)
                if proc.returncode:
                    raise RuntimeError(f"Offline worker failed for {sid}, exit {proc.returncode}")
                pair[mode] = json.loads(proc.stdout.splitlines()[-1])
            if patch and (turn["toolCalls"][0]["id"], pair["original"]["toolCode"]) != codes[i]:
                raise ValueError(f"Historical refusal mismatch {sid} proposal {i}")
            if any(not pair[m]["applied"] and pair[m]["final"] != job["before"]
                   for m in ("original", "normalized")):
                raise ValueError(f"Refusal changed candidate bytes {sid}")
            if text and any(pair[m]["editRequests"] or pair[m]["final"] != job["before"]
                            for m in ("original", "normalized")):
                raise ValueError(f"Text changed state {sid}")
            rows.append(pair)
    structured = [r["normalized"] for r in rows if r["original"]["editRequests"] == 1]
    if not missing and (len(structured), len(rows) - len(structured)) != (39, 18):
        raise ValueError(f"Expected 39 structured proposals and 18 text messages, found {len(rows)}")
    totals = dict(repairedProposals=sum(r["repairProposed"] for r in structured),
                  withoutRepair=sum(not r["repairProposed"] for r in structured),
                  normalizedFormatValid=sum(r["formatValid"] is True for r in structured),
                  normalizedApplicable=sum(r["applicable"] is True for r in structured),
                  confirmed=sum(r["applied"] for r in structured),
                  exact=sum(r["exact"] for r in structured),
                  wrongAfterWrite=sum(r["applied"] and not r["exact"] for r in structured),
                  scopeRefusals=sum(r["toolCode"] in {"read_only_path","path_outside_mandate","header_path_mismatch",
                                                      "path_traversal_forbidden"} for r in structured),
                  indeterminate=sum(r["toolCode"] == "indeterminate" for r in structured))
    return dict(metricsForReplayedSubset=totals if structured else None,status="SKIPPED" if missing else "PASS", missingJournals=missing,
                checked=len(rows), rows=rows, actualProviderPosts=0)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for arg in ("root", "index", "worker", "destination"):
        cli.add_argument(arg, type=Path)
    opts = cli.parse_args()
    os.umask(0o077)
    opts.destination.mkdir(parents=True, exist_ok=False)
    result = run(opts.root, opts.index, opts.worker.resolve(), opts.destination.resolve())
    (opts.destination / "receipt.json").write_text(json.dumps(result, indent=2) + "\n")
    print(result["status"], result["checked"], "messages replayed")
