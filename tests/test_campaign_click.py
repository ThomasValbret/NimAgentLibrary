"""No network, source checkout or provider required for the Click panel contract."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as campaign
import click_oracle as oracle
import click_panel as panel
from campaign_trace_evidence import question_diagnostics


def plan(**overrides):
    settings = dict(models=["deepseek-v4.1-flash:1017", "mimo-v2.6-pro", "glm-5.3-flash", "gemma4:31b"],
                    catalogue_token_cap=2048, context_limit_tokens=131072, repetitions=1,
                    budget_usd_micros=20_000_000, editor_modes=list(panel.EDITORS),
                    corpus_profile="click", max_steps=24, max_completion_tokens=8192,
                    parallelism=10, inference_pool="inference-ollama", inference_wait_seconds=60)
    return campaign.build_plan("a" * 40, settings | overrides, {}, "b" * 64)


class ClickPanel(unittest.TestCase):
    def test_pilot_retains_matching_and_separates_tool_and_model_limits(self):
        p = plan(corpus_profile="click-pilot", max_steps=32, max_completion_tokens=16384)
        self.assertEqual(len(p["jobs"]), 144)
        self.assertEqual(p["max_posts"], 4608)
        self.assertEqual(Counter(panel.CASES[k]["stratum"] for k in panel.PILOT),
                         {"0-2":2, "3-9":2, "10+":2})
        self.assertIn("catalogue-click-C22D77D", panel.PILOT)
        self.assertIn("catalogue-click-C07B86A", panel.PILOT)
        self.assertTrue(all(lane["max_completion_tokens"] == 16384 for lane in p["lanes"]))
        blocks = Counter()
        for job in p["jobs"]:
            self.assertEqual((job["max_posts"], job["max_steps"], job["max_tool_calls"]), (32,32,64))
            self.assertEqual(job["placement"], "omit")
            blocks[job["case_id"],job["lane_id"],job["editor_mode"]] += 1
        self.assertEqual(blocks, Counter((key,lane["id"],mode) for key in panel.PILOT
                                         for lane in p["lanes"] for mode in panel.EDITORS))
        groups = campaign.comparison(p, [], [])["click_panel"]["groups"]
        self.assertEqual(len(groups), 4*3*6)
        self.assertTrue(all(g["matched"] == 0 and g["planned"] == 2 for g in groups))
        for bad in (dict(max_completion_tokens=16384),
                    dict(corpus_profile="click-pilot", editor_modes=["exact"]),
                    dict(corpus_profile="click-pilot", max_completion_tokens=16384, context_limit_tokens=16384)):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                plan(**bad)

    def test_import_error_needs_a_passing_reference_in_the_same_suite(self):
        message = ("ImportError while loading conftest '/project/tests/conftest.py'.\n"
                   "src/click/formatting.py:3: SyntaxError: invalid syntax")
        check = Mock(return_value=oracle.Verdict(0, "passed", 0))
        for code, text in [(4, "usage: pytest"), (4, "ImportError while loading conftest"),
                           (1, "bwrap: failure"), (4, "bwrap: failure\n" + message),
                           (0, "no tests ran"), (3, message), (5, message)]:
            self.assertEqual(oracle.classify(code, text, check).exit_code, 2)
        self.assertEqual(oracle.classify(4, message).exit_code, 2)
        check.assert_not_called()
        self.assertEqual(oracle.classify(4, message, check), oracle.Verdict(1, "candidate_import", 4, 0))
        check.assert_called_once_with()
        check.return_value = oracle.Verdict(1, "tests_failed", 1)
        self.assertEqual(oracle.classify(4, message, check), oracle.Verdict(2, "reference_failed", 4, 1))
        check.return_value = oracle.Verdict(124, "timeout", 124)
        self.assertEqual(oracle.classify(4, message, check).exit_code, 124)

    def test_measure_actual_hunks_independently_of_the_reference_band(self):
        with tempfile.TemporaryDirectory() as tmp:
            initial, final = Path(tmp)/"before", Path(tmp)/"after"
            for root in (initial, final):
                (root/"src").mkdir(parents=True)
            a, b = [root/"src/example.py" for root in (initial, final)]
            a.write_text("a\nb\nc\nd\ne\n")
            b.write_text("a\nX\nd\nY\nZ\n")
            self.assertEqual(oracle.source_delta(initial, final),
                             dict(removed=3, added=3, largest_removed=2, largest_added=2))
            b.write_text(a.read_text() + "last\n")
            self.assertEqual(oracle.source_delta(initial, final)["largest_removed"], 0)
            self.assertEqual(oracle.source_delta(initial, initial)["largest_added"], 0)

    def test_repair_diagnostics_are_bounded_and_survive_reprojection(self):
        delta = dict(added=10, removed=4, largest_added=6, largest_removed=2)
        verdict = dict(kind="candidate_import", process_exit=4, reference_exit=0,
                       source_delta=delta, reference_delta=delta, stderr="PRIVATE")
        repair = dict(hidden_exit_code=1, hidden_verdict=verdict,
                      edit_failures={"invalid_anchor":2,"stale_revision":1})
        projected = question_diagnostics({"repair":repair})
        self.assertEqual(projected["repair_hidden_exit_code"], 1)
        self.assertEqual(projected["repair_hidden_verdict"]["source_delta"], delta)
        self.assertEqual(projected["repair_edit_failures"], repair["edit_failures"])
        self.assertNotIn("PRIVATE", json.dumps(projected))
        for key in ("repair_hidden_exit_code", "repair_hidden_verdict", "repair_edit_failures"):
            self.assertEqual(question_diagnostics(projected)[key], projected[key])
            self.assertNotIn(key, question_diagnostics({}))
        delta.update(largest_removed=5)
        for bad in ({"invalid_anchor":True}, {"other":129}, {"PRIVATE":1}):
            repair["edit_failures"] = bad
            filtered = question_diagnostics({"repair":repair})
            self.assertNotIn("source_delta", filtered["repair_hidden_verdict"])
            self.assertNotIn("repair_edit_failures", filtered)
        verdict["kind"] = "PRIVATE"
        self.assertNotIn("repair_hidden_verdict", question_diagnostics({"repair":repair}))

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
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)
                receipt = cache/"private"/"click-verdict.json"
                receipt.parent.mkdir()
                repair["hidden_verdict"] = dict(exit_code=0, kind="passed", process_exit=0, reference_exit=None)
                receipt.write_text(json.dumps(repair["hidden_verdict"]))
                panel.verify_workspace(job, result, root, cache)
                repair["hidden_verdict"]["process_exit"] = 4
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)
                repair["hidden_verdict"]["process_exit"] = 0
                # A changed candidate that cannot load is a failure after
                # the private process proves the reference can load and pass.
                repair.update(hidden_exit_code=1, hidden_pass=False,
                              hidden_verdict=dict(exit_code=1, kind="candidate_import",
                                                  process_exit=4, reference_exit=0))
                step["content_pass"] = result["content_pass"] = False
                result.update(status="failed")
                result["checks"].update(quality_success=False, recoverable_quality_success=False)
                receipt.write_text(json.dumps(repair["hidden_verdict"]))
                panel.verify_workspace(job, result, root, cache)
                repair["hidden_verdict"]["reference_exit"] = 1
                receipt.write_text(json.dumps(repair["hidden_verdict"]))
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)
                repair["hidden_verdict"]["reference_exit"] = 0
                receipt.write_text(json.dumps(repair["hidden_verdict"]))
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
