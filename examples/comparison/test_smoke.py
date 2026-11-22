"""Run the development pair at zero budget and verify its files and receipts."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent


def main(worker, directory):
    directory.mkdir(mode=0o700, parents=True, exist_ok=False)
    cfg = json.loads((ROOT / "config.example.json").read_text())
    evidence = directory / "evidence"
    cfg.update(secretFile=str(directory / "does-not-exist"), evidenceDir=str(evidence),
               publishVerified=True, budgetUsdMicros=0, maxSteps=8, maxInferencesPerTrial=8)
    path = directory / "settings.json"
    path.write_text(json.dumps(cfg))
    subprocess.run([sys.executable, str(ROOT / "campaign.py"), "smoke", str(path), str(worker)],
                   check=True)
    base = evidence / "development-double"
    rows = [json.loads((base / (name + ".json")).read_text()) for name in ("esPatch","esHashline")]
    assert rows[0]["session"] != rows[1]["session"] and rows[0]["workspace"] != rows[1]["workspace"]
    assert rows[0]["base"] == rows[1]["base"]
    for row in rows:
        measured = row["result"]
        assert row["simulation"] and row["status"] == "finished" and measured["verified"], row
        assert measured["providerPosts"] == 0 and measured["editRequests"] == 1, row
        assert row["publicCheck"]["redRevision"] == row["publicCheck"]["initialRevision"]
        assert row["publicCheck"]["greenRevision"] == row["publicCheck"]["finalRevision"]
        for operation in (row["oracleOperation"],row["publicCheck"]["finalOperation"]):
            receipt = json.loads((base / ("verifier-" + str(row["arm"])) /
                                 (operation + ".result.json")).read_text())
            assert receipt["status"] == "applied" and receipt["cleanupConfirmed"] and receipt["elapsedMs"] > 0
        assert min(measured[k] for k in ("preparationNs","publicationNs","verificationNs")) > 0
        publication = measured["candidate"]["publication"]
        assert publication["published"] and not publication["reconciliationRequired"]
        published = subprocess.check_output(["git","-C",str(base / "seed"),"show",
                                             publication["commit"] + ":example.nim"],text=True)
        assert published == "func double*(x: int): int = x * 2\n"
    for self_row,peer in zip(rows,reversed(rows)):
        peer_commit = peer["result"]["candidate"]["publication"]["commit"]
        assert subprocess.run(["git","-C",self_row["workspace"],"cat-file","-e",peer_commit],
                              capture_output=True).returncode != 0
    assert (base / "seed" / "example.nim").read_text() == "func double*(x: int): int = x\n"
    regressed = evidence / "development-stale-green"
    for name in ("esPatch","esHashline"):
        row = json.loads((regressed / (name + ".json")).read_text())
        assert row["oracleExit"] == 0 and row["publicCheck"]["finalExit"] == 1, row
        assert row["publicCheck"]["greenRevision"] == ""
        assert row["result"]["verified"] is False and row["result"]["candidate"]["publication"] is None
    print("PASS stale green refused despite passing hidden oracle")
    print("PASS two independent scripted agents, public and hidden checks, two published refs, zero POST")


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("worker",type=Path)
    cli.add_argument("directory",type=Path)
    args = cli.parse_args()
    main(args.worker.resolve(), args.directory.resolve())
