"""C05g plan/accounting controls; no provider credentials or network."""
import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as c
from campaign_budget import Ledger, BudgetError
from campaign_plan import sha256
from catalogue_omnicard import make_card
import campaign_live as live


def plan(repetitions=1):
    return c.build_plan("a" * 40, {"version": c.VERSION, "models": list(c.MODELS),
                        "repetitions": repetitions, "catalogue_token_cap": 2048,
                        "budget_usd_micros": 3_000_000}, {"nim": "fixture"}, "b" * 64)


class CatalogueCampaignTests(unittest.TestCase):
    def test_matched_matrix_and_cloud_only(self):
        p = plan(2)
        self.assertEqual(len(p["jobs"]), 60)
        self.assertEqual(p["max_posts"], 720)
        self.assertEqual(p["provider_budgets_usd_micros"], {"ollama": 3_000_000})
        self.assertTrue(all(x["base_url"] == "https://ollama.com/api" for x in p["lanes"]))
        self.assertEqual(len({x["id"] for x in p["jobs"]}), 60)
        groups = {}
        for j in p["jobs"]:
            groups.setdefault(j["block_id"], []).append(j)
            self.assertNotEqual(j["initial_corpus_sha256"], j["updated_corpus_sha256"])
        for group in groups.values():
            self.assertEqual(set(x["placement"] for x in group), set(c.PLACEMENTS))
            self.assertEqual(len({x["initial_corpus_sha256"] for x in group}), 1)
            self.assertEqual(len({x["updated_corpus_sha256"] for x in group}), 1)
            self.assertEqual(len({x["context_limit_tokens"] for x in group}), 1)
        self.assertEqual(p, plan(2))
        self.assertNotEqual(c.corpus_digest(c.CASES[0], 1), c.corpus_digest(c.CASES[0], 2))

    def test_reject_duplicate_and_unverified_models(self):
        for bad in (["gpt-oss:120b", "gpt-oss:120b"], ["llama3.2"], []):
            settings = dict(plan()["settings"], models=bad)
            with self.assertRaises(ValueError):
                c.build_plan("a"*40, settings, {}, "b"*64)

    def test_ledger_preserves_reservation_and_refuses_replay(self):
        p = plan()
        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "budget.sqlite3"
            ledger = Ledger(db, p, "c"*64)
            job = p["jobs"][0]["id"]
            reserved = ledger.reserve(job, 1, "d"*64)
            self.assertGreater(reserved["reserved_usd_micros"], 0)
            ledger = Ledger(db, p, "c"*64)
            with self.assertRaises(BudgetError):
                ledger.reserve(job, 1, "d"*64)
            ledger.close_job(job)
            self.assertEqual(ledger.attempts()[0]["status"], "unknown")
            self.assertEqual(ledger.summary()["accounted_usd_micros"], reserved["reserved_usd_micros"])
            self.assertFalse(ledger.admission(job)["allowed"])

    def test_quality_gate_and_missing_cache_not_zero(self):
        p = plan()
        first = p["jobs"][0]
        other = next(x for x in p["jobs"] if x["block_id"] == first["block_id"] and x["placement"] != "omit")
        self.assertEqual(first["placement"], "omit")
        def receipt(j, passed=True):
            return {"job_id": j["id"], "status": "passed" if passed else "failed",
                    "authority_pass": True, "checks": {"quality_success": passed, "completed_questions": 3,
                    "source_reads": 1}, "metrics": {"elapsed_ms": 100}}
        def attempt(j, tokens):
            return {"job_id": j["id"], "status": "settled", "prompt_tokens": tokens,
                    "completion_tokens": 10, "cached_prompt_tokens": None, "accounted_usd_micros": 123}
        rows = [receipt(first), receipt(other)]
        attempts = [attempt(first, 100), attempt(other, 80)]
        report = c.comparison(p, rows, attempts)
        match = next(x for x in report["matched_comparisons"] if x["block_id"] == first["block_id"]
                     and x["placement"] == other["placement"])
        self.assertTrue(match["quality_matched"])
        self.assertEqual(match["delta_vs_omit"]["prompt_tokens"], -20)
        self.assertIsNone(match["delta_vs_omit"]["cached_prompt_tokens"])
        report = c.comparison(p, [receipt(first), receipt(other, False)], attempts)
        match = next(x for x in report["matched_comparisons"] if x["block_id"] == first["block_id"]
                     and x["placement"] == other["placement"])
        self.assertFalse(match["quality_matched"])
        self.assertTrue(all(x is None for x in match["delta_vs_omit"].values()))

    def test_qualifier_rejects_mismatched_corpus_placement_and_inconsistent_success(self):
        p = plan()
        j = p["jobs"][0]
        checks = {k: j[k] for k in ("placement", "catalogue_token_cap", "context_limit_tokens",
                    "initial_corpus_sha256", "updated_corpus_sha256")}
        checks.update(question_count=3, completed_questions=3, quality_success=True, citations_pass=True,
                      steps=[dict(stage=s, content_pass=True, format_pass=True, citations_pass=True,
                                  completion_pass=True) for s in ("initial", "reuse", "update")])
        r = dict(protocol="nimagent-self-service-worker/1", job_id=j["id"], case_id=j["case_id"],
                 architecture="react", content_pass=True, format_pass=True, authority_pass=True,
                 completion_pass=True, configured_before=[{"model":"react"}],
                 configured_after=[{"model":"react"}], status="passed", checks=checks,
                 metrics={"context_manifests": [{"stage": s, "catalogue_layout":
                      {"requestedPlacement": "omit", "admittedReports":0}} for s in ("initial","reuse","update")]})
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "result.json"
            path.write_text(json.dumps(r))
            self.assertEqual(live.worker_result(path, j), r)
            for key, value in (("placement", "decision_tail"), ("updated_corpus_sha256", "bad"),
                               ("citations_pass", False)):
                bad = copy.deepcopy(r)
                bad["checks"][key] = value
                path.write_text(json.dumps(bad))
                with self.assertRaises(c.offline.CampaignError):
                    live.worker_result(path, j)


    def test_omnitest_card_is_explicit_pinned_and_cloud_only(self):
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            bin_dir = out / "worker-bin"
            bin_dir.mkdir()
            worker = bin_dir / "catalogue-worker"
            worker.write_bytes(b"fixture")
            p = c.build_plan("a"*40, plan()["settings"], {}, c.offline.file_hash(worker))
            (out / "plan.json").write_text(json.dumps(p))
            with self.assertRaises(ValueError):
                make_card(out, 501, "0"*64, "/private/keys")
            card = make_card(out, 501, sha256(p), "/private/keys")
            self.assertEqual(card["version"], p["sdk_sha"])
            self.assertTrue(card["test_dir"])
            self.assertEqual(card["providers"], ["ollama"])
            self.assertFalse(card["redo"])
            self.assertIn("--live", card["commands"][0])
            self.assertIn(sha256(p), card["commands"][0])
            self.assertNotIn("api_key", card)

    def test_live_without_preparation_never_loads_credentials(self):
        with tempfile.TemporaryDirectory() as td, patch.object(c.offline, "clean_revision", return_value="a"*40), \
                patch.object(c, "load_credentials") as keys, patch.object(c, "preflight_availability") as get:
            with self.assertRaises(c.offline.CampaignError):
                c.main(["--live", "--output", str(Path(td) / "new"), "--budget-usd", "3"])
            keys.assert_not_called()
            get.assert_not_called()


if __name__ == "__main__":
    unittest.main()
