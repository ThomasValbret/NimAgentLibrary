"""Durable reservations for one sequential standard-tier text campaign."""
import json
import sqlite3
import sys
from pathlib import Path


def cost(cfg, prompt, completion):
    return (prompt * cfg["inputUsdMicrosPerMillion"] +
            completion * cfg["outputUsdMicrosPerMillion"] + 999999) // 1000000


def account(cfg, request, db):
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("""CREATE TABLE IF NOT EXISTS attempts (
            id TEXT PRIMARY KEY, trial TEXT NOT NULL, reserved INTEGER NOT NULL,
            charged INTEGER, prompt INTEGER, completion INTEGER, response_id TEXT UNIQUE)""")
        id_, trial = request["id"], request["trial"]
        if request["phase"] == "reserve":
            total, pending = db.execute("""SELECT COALESCE(SUM(COALESCE(charged,reserved)),0),
                COUNT(*) - COUNT(charged) FROM attempts""").fetchone()
            hold = cost(cfg, cfg["modelContextTokens"], cfg["maxCompletionTokens"])
            if pending or total + hold > cfg["budgetUsdMicros"]:
                raise ValueError("Outstanding reservation or insufficient campaign balance")
            db.execute("INSERT INTO attempts(id,trial,reserved) VALUES(?,?,?)", (id_,trial,hold))
        elif request["phase"] == "settle":
            model, tier, usage = request["model"], request["tier"], request["usage"]
            p, c, total = (usage[k] for k in ("prompt_tokens","completion_tokens","total_tokens"))
            if (model != cfg["model"] or tier != "default" or not request["responseId"]
                    or any(type(n) is not int for n in (p,c,total))
                    or not 0 < p <= cfg["modelContextTokens"]
                    or not 0 <= c <= cfg["maxCompletionTokens"] or total != p+c):
                raise ValueError("Unknown or inconsistent billed usage")
            charged = cost(cfg,p,c)
            result = db.execute("""UPDATE attempts SET charged=?,prompt=?,completion=?,response_id=?
                WHERE id=? AND trial=? AND charged IS NULL AND reserved>=?""",
                (charged,p,c,request["responseId"],id_,trial,charged))
            if result.rowcount != 1:
                raise ValueError("No matching open reservation")
        else:
            raise ValueError("Unknown settlement operation")


if __name__ == "__main__":
    cfg = json.loads(Path(sys.argv[1]).read_text())
    db = sqlite3.connect(Path(cfg["evidenceDir"]) / "budget.sqlite")
    try:
        db.execute("PRAGMA synchronous=FULL")
        account(cfg,json.load(sys.stdin),db)
    finally:
        db.close()
