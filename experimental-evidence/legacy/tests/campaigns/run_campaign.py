#!/usr/bin/env python3
"""Frozen matrix, zero-call preflight, explicit aggregate ceilings, no automatic retry."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ARMS = ("baseline", "reviewOnly", "cognition", "executive")
DEFAULT_MODELS = ("gpt-4.1-mini", "gpt-4.1", "gpt-6-luna")


def command(args, *, cwd=None, env=None, capture=False, check=True):
    return subprocess.run([str(x) for x in args], cwd=cwd, env=env,
                          text=True, capture_output=capture, check=check)


def git_sha(path):
    if command(["git", "status", "--porcelain", "--untracked-files=no"],
               cwd=path, capture=True).stdout.strip():
        raise SystemExit(f"Tracked changes in {path}; freeze a clean revision first")
    return command(["git", "rev-parse", "HEAD"], cwd=path, capture=True).stdout.strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-dir", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--repeats", type=int, default=4)
    parser.add_argument("--models", nargs="+", default=list(DEFAULT_MODELS))
    parser.add_argument("--cases", nargs="+")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--max-runs", type=int)
    parser.add_argument("--max-posts", type=int)
    parser.add_argument("--sdk-tests", action="store_true")
    args = parser.parse_args()
    if args.repeats not in range(1, 101) or len(set(args.models)) != len(args.models):
        parser.error("Choose 1..100 repetitions and distinct models")
    if any(not m or m in ('.', '..') or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-" for c in m)
           for m in args.models):
        parser.error("Model names must be safe path components")
    os.umask(0o077)
    harness = Path(__file__).resolve().parents[2]
    sdk = args.sdk_dir.resolve()
    out = args.output.resolve()
    if sdk == harness:
        parser.error("Use a separate SDK checkout")
    sdk_sha, harness_sha = git_sha(sdk), git_sha(harness)
    env = {k:v for k,v in os.environ.items()
           if not any(marker in k.upper() for marker in ("API_KEY","TOKEN","SECRET","PASSWORD","AUTHORIZATION"))}
    out.mkdir(parents=True, exist_ok=True)
    build = out / "build"
    build.mkdir(exist_ok=True)
    live = build / "live"
    trace = build / "validate_traces"
    for src, binary in (("live_campaign.nim", live), ("validate_traces.nim", trace),
                        ("test_oracles.nim", build / "oracles")):
        command(["nim","c","--mm:orc","-d:ssl",f"--path:{sdk / 'src'}",
                 f"-o:{binary}",harness/"tests/campaigns"/src],cwd=harness,env=env)
    command([build/"oracles"],env=env)
    preflight = command([live,"--preflight"],env=env,capture=True).stdout
    (out/"preflight.jsonl").write_text(preflight)
    catalog = [json.loads(line) for line in command([live,"--list"],env=env,capture=True).stdout.splitlines()]
    available = {c["id"]:c for c in catalog if c["readiness"]=="runnable"}
    if args.cases and (len(set(args.cases))!=len(args.cases) or set(args.cases)-available.keys()):
        parser.error("Select distinct runnable cases only")
    selected = [c for c in catalog if c["id"] in (args.cases or available)]
    jobs = []
    for rep in range(args.repeats):
        order=ARMS[rep%4:]+ARMS[:rep%4]
        for model in args.models:
            for c in selected:
                for arm in order if c["comparable"] else ("baseline",):
                    jobs.append(dict(model=model,case=c["id"],arm=arm,rep=rep+1,
                                     max_posts=c["max_posts"]))
    plan=dict(protocol="3.0.0",sdk_sha=sdk_sha,harness_sha=harness_sha,
              repetitions=args.repeats,models=args.models,cases=[c["id"] for c in selected],
              runs=len(jobs),max_posts=sum(j["max_posts"] for j in jobs),jobs=jobs)
    plan_file=out/"plan.json"
    if plan_file.exists() and json.loads(plan_file.read_text())!=plan:
        raise SystemExit("Existing plan differs; choose another output directory")
    plan_file.write_text(json.dumps(plan,indent=2)+"\n")
    print(f"Frozen plan: {plan['runs']} runs, at most {plan['max_posts']} reserved POSTs",flush=True)
    if args.sdk_tests:
        with (out/"sdk-tests.log").open("w") as log:
            subprocess.run(["nimble","test","-y"],cwd=sdk,env=env,text=True,stdout=log,stderr=subprocess.STDOUT,check=True)
    if not args.execute:
        return 0
    if args.max_runs is None or args.max_posts is None or plan["runs"]>args.max_runs or plan["max_posts"]>args.max_posts:
        raise SystemExit("Explicit ceilings must cover the entire frozen plan; reduce selected cases/models/repeats")
    if not os.environ.get("OPENAI_API_KEY"):
        raise SystemExit("OPENAI_API_KEY required for live execution")
    runtime_env=os.environ.copy()
    runtime_env.update(NIMAGENT_QA_SDK_SHA=sdk_sha,NIMAGENT_QA_HARNESS_SHA=harness_sha,
                       NIMAGENT_QA_NIM_VERSION=command(["nim","--version"],env=env,capture=True).stdout.splitlines()[0])
    counts={}
    for job in jobs:
        path=out/"runs"/job["model"]/f"{job['case']}-{job['arm']}-{job['rep']}"
        receipt=path/"receipt.json"
        if path.exists() and not receipt.exists():
            raise SystemExit(f"Interrupted run requires explicit review: {path}")
        if not receipt.exists():
            path.parent.mkdir(parents=True,exist_ok=True)
            result=command([live,"--live",job["case"],job["arm"],job["model"],path],
                           env=runtime_env,check=False)
            if result.returncode not in (0,1,2) or not receipt.exists():
                raise SystemExit(f"Unqualified process exit; no automatic retry: {path}")
        r=json.loads(receipt.read_text())
        if (r.get("protocol_version")!="3.0.0" or r.get("sdk_sha")!=sdk_sha or
                r.get("harness_sha")!=harness_sha or r.get("model")!=job["model"] or
                r.get("arm")!=job["arm"] or r.get("case",{}).get("id")!=job["case"]):
            raise SystemExit(f"Receipt identity mismatch: {path}")
        key=(job["model"],job["arm"],r["verdict"])
        counts[key]=counts.get(key,0)+1
        if r.get("effective_policy") is None or not r.get("capture_complete"):
            raise SystemExit(f"Preflight/execution/capture failed; inspect before continuing: {path}")
        if r.get("checks",{}).get("arm_isolation") is False:
            raise SystemExit(f"Experimental contamination: {path}")
    traces=sorted((out/"runs").glob("*/*/journal*.jsonl"))
    trace_failures=0
    for path in traces:
        if command([trace,path],env=env,check=False).returncode:
            trace_failures+=1
    summary={"counts":[dict(model=m,arm=a,verdict=v,count=n) for (m,a,v),n in sorted(counts.items())],
             "traces":len(traces),"trace_failures":trace_failures}
    (out/"summary.json").write_text(json.dumps(summary,indent=2)+"\n")
    print(json.dumps(summary,indent=2))
    return int(trace_failures>0)


if __name__=="__main__":
    sys.exit(main())
