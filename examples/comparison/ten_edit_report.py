"""Verify all saved workspaces and aggregate the byte-exact verdicts."""
import argparse
import csv
import hashlib
import json
import sqlite3
from pathlib import Path

from ten_edits import fixtures


def summarize(directories):
    cases = {name:(before,after) for name,before,after,_ in fixtures()}
    rows, sessions, workspaces, bases = {}, set(), set(), {}
    ledgers = []
    for directory in directories:
        config = json.loads((directory / "settings.json").read_text())
        model = config["model"]
        manifest = json.loads((directory / "manifest.json").read_text())
        if len(manifest["tasks"]) != len(cases):
            raise ValueError("Missing fixture from manifest")
        for job in manifest["tasks"]:
            name = job["name"]
            before, after = cases[name]
            if (hashlib.sha256(before).hexdigest() != job["before"] or
                    hashlib.sha256(after).hexdigest() != job["after"] or
                    bases.setdefault(name,job["base"]) != job["base"]):
                raise ValueError("Seed or oracle differs between trials")
            for strategy in ("Patch","Hashline"):
                path = directory/name/(strategy+".json")
                if not path.is_file():
                    continue
                data = json.loads(path.read_text())
                workspace = Path(data["workspace"])
                if (data["initialHistoryEntries"] != 0 or data["session"] in sessions or
                        workspace in workspaces or data["base"] != job["base"] or data["model"] != model):
                    raise ValueError("Trial isolation check failed")
                sessions.add(data["session"])
                workspaces.add(workspace)
                actual = (workspace / "settings.ini").read_bytes()
                if (actual == after) != data["verified"]:
                    raise ValueError("Independent file verification disagrees with stored verdict")
                key = (model,strategy,name)
                if key in rows and rows[key]["posts"]:
                    raise ValueError("Multiple inference runs for the same arm")
                resources = directory/name/(strategy+".resources.json")
                sample = json.loads(resources.read_text()) if resources.is_file() else None
                rows[key] = dict(model=model,task=name,strategy=strategy,
                    verified=data["verified"],session=data["session"],initialHistoryEntries=0,
                    posts=data["providerPosts"],readCalls=data["readRequests"],editCalls=data["editRequests"],
                    runStatus=data["execution"].get("runStatus"),code=data["execution"].get("runCode"),
                    seconds=round(data["elapsedNs"]/1e9,3),inputBytes=len(before),outputBytes=len(actual),
                    reportSha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                    minHostAvailableBytes=sample["minAvailable"] if sample else None,
                    maxOllamaBytes=sample["maxServiceBytes"] if sample else None)
        ledger = directory / "budget.sqlite"
        if ledger.exists():
            with sqlite3.connect(f"file:{ledger}?mode=ro",uri=True) as db:
                posts,known,charge,held=db.execute("""select count(*),count(charged),
                    coalesce(sum(charged),0), sum(case when charged is null then reserved else 0 end)
                    from attempts""").fetchone()
                ledgers.append(dict(model=model,run=directory.name,attempts=posts,settled=known,
                    upperCostUsdMicros=charge,unresolvedUsdMicros=held))
    return list(rows.values()), ledgers


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--csv",required=True,type=Path)
    cli.add_argument("--billing",required=True,type=Path)
    cli.add_argument("directories",nargs="+",type=Path)
    args=cli.parse_args()
    rows, ledgers = summarize(args.directories)
    with args.csv.open("w",newline="") as output:
        writer=csv.DictWriter(output,fieldnames=list(rows[0]),lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    args.billing.write_text(json.dumps(ledgers,indent=2)+"\n")
    print(f"{len(rows)} distinct arms with fresh sessions, verified against on-disk bytes")
