"""Generated positive controls over the ten public editing fixtures. No model outputs."""
import hashlib
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile

from ten_edits import fixtures

def sha(data):
    return hashlib.sha256(data).hexdigest()

def git(seed, *args):
    defaults = {"HOME":str(seed.parent), "GIT_CONFIG_NOSYSTEM":"1",
                "GIT_AUTHOR_DATE":"2001-01-01T00:00:00Z","GIT_COMMITTER_DATE":"2001-01-01T00:00:00Z"}
    return subprocess.check_output(["git","-C",seed,*args], env=dict(os.environ,**defaults))

def arm(worker, mode, patch, job, dest, seed):
    structured = {"path":"settings.ini","expectedRevision":job["before"],"patch":patch.decode("utf-8")}
    call = {"name":"workEdit","id":"positive-control","arguments":json.dumps(structured,ensure_ascii=False)}
    payload = dict(job,turn={"role":"Assistant","content":"","toolCalls":[call]})
    out = subprocess.check_output([worker.resolve(),seed,dest,mode],text=True,input=json.dumps(payload))
    return json.loads(out.splitlines()[-1])

def main(worker, output):
    rows = []
    with tempfile.TemporaryDirectory(prefix="b3-fixture-controls-") as directory:
        for name, old, new, task in fixtures():
            seed = Path(directory,name,"seed")
            seed.mkdir(parents=True)
            file = seed / "settings.ini"
            file.write_bytes(old)
            git(seed,"init","-q")
            git(seed,"add",file.name)
            git(seed,"-c","user.name=Fixture","-c","user.email=fixture@invalid","commit","-qm",name)
            base = git(seed,"rev-parse","HEAD").decode().strip()
            file.write_bytes(new)
            patch = git(seed,"diff","--no-ext-diff","--no-color","--full-index","--",file.name)
            file.write_bytes(old)
            assert patch.endswith(b"\n") and old != new
            job = dict(strategy="Patch", objective=task,base=base,before=sha(old),after=sha(new))
            # The complete positive control verifies the independently fixed target bytes.
            complete = arm(worker, "original",patch,job,directory,seed)
            rejected = arm(worker, "original",patch[:-1],job,directory,seed)
            repaired = arm(worker, "normalized",patch[:-1],job,directory,seed)
            assert complete["exact"] and complete["applied"] and complete["final"] == job["after"]
            assert rejected["final"] == job["before"]
            assert not rejected["applied"] and rejected["toolCode"] == "missing_trailing_newline"
            assert repaired["formatValid"] and repaired["repairProposed"]
            # The reviewed one-hunk contract fixes the oracle before running either arm.
            should_apply = name not in {"separated-ends", "move-block"}
            assert repaired["applied"] == repaired["exact"] == should_apply
            assert repaired["final"] == (job["after"] if should_apply else job["before"])
            if not should_apply:
                assert repaired["toolCode"] == "unproven_patch_target"
            assert all(r["terminalEvents"] == r["editRequests"] == 1
                       for r in (complete, rejected, repaired))
            assert all(r["realPosts"] == 0 for r in (complete,rejected,repaired))
            assert file.read_bytes() == old
            rows.append(dict(task=name, seed=base, preimage=job["before"], expected=job["after"],
                             completeProposalSha256=sha(patch), complete=complete, missingLf=rejected,
                             normalized=repaired))
    # Never aggregate early rejections with successful writes.
    timings = {}
    for name in ("complete","missingLf","normalized"):
        for applied in (False, True):
            items = [row[name] for row in rows if row[name]["applied"] == applied]
            if items:
                timings[name + ("_written" if applied else "_refused")] = {
                    "n":len(items),"medianWallMs":median(r["elapsedNs"] / 1e6 for r in items),
                    "medianCpuMs":median(r["cpuSeconds"] * 1000 for r in items)}
    output.write_text(json.dumps(dict(kind="generated positive and negative controls",
                         stockFixtures=10, measuredProviderCalls=0,timings=timings,rows=rows),indent=2)+"\n")

if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
