"""No network, source checkout or provider required for the Click panel contract."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as campaign
import click_oracle as oracle
import click_panel as panel


def plan(**overrides):
    settings = dict(models=["deepseek-v4.1-flash:1017", "mimo-v2.6-pro", "glm-5.3-flash", "gemma4:31b"],
                    catalogue_token_cap=2048, context_limit_tokens=131072, repetitions=1,
                    budget_usd_micros=20_000_000, editor_modes=list(panel.EDITORS),
                    corpus_profile="click", max_steps=24, max_completion_tokens=8192,
                    parallelism=10, inference_pool="inference-ollama", inference_wait_seconds=60)
    return campaign.build_plan("a" * 40, settings | overrides, {}, "b" * 64)


class ClickPanel(unittest.TestCase):
    def test_matched_schedule_and_six_consumers(self):
        p = plan()
        self.assertEqual(len(p["jobs"]), 576)
        self.assertEqual(p["max_posts"], 13824)
        self.assertEqual(len({j["id"] for j in p["jobs"]}), 576)
        self.assertEqual(Counter(r["stratum"] for r in panel.CASES.values()), {"0-2":8, "3-9":8, "10+":8})
        self.assertEqual(set(oracle.MISSIONS), {r["id"] for r in panel.CASES.values()})
        self.assertEqual(oracle.CASES, panel.CASES)
        for i in range(0, 576, 6):
            block = p["jobs"][i:i+6]
            self.assertEqual(len({(j["lane_id"], j["case_id"], j["initial_corpus_sha256"])
                                  for j in block}), 1)
            self.assertEqual({j["editor_mode"] for j in block}, set(panel.EDITORS))
            for j in block:
                self.assertEqual(j["placement"], "omit")
                self.assertEqual(j["max_tool_calls"], 24)
                self.assertEqual(j["harness_source"], "click_" + j["editor_mode"])
        for mode in panel.EDITORS:
            text = (panel.DATA / ("click_" + mode + ".nim")).read_text()
            self.assertEqual([x for x in text.splitlines() if x.startswith("import")], ["import nimagent"])
            self.assertNotIn("mission", text.lower())
            self.assertNotIn("Click", text)
        for case in panel.CASES.values():
            self.assertNotIn(case["reference"], oracle.MISSIONS[case["id"]])
            self.assertNotEqual(case["initial"], case["target"])

    def test_refuse_unmatched_and_historical_mix(self):
        for bad in (dict(editor_modes=["compact"]), dict(architectures=["review"]),
                    dict(arms=["omit=stable", "before_history=stable"]), dict(editor_repetitions={}),
                    dict(corpus_profile="repair"), dict(effort_modes=["standard"])):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                plan(**bad)

    def test_missing_and_unpriced_not_losses_and_cost_of_failures_retained(self):
        p = plan()
        cells = campaign.comparison(p, [], [])["cells"][:6]
        self.assertTrue(all(g["matched"] == 0 for g in panel.compare(cells)["groups"]))
        for c in cells:
            c.update(status="passed", quality_pass=True, usage_complete=True, prompt_tokens=300,
                     completion_tokens=100, edit_argument_bytes=250, accounted_usd_micros=1000)
        cells[0].update(status="failed", quality_pass=False)
        cells[3].update(completion_tokens=70, edit_argument_bytes=110)
        groups = {r["editor"]:r for r in panel.compare(cells)["groups"]}
        self.assertEqual(groups["compact"]["both_pass_completion_tokens_delta"], -30)
        self.assertEqual(groups["compact"]["both_pass_edit_argument_bytes_delta"], -140)
        self.assertEqual(groups["separate"]["baseline"], "declared")
        self.assertEqual(groups["hashline"]["editor_only"], 1)
        self.assertIsNone(groups["hashline"]["both_pass_completion_tokens_delta"])
        self.assertIsNone(groups["exact"]["usd_micros_per_success"])
        again = [c | dict(repetition=2, quality_pass=True, status="passed") for c in cells]
        self.assertEqual(panel.compare(cells + again)["groups"][0]["usd_micros_per_success"], 2000)
        cells[2]["usage_complete"] = False
        self.assertTrue(all(g["matched"] == 0 for g in panel.compare(cells)["groups"]))

    def test_absent_layout_only_on_click_without_rows(self):
        job = plan()["jobs"][0]
        manifest = {"stage":"initial", "catalogue_layout":None, "catalogue_rows":[]}
        result = {"authority_pass":True, "metrics":{"context_manifests":[manifest]}}
        check = campaign.live.validate_catalogue_manifests
        self.assertEqual(check(result, job, ["initial"]), [manifest])
        with self.assertRaises(campaign.offline.CampaignError):
            check(result, job | {"case_id":"catalogue-code"}, ["initial"])
        manifest["catalogue_rows"].append({})
        with self.assertRaises(campaign.offline.CampaignError):
            check(result, job, ["initial"])

    def test_host_vets_alternate_solution_order_and_immutable_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            root, seed = cache / "candidate", cache / "initial"
            name = "src/click/example.py"
            for tree, body in [(root, "fixed"), (seed, "before")]:
                (tree / name).parent.mkdir(parents=True)
                (tree / name).write_text(body)
                (tree / "tests.py").write_text("assert True")
            def sha(value):
                return hashlib.sha256(value.encode()).hexdigest()
            final = oracle.digest(root)
            case = dict(start="initial", initial=oracle.digest(seed), target=sha("another solution"))
            job = plan()["jobs"][0]
            actions = [dict(kind="edit", strategy="exact", ordinal=1, inference=1, action_id="a",
                            path_sha256=sha(name), revision=sha("fixed")),
                       dict(kind="verify", passed=True, ordinal=2, inference=2, action_id="b",
                            snapshot_sha256=final, exit_code=0)]
            repair = dict(initial_negative_control=True, final_snapshot_sha256=final, actions=actions,
                          changed_files=1, verified_edit_count=1, agent_verified_final=True,
                          hidden_pass=True, hidden_exit_code=0)
            step = dict(repair=repair, citations_pass=True, content_pass=True, completion_pass=True,
                        run_status="rsCompleted")
            result = dict(status="passed", configured_before=[{}], configured_after=[{}],
                          authority_pass=True, content_pass=True, completion_pass=True,
                          checks=dict(steps=[step], quality_success=True, recoverable_quality_success=True))
            graph = dict(settings=dict(editor_contract="exact"), nodes=[dict(id="tool_work_edit", count=1)])
            with patch.dict(panel.CASES, {job["case_id"]: case}), patch(
                    "harness_graph_evidence.configuration_graph", return_value=graph):
                panel.verify_workspace(job, result, root, cache)
                actions.reverse()
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)
                actions.reverse()
                (root / "tests.py").write_text("changed")
                repair["final_snapshot_sha256"] = actions[-1]["snapshot_sha256"] = oracle.digest(root)
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)


if __name__ == "__main__":
    unittest.main()
