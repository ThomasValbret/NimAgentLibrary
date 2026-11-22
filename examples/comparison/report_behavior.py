"""Summarize offline replay mechanics separately from historical oracle verdicts."""
import argparse
import hashlib
import json
import statistics
from collections import Counter
from pathlib import Path

MODES = ("pmFixed", "pmModel", "pmModelTask", "pmReactive")


def read_rows(path):
    return [json.loads(line) for line in path.read_bytes().splitlines()]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def summarize(audit, replay, source_sha):
    trials = {r["session"]:r for r in read_rows(audit)}
    if len(trials) != 120:
        raise ValueError("Expected all 120 indexed trials")
    result = {"sourceSha":source_sha,"policy":"nimagent/adaptation/1",
              "auditSha256":sha(audit),"realPosts":0,"modes":{}}
    for mode in MODES:
        path = replay / mode / "replay.jsonl"
        rows = read_rows(path)
        if len(rows) != len(trials) or {r["trial"] for r in rows} != set(trials):
            raise ValueError(f"Missing or duplicated replay in {mode}")
        if any(r["mode"] != mode or r["realPosts"] != 0 or
               r["policy"] != result["policy"] for r in rows):
            raise ValueError("Incompatible replay contract")
        metrics = {}
        for verified in (True,False):
            group = [r for r in rows if r["verified"] == verified]
            metrics["oraclePass" if verified else "oracleFail"] = dict(
                trials=len(group),recordedRepliesConsumed=sum(r["turns"] for r in group),
                editRequests=sum(r["edits"] for r in group),
                elapsedMedianMs=round(statistics.median(r["ns"]/1e6 for r in group),2),
                controllerCpuMedianMs=round(statistics.median(r["cpuSeconds"]*1e3 for r in group),2),
                schemaBytes=sum(sum(r["schemaBytes"]) for r in group),
                estimatedPromptTokens=sum(sum(r["estimatedPromptTokens"]) for r in group))
        result["modes"][mode] = dict(replaySha256=sha(path), **metrics,
            filesMatchingHistory=sum(r["finalMatchesHistory"] for r in rows),
            outcomeChanged=[r["trial"] for r in rows if r["verified"] != trials[r["trial"]]["verified"]],
            replayBoundaries=dict(Counter(r["replayBoundary"] for r in rows if "replayBoundary" in r)),
            runCodes=dict(Counter(r["execution"].get("runCode") or "completed" for r in rows)),
            modelResponseToIntervention=None, modelLatency=None)
        resources = replay / (mode + ".resources.json")
        measurement = json.loads(resources.read_bytes()) if resources.exists() else None
        if measurement is not None and measurement["exit"] != 0:
            raise ValueError(f"Incomplete measured replay for {mode}")
        result["modes"][mode]["wholeWorkerResources"] = measurement
    return result


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("audit", type=Path)
    cli.add_argument("replay", type=Path)
    cli.add_argument("source_sha")
    args = cli.parse_args()
    print(json.dumps(summarize(args.audit, args.replay, args.source_sha), indent=2))
