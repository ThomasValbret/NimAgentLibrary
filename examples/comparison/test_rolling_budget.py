import json
import sqlite3
import tempfile
import unittest
from pathlib import Path

from campaign import validate
from rolling_budget import account, cost


class Budget(unittest.TestCase):
    def test_reservations_survive_restart_and_require_complete_usage(self):
        cfg = json.loads(Path(__file__).with_name("config.example.json").read_text())
        cfg.update(reservationMode="rolling",secretFile="/unused",evidenceDir="/evidence")
        hold = cost(cfg,cfg["modelContextTokens"],cfg["maxCompletionTokens"])
        cfg["budgetUsdMicros"] = hold + 100
        validate(cfg,6)
        with self.assertRaises(ValueError):
            validate(dict(cfg,reservationMode="full"),6)
        reserve = dict(id="a",trial="fixture/0",phase="reserve")
        settle = dict(reserve,phase="settle",responseId="chatcmpl-1",model=cfg["model"],
                      tier="default",usage={"prompt_tokens":80,"completion_tokens":20,"total_tokens":100})
        with tempfile.TemporaryDirectory() as root:
            dbpath = Path(root) / "budget"
            db = sqlite3.connect(dbpath)
            account(cfg,reserve,db)
            db.close()
            db = sqlite3.connect(dbpath)
            for changes in ({"trial":"fixture/1"},{"id":"wrong"},{"model":"other"},{"tier":"priority"},
                            {"usage":{}},{"usage":dict(settle["usage"],prompt_tokens=True)},
                            {"usage":dict(settle["usage"],total_tokens=101)}):
                with self.assertRaises((KeyError,ValueError)):
                    account(cfg,dict(settle,**changes),db)
                with self.assertRaises(ValueError):
                    account(cfg,dict(reserve,id="b"),db)
            account(cfg,settle,db)
            with self.assertRaises(ValueError):
                account(cfg,settle,db)
            with self.assertRaises(ValueError):
                account(cfg,dict(reserve,id="b"),db)
            self.assertEqual(db.execute("select charged from attempts").fetchone(),(150,))
            db.close()


if __name__ == "__main__":
    unittest.main()
