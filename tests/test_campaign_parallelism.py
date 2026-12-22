"""No-inference parallel scheduler tests with real SQLite reservations."""
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as c
import campaign_live as live
import campaign
from campaign_budget import Ledger
from campaign_plan import sha256
from catalogue_omnicard import make_card


def plan(width, count=7):
    settings = dict(version=c.VERSION, models=["gpt-oss:120b"], repetitions=1,
                    catalogue_token_cap=2048, budget_usd_micros=8_000_000)
    if width > 1:
        settings["parallelism"] = width
    data = c.build_plan("a"*40, settings, {}, "b"*64)
    data["jobs"] = data["jobs"][:count]
    data["max_posts"] = sum(job["max_posts"] for job in data["jobs"])
    data["lanes"][0]["max_posts"] = data["max_posts"]
    return data


class ParallelCampaign(unittest.TestCase):
    def execute(self, width, *, throttled=False, fatal=False):
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            os.chmod(out, 0o700)
            p = plan(width)
            ledger = Ledger(out/"budget.sqlite3", p, "f"*64)
            active = 0
            peak = 0
            guard = threading.Lock()
            executed = []
            first = p["jobs"][0]["id"]
            # This fake local gateway uses the real shared ledger. No HTTP or model.
            class LocalGateway:
                endpoint = "fixture://local"
                token = "fixture-token"
                last_failure = None
                def __init__(self, *args, **kwargs): pass
                def __enter__(self): return self
                def __exit__(self, *args): pass
            def command(argv, *, cwd, env, log, timeout, started, cancel_event=None):
                nonlocal active, peak
                config = json.loads(Path(argv[argv.index("--job")+1]).read_text())
                job_id = config["job_id"]
                with guard:
                    active += 1
                    peak = max(peak, active)
                    executed.append(job_id)
                try:
                    row = ledger.reserve(job_id, 1, "e"*64)
                    time.sleep(.04)
                    if throttled and job_id == first:
                        ledger.finish(row["attempt_id"], http_status=429, reason="http_error")
                    else:
                        ledger.finish(row["attempt_id"], http_status=200,
                                      usage={"prompt_tokens":10,"completion_tokens":2,"total_tokens":12})
                    log.write_text("fixture")
                    Path(argv[argv.index("--output")+1]).write_text("{}")
                    return {"status": "failed" if fatal and job_id==first else "passed",
                            "returncode": 1 if fatal and job_id==first else 0,
                            "elapsed_seconds": .04}
                finally:
                    with guard: active -= 1
            with patch.object(live.offline, "run_process", side_effect=command), \
                 patch.object(live, "worker_result", return_value={"status":"passed"}), \
                 patch.object(live.offline, "clean_revision", return_value=p["sdk_sha"]):
                records, summary = live.execute_jobs(p,out,out,{},Path("worker"),None,
                    {"OLLAMA_API_KEY":"fixture"},ledger,LocalGateway)
                # Resume exact same evidence without reissuing any reservation.
                if not fatal:
                    prior = len(executed)
                    again, replay = live.execute_jobs(p,out,out,{},Path("worker"),None,
                        {"OLLAMA_API_KEY":"fixture"},ledger,LocalGateway)
                    self.assertEqual(len(executed),prior)
                    self.assertEqual(again,records)
                    self.assertEqual(replay,summary)
            return p, records, summary, peak, executed, ledger.attempts()

    def test_real_atomic_ledger_and_bounded_concurrency(self):
        p, records, summary, peak, executed, attempts = self.execute(3)
        self.assertEqual(peak,3)
        self.assertTrue(summary["complete"])
        self.assertEqual([r["job_id"] for r in records],[j["id"] for j in p["jobs"]])
        self.assertEqual(len(set(executed)),len(p["jobs"]))
        self.assertEqual(len(attempts),len(p["jobs"]))
        self.assertEqual([r["execution_parallelism"] for r in records],[3,3,3,3,3,3,1])
        self.assertLessEqual(summary["budget"]["accounted_usd_micros"],p["budget_usd_micros"])

    def test_throttle_reduces_later_waves_without_retry(self):
        _, records, summary, peak, executed, attempts = self.execute(4,throttled=True)
        self.assertEqual(peak,4)
        self.assertTrue(summary["complete"])
        self.assertEqual([r["execution_parallelism"] for r in records],[4,4,4,4,2,2,1])
        self.assertEqual(sum(r["http_status"]==429 for r in attempts),1)
        self.assertEqual(len(executed),len(set(executed)))

    def test_fatal_harness_error_stops_admitting_new_waves(self):
        _, records, summary, _, executed, _ = self.execute(3,fatal=True)
        self.assertFalse(summary["complete"])
        self.assertLessEqual(len(executed),3)
        self.assertTrue(any(row["status"]=="invalid_harness" for row in records))

    def test_plan_and_grant_match(self):
        self.assertNotEqual(sha256(plan(1)),sha256(plan(3)))
        c.verify_execution_grant(10,{"OMNITEST_PARALLELISM":"10"})
        for value in ("0","3","bad","999"):
            with self.assertRaises(c.offline.CampaignError):
                c.verify_execution_grant(10,{"OMNITEST_PARALLELISM":value})

    def test_card_keeps_frozen_width(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            worker=out/"worker-bin"/"catalogue-worker"
            worker.parent.mkdir()
            worker.write_bytes(b"fixture")
            settings=dict(plan(3)["settings"])
            p=c.build_plan("a"*40,settings,{},campaign.file_hash(worker))
            (out/"plan.json").write_text(json.dumps(p))
            card=make_card(out,520,sha256(p),out/"fixture.yek")
            argv=card["commands"][0]
            self.assertEqual(argv[argv.index("--parallelism")+1],"3")

    def test_atomic_concurrent_reservations_cannot_overspend(self):
        from concurrent.futures import ThreadPoolExecutor
        from campaign_budget import cost, BudgetError
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            os.chmod(out,0o700)
            p=plan(3,count=3)
            lane=p["lanes"][0]
            hold=cost(lane,lane["context_tokens_bound"],lane["max_completion_tokens"])
            p["budget_usd_micros"]=hold
            lane["budget_usd_micros"]=hold
            p["provider_budgets_usd_micros"]["ollama"]=hold
            ledger=Ledger(out/"budget.sqlite3",p,"f"*64)
            barrier=threading.Barrier(3)
            def reserve(job):
                barrier.wait(timeout=3)
                try:
                    ledger.reserve(job["id"],1,"e"*64)
                    return True
                except BudgetError:
                    return False
            with ThreadPoolExecutor(max_workers=3) as pool:
                self.assertEqual(sum(pool.map(reserve,p["jobs"])),1)
            self.assertEqual(ledger.summary()["accounted_usd_micros"],hold)

    def test_cancel_stops_real_owned_subprocess(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            stop = threading.Event()
            timer = threading.Timer(.2,stop.set)
            timer.start()
            try:
                before=time.monotonic()
                result=campaign.run_process([sys.executable,"-c","import time; time.sleep(20)"],
                    cwd=root,env=os.environ.copy(),log=root/"test.log",timeout=30,cancel_event=stop)
                self.assertEqual(result["status"],"interrupted")
                self.assertLess(time.monotonic()-before,5)
            finally: timer.cancel()


if __name__ == "__main__":
    unittest.main()
