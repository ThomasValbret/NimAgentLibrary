"""Package consumer check. Provide the installed pair binary as the only argument."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path
from campaign import ROOT, TASKS, ARCHITECTURES, select_tasks, validate
from model_pilot import CONTRASTS, make_plan

def main(worker):
    sample = json.loads((ROOT / "config.example.json").read_text())
    tasks = json.loads(TASKS.read_text())
    assert len({t["id"] for t in tasks}) == 6
    assert "unavailable" in [t["id"] for t in tasks if t["checks"] is None]
    with tempfile.TemporaryDirectory(prefix="nimagent-preflight-") as tmp:
        root = Path(tmp)
        cfg = dict(sample, secretFile=str(root / "no-key"), evidenceDir=str(root / "evidence"),
                   model=sample["model"], modelContextTokens=400000,
                   inputUsdMicrosPerMillion=1000000, outputUsdMicrosPerMillion=4500000,
                   budgetUsdMicros=50000000)
        for key in cfg:
            invalid = cfg.copy()
            del invalid[key]
            try: validate(invalid, len(tasks))
            except (ValueError, KeyError): pass
            else: raise AssertionError(f"Missing {key} accepted")
        for invalid in [dict(cfg, budgetUsdMicros=1), dict(cfg, modelContextTokens=1),
                        dict(cfg, apiKey="sentinel"), dict(cfg, outputUsdMicrosPerMillion=1)]:
            try: validate(invalid, len(tasks))
            except ValueError: pass
            else: raise AssertionError("Unsafe configuration accepted")
        reduced = dict(cfg,maxPostsPerTrial=1)
        assert validate(reduced,len(tasks))*cfg["maxPostsPerTrial"] == validate(cfg,len(tasks))
        # Offline preparation remains possible with the delivered spending limit.
        cfg["budgetUsdMicros"] = 0
        for variants in [
            [{"strategy":"Patch","enriched":False},{"strategy":"Hashline","enriched":True}],
            [{"strategy":"Patch","enriched":True},{"strategy":"Patch","enriched":True}]]:
            try: validate(dict(cfg,variants=variants),len(tasks),authorize=False)
            except ValueError: pass
            else: raise AssertionError("Confounded or duplicate arms accepted")
        behavior = json.loads((ROOT / "behavior.example.json").read_text())["variants"]
        assert validate(dict(cfg,variants=behavior),len(tasks),authorize=False) > 0
        mixed = [behavior[0],dict(behavior[1],strategy="Hashline")]
        try: validate(dict(cfg,variants=mixed),len(tasks),authorize=False)
        except ValueError: pass
        else: raise AssertionError("Confounded behavior trial accepted")
        path = root / "config.json"
        path.write_text(json.dumps(cfg))
        call = [sys.executable, str(ROOT / "campaign.py")]
        assert subprocess.run(call+["run", str(path), worker], capture_output=True).returncode != 0
        subprocess.run(call+["prepare",str(path),worker], check=True)
        for task in tasks:
            pair = root / "evidence" / task["id"]
            a,b = [json.loads((pair / (s+".json")).read_text()) for s in ("esPatch","esHashline")]
            assert a["session"] != b["session"] and a["workspace"] != b["workspace"]
            assert a["base"] == b["base"] and a["model"] == b["model"]
            assert a["maxPosts"] == b["maxPosts"] and a["maxInferences"] == b["maxInferences"]
            assert a["sends"] == b["sends"] == 0
            for row in (a,b):
                workspace = Path(row["workspace"])
                assert set(subprocess.check_output(["git","-C",str(workspace),"ls-files"],text=True).splitlines()) == set(task["files"])
                assert all((workspace / name).read_text() == data for name,data in task["files"].items())
            for row,field in ((a,"patch"),(b,"edits")):
                edits=[s["function"] for s in row["initialSchema"] if s["function"]["name"]=="workEdit"]
                assert len(edits)==1 and field in edits[0]["parameters"]["properties"]
        cfg.update(variants=behavior,evidenceDir=str(root / "behavior-evidence"))
        path.write_text(json.dumps(cfg))
        subprocess.run(call+["prepare",str(path),worker],check=True)
        for task in tasks:
            pair = Path(cfg["evidenceDir"]) / task["id"]
            arms = [json.loads((pair / f"arm-{i}.json").read_text()) for i in range(2)]
            assert [a["behavior"] for a in arms] == ["pmFixed","pmReactive"]
            assert all(a["sends"] == 0 and a["strategy"] == "esPatch" for a in arms)
        # Architecture plans use the same fixed editor and compare one profile at a time.
        plans=make_plan(cfg,tasks,["routing","intervals"],CONTRASTS,root/"pilot",0)
        assert len(plans)==7 and sum(r["runs"] for _,_,r in plans)==28
        assert {a for _,_,r in plans for a in r["arms"]}==set(ARCHITECTURES)
        for _,settings,row in plans:
            assert row["allocatedUsdMicros"]==0 and len(select_tasks(settings,tasks))==2
        for invalid in [[], ["routing","routing"], ["absent"], "routing"]:
            try: select_tasks(dict(cfg,caseIds=invalid),tasks)
            except ValueError: pass
            else: raise AssertionError("Invalid selected case IDs accepted")
        # Actually prepare every architecture through the same installed consumer.
        # One real Git fixture per contrast; no provider call, no Docker needed.
        for ident,settings,row in plans:
            settings["caseIds"]=["routing"]
            path.write_text(json.dumps(settings))
            subprocess.run(call+["prepare",str(path),worker],check=True)
            pair=Path(settings["evidenceDir"])/"routing"
            first,second=[json.loads((pair/f"arm-{i}.json").read_text()) for i in range(2)]
            assert [a["effectiveArchitecture"]["model"] for a in (first,second)]==row["arms"]
            assert first["session"]!=second["session"] and first["base"]==second["base"]
            assert first["strategy"]==second["strategy"]=="esPatch"
            assert first["sends"]==second["sends"]==0
        assert not Path(cfg["secretFile"]).exists()
    print("PASS prepared pairs and all eight model configurations, zero sends, private oracles")
if __name__ == "__main__": main(sys.argv[1])
