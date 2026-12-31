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
    def test_confirmation_schedules_only_the_exact_and_compact_click_pair(self):
        opts = dict(corpus_profile="click-confirmation", editor_modes=list(panel.CONFIRM_EDITORS),
                    models=["gemma4:31b"], repetitions=2, max_steps=32,
                    max_completion_tokens=16384)
        p = plan(**opts)
        self.assertEqual(p["max_posts"], 128)
        self.assertEqual([j["harness_source"] for j in p["jobs"]],
                         ["paired_exact", "paired_compact_inline",
                          "paired_compact_inline", "paired_exact"])
        self.assertEqual({j["case_id"] for j in p["jobs"]}, {"catalogue-click-C22D77D"})
        self.assertTrue(all(j["placement"] == "omit" and j["max_tool_calls"] == 64
                            for j in p["jobs"]))
        for left, right in zip(p["jobs"][::2], p["jobs"][1::2]):
            self.assertEqual(left["initial_corpus_sha256"], right["initial_corpus_sha256"])
        rows = campaign.comparison(p, [], [])["click_panel"]
        self.assertEqual(rows["schema"], "click-editors/confirmation/1")
        self.assertEqual(rows["groups"][1]["baseline"], "exact")
        self.assertEqual(rows["groups"][1]["planned"], 2)
        self.assertEqual(rows["groups"][1]["matched"], 0)
        with self.assertRaises(ValueError):
            plan(**(opts | {"editor_modes": ["exact", "compact_inline", "exact_reserve"]}))

    def test_only_omit_is_a_valid_explicit_fixed_catalogue_arm(self):
        self.assertEqual(campaign.selected_arms({"arms": ["omit=stable"]}), [("omit", "stable")])
        with self.assertRaises(ValueError):
            campaign.selected_arms({"arms": ["before_history=handoff"]})

    def test_recovery_plan_pairs_and_receipts(self):
        opts = dict(corpus_profile="click-recovery", editor_modes=list(panel.RECOVERY_EDITORS),
                    max_steps=32, max_completion_tokens=16384)
        p = plan(**opts)
        self.assertEqual((len(p["jobs"]), p["max_posts"]), (48,1536))
        for i in range(0,48,4):
            block = p["jobs"][i:i+4]
            modes = [j["editor_mode"] for j in block]
            self.assertEqual(set(modes), set(panel.RECOVERY_EDITORS))
            for mode in ("exact","compact_inline"):
                self.assertEqual(abs(modes.index(mode) - modes.index(mode+"_retry")), 1)
            for j in block:
                self.assertEqual(j["harness_source"], "paired_" + j["editor_mode"])
                self.assertEqual((j["placement"],j["max_tool_calls"]), ("omit",64))
        for mode in ("exact","compact_inline"):
            original = (panel.DATA / ("paired_" + mode + ".nim")).read_text()
            retry = (panel.DATA / ("paired_" + mode + "_retry.nim")).read_text()
            self.assertEqual(retry.replace("  cfg.truncatedResponseRetries = 1\n", ""), original)
        cells = campaign.comparison(p, [], [])["cells"][:4]
        for c in cells:
            retry = c["editor_mode"].endswith("_retry")
            c.update(status="passed" if retry else "failed", quality_pass=retry, usage_complete=True,
                     accounted_usd_micros=1000, question_diagnostics={"initial":{
                         "repair_truncation_retries":int(retry),"run_code":"" if retry else "output_truncated",
                         "repair_hidden_pass":retry}})
        comparisons = panel.compare(cells)["recovery_pairs"]
        for pair in comparisons:
            self.assertEqual(pair["matched"], 1)
            self.assertEqual(pair["retry_only"], 1)
            self.assertEqual(pair[pair["editor"]]["truncated"], 1)
            self.assertEqual(pair[pair["editor"]+"_retry"]["retries"], 1)
        self.assertEqual(question_diagnostics({"repair":{"truncation_retries":1}})["repair_truncation_retries"],1)
        self.assertNotIn("repair_truncation_retries", question_diagnostics({"repair":{"truncation_retries":3}}))
        with self.assertRaises(ValueError):
            plan(**(opts | dict(editor_modes=list(panel.PAIRED_EDITORS))))

    def test_closure_plan_and_observation_coverage(self):
        opts = dict(corpus_profile="click-closure", editor_modes=list(panel.CLOSURE_EDITORS),
                    repetitions=2, max_steps=32, max_completion_tokens=16384)
        p = plan(**opts)
        self.assertEqual((len(p["jobs"]), p["max_posts"]), (96, 3072))
        for i in range(0, 96, 4):
            block = p["jobs"][i:i+4]
            modes = [j["editor_mode"] for j in block]
            self.assertEqual(set(modes), set(panel.CLOSURE_EDITORS))
            for mode in ("exact", "compact_inline"):
                self.assertEqual(abs(modes.index(mode) - modes.index(mode+"_reserve")), 1)
            for j in block:
                self.assertEqual(j["harness_source"], "paired_" + j["editor_mode"])
                self.assertEqual((j["placement"], j["max_tool_calls"]), ("omit", 64))
        for mode in ("exact", "compact_inline"):
            original = (panel.DATA / ("paired_" + mode + ".nim")).read_text()
            reserve = (panel.DATA / ("paired_" + mode + "_reserve.nim")).read_text()
            self.assertEqual(reserve.replace(", ecReserveReport", ""), original)
        cells = campaign.comparison(p, [], [])["cells"][:4]
        for c in cells:
            reserve = c["editor_mode"].endswith("_reserve")
            c.update(status="passed" if reserve else "failed", quality_pass=reserve, usage_complete=True,
                     accounted_usd_micros=1000, edit_requests=1 if reserve else 0,
                     question_diagnostics={"initial": {"repair_changed_files": int(reserve),
                         "repair_hidden_pass": reserve, "repair_agent_verified_final": reserve,
                         "completion_pass": reserve, "run_code": "" if reserve else "max_steps_reached"}})
        report = panel.compare(cells)
        self.assertEqual(report["schema"], "click-editors/4")
        for pair in report["closure_pairs"]:
            self.assertEqual(pair["matched"], 1)
            self.assertEqual(pair["reserve_only"], 1)
        row = next(r for r in report["funnel"] if r["editor"] == "exact")
        self.assertEqual(row["requested_edit"], {"observed": 1, "positive": 0})
        by_mode = {c["editor_mode"]: c for c in cells}
        by_mode["exact"].update(status="indeterminate", usage_complete=False, question_diagnostics={},
                                edit_requests=None)
        report = panel.compare(cells)
        row = next(r for r in report["funnel"] if r["editor"] == "exact")
        self.assertEqual(row["requested_edit"], {"observed": 0, "positive": 0})
        self.assertEqual(row["strict_pass"]["observed"], 0)
        self.assertEqual(report["closure_pairs"][0]["matched"], 0)
        with self.assertRaises(ValueError):
            plan(**(opts | dict(editor_modes=list(panel.RECOVERY_EDITORS))))

    def test_read_window_panel_and_partial_pairing(self):
        opts = dict(corpus_profile="click-read-window", editor_modes=list(panel.WINDOW_EDITORS),
                    repetitions=2, max_steps=32, max_completion_tokens=16384)
        p = plan(**opts)
        self.assertEqual((len(p["jobs"]), p["max_posts"]), (144, 4608))
        for i in range(0, 144, 6):
            block = p["jobs"][i:i+6]
            self.assertEqual(len({(j["lane_id"], j["case_id"], j["repetition"]) for j in block}), 1)
            modes = [j["editor_mode"] for j in block]
            self.assertEqual(set(modes), set(panel.WINDOW_EDITORS))
            self.assertEqual({frozenset(modes[:3]), frozenset(modes[3:])},
                             {frozenset(panel.WINDOW_EDITORS[:3]), frozenset(panel.WINDOW_EDITORS[3:])})
            self.assertTrue(all(j["harness_source"] == "paired_" + j["editor_mode"]
                                and j["placement"] == "omit" and j["max_tool_calls"] == 64 for j in block))
        for mode in ("exact", "compact_inline"):
            original = (panel.DATA / ("paired_" + mode + ".nim")).read_text()
            window = (panel.DATA / ("paired_" + mode + "_window.nim")).read_text()
            self.assertEqual(window.replace(", defaultReadLines: 32", ""), original)
        cells = campaign.comparison(p, [], [])["cells"][:6]
        for c in cells:
            c.update(status="passed", quality_pass=True, usage_complete=True, accounted_usd_micros=1000)
        by_mode = {c["editor_mode"]: c for c in cells}
        by_mode["exact_reserve"].update(status="indeterminate", usage_complete=False)
        report = panel.compare(cells)
        self.assertEqual(report["schema"], "click-editors/5")
        self.assertEqual(len(report["funnel"]), 6)
        self.assertEqual(report["closure_pairs"][0]["matched"], 0)
        self.assertEqual(report["window_pairs"][0]["matched"], 1)
        self.assertEqual(report["window_pairs"][1]["matched"], 1)
        self.assertTrue(all(r["matched"] == 0 for r in report["groups"]))
        with self.assertRaises(ValueError):
            plan(**(opts | dict(editor_modes=list(panel.CLOSURE_EDITORS))))

    def test_paired_read_plan_changes_only_the_presentation_inside_each_pair(self):
        opts = dict(corpus_profile="click-paired", editor_modes=list(panel.PAIRED_EDITORS),
                    max_steps=32, max_completion_tokens=16384)
        p = plan(**opts)
        self.assertEqual((len(p["jobs"]), p["max_posts"]), (128,4096))
        order = Counter()
        for i in range(0,128,8):
            block = p["jobs"][i:i+8]
            self.assertEqual(len({(j["lane_id"],j["case_id"],j["repetition"]) for j in block}),1)
            modes = [j["editor_mode"] for j in block]
            self.assertEqual(set(modes), set(panel.PAIRED_EDITORS))
            for mode in ("hashline","compact"):
                self.assertEqual(abs(modes.index(mode) - modes.index(mode+"_inline")), 1)
                order[mode,modes.index(mode) < modes.index(mode+"_inline")] += 1
            for j in block:
                self.assertEqual(j["harness_source"], "paired_" + j["editor_mode"])
                self.assertEqual((j["placement"],j["max_tool_calls"]), ("omit",64))
        self.assertEqual(set(order.values()), {8})
        for mode in panel.PAIRED_EDITORS:
            path = panel.DATA / ("paired_" + mode + ".nim")
            text = path.read_text()
            self.assertEqual([s for s in text.splitlines() if s.startswith("import")], ["import nimagent"])
            self.assertNotIn("mission", text.lower())
            if mode.endswith("_inline"):
                original = panel.DATA / ("paired_" + mode.removesuffix("_inline") + ".nim")
                self.assertEqual(text.replace(", pairedAnchors: true", ""), original.read_text())
        with self.assertRaises(ValueError):
            plan(**(opts | dict(editor_modes=list(panel.EDITORS))))
        with self.assertRaises(ValueError):
            plan(**(opts | dict(corpus_profile="click-pilot")))

    def test_partial_panel_preserves_settled_pairs_only(self):
        p = plan(corpus_profile="click-paired", editor_modes=list(panel.PAIRED_EDITORS))
        cells = campaign.comparison(p, [], [])["cells"][:8]
        for c in cells:
            c.update(status="passed", quality_pass=True, usage_complete=True, completion_tokens=100,
                     accounted_usd_micros=1000, question_diagnostics={"initial":{"repair_edit_failures":{}}})
        by = {c["editor_mode"]:c for c in cells}
        by["hashline"].update(status="failed",quality_pass=False,
                              question_diagnostics={"initial":{"repair_edit_failures":{"invalid_anchor":3}}})
        by["compact_inline"]["completion_tokens"] = 75
        by["separate"].update(status="blocked", quality_pass=False)
        result = panel.compare(cells)
        self.assertTrue(all(g["matched"] == 0 for g in result["groups"]))
        pairs = {g["editor"]:g for g in result["anchor_pairs"]}
        self.assertEqual(pairs["hashline"]["inline_only"],1)
        self.assertEqual(pairs["hashline"]["hashline"]["invalid_anchors"],3)
        self.assertIsNone(pairs["hashline"]["hashline"]["usd_micros_per_success"])
        self.assertIsNone(pairs["hashline"]["both_pass_completion_tokens_delta"])
        self.assertEqual(pairs["compact"]["both_pass_completion_tokens_delta"], -25)
        by["compact"]["usage_complete"] = False
        self.assertEqual(panel.compare(cells)["anchor_pairs"][1]["matched"], 0)
        by["hashline_inline"].update(status="indeterminate",quality_pass=False)
        self.assertEqual(panel.compare(cells)["anchor_pairs"][0]["matched"], 0)

    def test_signal_needs_a_reference_and_a_distinct_cpu_limit(self):
        check = Mock(return_value=oracle.Verdict(0, "passed", 0))
        limit = oracle.CPU_SECONDS * 1000
        for code in (-9, 124, 137, 152):
            self.assertEqual(oracle.classify(code, "").exit_code, 2)
        self.assertEqual(oracle.classify(-9, "", check).exit_code, 2)
        self.assertEqual(oracle.classify(137, "bwrap: failure", check).exit_code, 2)
        check.assert_not_called()
        # A long wall time alone cannot establish the cause of SIGKILL.
        for code, ms in [(137,limit + 2000),(137,120),(152,80)]:
            self.assertEqual(oracle.classify(code, "", check, wall_ms=ms),
                             oracle.Verdict(3,"unconfirmed_kill",code,0,ms))
        self.assertEqual(oracle.classify(152, "", check, wall_ms=limit),
                         oracle.Verdict(1,"candidate_cpu_limit",152,0,limit))
        check.return_value = oracle.Verdict(2,"isolation",1)
        self.assertEqual(oracle.classify(137, "", check).exit_code,2)
        check.return_value = oracle.Verdict(124,"timeout",124)
        self.assertEqual(oracle.classify(152, "", check, wall_ms=limit).exit_code,124)

    def test_inconclusive_exit_is_unscored_and_anchor_details_are_bounded(self):
        repair = dict(hidden_exit_code=3, hidden_pass=False,
                      hidden_verdict=dict(kind="unconfirmed_kill", process_exit=137,
                                          reference_exit=0,process_wall_ms=35100),
                      edit_failures={"invalid_anchor":2,"malformed_hunk_header":1},
                      anchor_failures={"digest":1,"order":1})
        diag = question_diagnostics({"repair":repair})
        self.assertIsNone(diag["repair_hidden_pass"])
        self.assertEqual(diag["repair_hidden_verdict"]["process_wall_ms"],35100)
        self.assertEqual(question_diagnostics(diag)["repair_anchor_failures"],repair["anchor_failures"])
        for bad in [{"digest":1},{"PRIVATE":2},{"order":True,"digest":1}]:
            repair["anchor_failures"] = bad
            self.assertNotIn("repair_anchor_failures",question_diagnostics({"repair":repair}))
        p = plan(corpus_profile="click-paired", editor_modes=list(panel.PAIRED_EDITORS))
        job = p["jobs"][1]
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out/"results").mkdir()
            f = out/"results"/(job["id"]+".json")
            f.write_text(json.dumps(dict(checks=dict(quality_success=False, steps=[
                dict(stage="initial",repair=repair,completion_pass=True,content_pass=False)]))))
            record = dict(job_id=job["id"], status="blocked", failure_class="verification_inconclusive",
                          plan_sha256=campaign.sha256(p), result_sha256=campaign.offline.file_hash(f))
            row = campaign.proof.trace_row(p,job,record,out)
            for labels in [row["labels"],row["stages"][0]["labels"]]:
                self.assertIsNone(labels["official_pass"])
                self.assertIsNone(labels["strict_exact"])
            self.assertTrue(row["harness_descriptor"]["paired_anchors"])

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
                repair.update(hidden_exit_code=3,
                              hidden_verdict=dict(exit_code=3, kind="unconfirmed_kill",
                                                  process_exit=137, reference_exit=0))
                receipt.write_text(json.dumps(repair["hidden_verdict"]))
                with self.assertRaises(ValueError):
                    panel.verify_workspace(job, result, root, cache)
                result.update(status="blocked", failure_class="verification_inconclusive")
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
