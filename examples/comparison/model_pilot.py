#!/usr/bin/env python3
"""Generate a small, frozen zero-call architecture ablation plan.
The existing campaign controller remains the only live execution entrypoint.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from campaign import ROOT, TASKS, ARCHITECTURES, select_tasks, validate

# Adjacent ablations isolate one feature. The executive contrast measures a bundle.
CONTRASTS = (
    ("react", "review"), ("review", "methods"), ("methods", "metacognition"),
    ("methods", "compute"), ("methods", "finalization"), ("methods", "postures"),
    ("methods", "executive"),
)


def make_plan(base, fixture, cases, contrasts, output, budget):
    if type(budget) is not int or budget < 0:
        raise ValueError("Explicit nonnegative total budget required")
    if not contrasts or len(set(contrasts)) != len(contrasts):
        raise ValueError("Distinct contrasts required")
    if not cases:
        raise ValueError("At least one holdout case required")
    plans = []
    remaining = budget
    for index, (left,right) in enumerate(contrasts):
        if (left,right) not in CONTRASTS:
            raise ValueError("Unknown contrast")
        ident = left + "-vs-" + right
        # The total authorized ceiling is partitioned. A failed trial cannot
        # borrow from another contrast. Unused allocations are not recycled.
        allocation = budget // len(contrasts)
        if index == len(contrasts)-1:
            allocation = remaining
        remaining -= allocation
        cfg = dict(base, evidenceDir=str(output / "evidence" / ident),
                   caseIds=list(cases), budgetUsdMicros=allocation,
                   reservationMode="rolling", profile="integrated",
                   publishVerified=False,
                   variants=[dict(strategy="Patch", enriched=True, architecture=left),
                             dict(strategy="Patch", enriched=True, architecture=right)])
        selected = select_tasks(cfg,fixture)
        maximum = validate(cfg,len(selected),authorize=False)
        if budget:
            validate(cfg,len(selected),authorize=True)
        plans.append((ident,cfg,{"id":ident,"arms":[left,right],
            "cases":[x["id"] for x in selected],"runs":2*len(selected),
            "maxPosts":2*len(selected)*cfg["maxPostsPerTrial"],
            "fullReservationUsdMicros":maximum,"allocatedUsdMicros":allocation}))
    assert sum(row["allocatedUsdMicros"] for _,_,row in plans)==budget
    return plans


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config",type=Path,help="Existing private campaign config")
    parser.add_argument("output",type=Path,help="New private plan directory")
    parser.add_argument("--cases",nargs="+",default=["routing","intervals"])
    parser.add_argument("--contrasts",nargs="+",
                        choices=[a+"-vs-"+b for a,b in CONTRASTS],
                        default=["react-vs-review","review-vs-methods","methods-vs-executive"])
    parser.add_argument("--budget-usd-micros",type=int,default=0)
    args=parser.parse_args()
    base=json.loads(args.config.read_text())
    # No key read or provider call, regardless of planned budget.
    output=args.output.resolve()
    secret=Path(base["secretFile"]).resolve()
    if not Path(base["secretFile"]).is_absolute() or secret==output or output in secret.parents:
        parser.error("Keep the key outside the plan and all evidence directories")
    fixtures=TASKS.read_bytes()
    selected=[(a,b) for name in args.contrasts for a,b in CONTRASTS if name==a+"-vs-"+b]
    # Duplicate command-line contrasts are rejected before creating any files.
    if len(set(args.contrasts))!=len(args.contrasts):
        parser.error("Duplicate contrasts")
    plans=make_plan(base,json.loads(fixtures),args.cases,selected,output,args.budget_usd_micros)
    # Pin the source revision; do not allow tracked local edits.
    repo=ROOT.parents[1]
    if subprocess.check_output(["git","-C",str(repo),"status","--porcelain","--untracked-files=no"],text=True).strip():
        parser.error("Freeze a clean SDK revision")
    revision=subprocess.check_output(["git","-C",str(repo),"rev-parse","HEAD"],text=True).strip()
    os.umask(0o077)
    output.mkdir(mode=0o700,parents=True,exist_ok=False)
    rows=[]
    for ident,cfg,row in plans:
        filename=ident+".json"
        data=json.dumps(cfg,indent=2)+"\n"
        (output/filename).write_text(data)
        rows.append(dict(row,config=filename,configSha256=hashlib.sha256(data.encode()).hexdigest()))
    summary={"schema":"nimagent.agent_model_pilot/1","sdkSha":revision,
        "fixtureSha256":hashlib.sha256(fixtures).hexdigest(),
        "plannedOnly":True,"model":base["model"],"contrasts":rows,
        "runs":sum(r["runs"] for r in rows),"maxPosts":sum(r["maxPosts"] for r in rows),
        "allocatedUsdMicros":args.budget_usd_micros,
        "note":"No model called. Each config requires separate explicit run authorization."}
    (output/"plan.json").write_text(json.dumps(summary,indent=2)+"\n")
    print(json.dumps(summary,indent=2))


if __name__=="__main__":
    main()
