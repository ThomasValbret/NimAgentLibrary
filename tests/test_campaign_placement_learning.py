"""Plan-backed paired placement regressions; no network or private artifacts."""
import copy
import json
import os
import tempfile
from unittest.mock import patch
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as c
import campaign_trace_evidence as proof
from campaign_plan import sha256
import context_policy_learning as learn
import context_policy_placement as paired


def fixture(ranking="paired", repetitions=10, architectures=("react", "review"),
            corpus="pressure", placements=("omit", "before_latest_user", "decision_tail")):
    plan = c.build_plan("a"*40, dict(models=["gemma4:31b"], architectures=list(architectures),
        repetitions=repetitions, corpus_profile=corpus, catalogue_ranking=ranking,
        placements=list(placements), catalogue_token_cap=2048, budget_usd_micros=1000000), {}, "b"*64)
    digest = sha256(plan)
    rows, records = [], []
    for job in plan["jobs"]:
        arm = (job["placement"], job.get("catalogue_ranking", "stable"))
        best = ("omit", "stable" if ranking == "paired" else ranking) if job["architecture"] == "react" else (
            "decision_tail", "lexical" if ranking == "paired" else ranking)
        passed = arm == best
        status = "passed" if passed else "failed"
        record = dict(job_id=job["id"], status=status, authority_pass=True,
                      checks=dict(quality_success=passed, recoverable_quality_success=passed))
        records.append(record)
        configuration = {k: False for k in paired.FLAGS}
        configuration.update(review=job["architecture"] == "review", methods=[])
        descriptor, fingerprint = proof.effective_config({"effective_configuration":configuration},job,plan)
        family = job.get("repetition_family")
        rows.append(dict(schema="nimagent.trace-observation/2", plan_sha256=digest,
            trial_id=sha256([digest,job["id"]])[:24], provider="ollama", model="gemma4:31b",
            model_digest=None, case=job["case_id"], architecture=job["architecture"],
            harness_sha=plan["harness_sha"], sdk_sha=plan["sdk_sha"],
            harness_descriptor=descriptor, harness_fingerprint=fingerprint,
            repetition=job["repetition"], repetition_family=family,
            repetition_fold=(family if family is not None else job["repetition"]-1)%5,
            placement=arm[0], status=status, labels=dict(authority=True,strict_exact=passed,
                recoverable_exact=passed), stages=[dict(attempted=True)], context_manifests=[],
            metrics={k:None for k in proof.METRICS}))
    return rows, c.comparison(plan,records,[])


def match_cell(row, report):
    return next(x for x in report["cells"]
                if sha256([report["plan_sha256"], x["id"]])[:24] == row["trial_id"])


class PlacementLearningTests(unittest.TestCase):
    def test_editor_panel_is_not_duplicate_repetition(self):
        rows, comparison = fixture(repetitions=1, architectures=("react",))
        originals = list(zip(copy.deepcopy(rows), copy.deepcopy(comparison["cells"])))
        rows, comparison["cells"] = [], []
        for editor in ("exact", "hashline", "patch", "declared"):
            for original_row, original_cell in originals:
                row, cell = copy.deepcopy(original_row), copy.deepcopy(original_cell)
                cell.update(id=cell["id"]+"-"+editor, block_id=cell["block_id"]+"-"+editor,
                            editor_mode=editor)
                row["trial_id"] = sha256([comparison["plan_sha256"], cell["id"]])[:24]
                row["harness_descriptor"]["editor_mode"] = editor
                row["harness_fingerprint"] = sha256(row["harness_descriptor"])
                rows.append(row)
                comparison["cells"].append(cell)
        blocks = paired.planned_blocks(rows, comparison)
        self.assertEqual(len(blocks), 8)
        self.assertEqual({b["cohort"][-1] for b in blocks}, {"exact","hashline","patch","declared"})
        self.assertTrue(all(b["profile"] is not None for b in blocks))
        self.assertEqual(learn.train(rows, comparison)["evaluation"]["strict_exact"]["complete_blocks"], 8)
        rows[0]["harness_descriptor"]["editor_mode"] = "hashline"
        rows[0]["harness_fingerprint"] = sha256(rows[0]["harness_descriptor"])
        with self.assertRaisesRegex(ValueError, "editor mode"):
            paired.planned_blocks(rows, comparison)

    def test_effort_mode_is_an_independent_verified_cohort(self):
        rows, comparison = fixture(repetitions=1, architectures=("react",))
        originals = list(zip(copy.deepcopy(rows),copy.deepcopy(comparison["cells"])))
        rows, comparison["cells"] = [], []
        for effort in ("standard","budget_aware"):
            for original_row, original_cell in originals:
                row, cell = copy.deepcopy(original_row), copy.deepcopy(original_cell)
                cell.update(id=cell["id"]+"-"+effort, block_id=cell["block_id"]+"-"+effort,
                            editor_mode="hashline", effort_mode=effort)
                row["trial_id"]=sha256([comparison["plan_sha256"],cell["id"]])[:24]
                row["harness_descriptor"].update(editor_mode="hashline",effort_mode=effort)
                row["harness_fingerprint"]=sha256(row["harness_descriptor"])
                rows.append(row);comparison["cells"].append(cell)
        blocks=paired.planned_blocks(rows,comparison)
        self.assertEqual(len(blocks),4)
        self.assertEqual({b["cohort"][-1] for b in blocks},{"standard","budget_aware"})
        self.assertTrue(all(b["profile"] is not None for b in blocks))
        rows[0]["harness_descriptor"]["effort_mode"]="budget_aware"
        rows[0]["harness_fingerprint"]=sha256(rows[0]["harness_descriptor"])
        with self.assertRaisesRegex(ValueError,"effort mode"):
            paired.planned_blocks(rows,comparison)

    def test_four_family_ablation_does_not_pool_effort_modes(self):
        from catalogue_effort import MODES
        from catalogue_tradeoffs import compare
        from catalogue_family_transfer import transfer
        p=c.build_plan("a"*40,dict(models=["gpt-oss:120b"],architectures=["react"],
            cases=["catalogue-code-repair-python-clamp","catalogue-code-repair-python-threshold",
                   "catalogue-code-repair-python-floor","catalogue-code-repair-typescript-affine"],
            arms=["omit=stable","before_history=handoff","before_history=recovery_only"],
            editor_modes=["hashline"],effort_modes=list(MODES),repetitions=2,max_steps=16,
            catalogue_token_cap=2048,budget_usd_micros=20_000_000),{},"b"*64)
        digest=sha256(p)
        records,rows=[],[]
        for job in p["jobs"]:
            mode=job["effort_mode"]
            best="handoff" if mode=="budget_hints" else "stable"
            passed=job["catalogue_ranking"]==best
            status="passed" if passed else "failed"
            records.append(dict(job_id=job["id"],status=status,authority_pass=True,
                checks=dict(quality_success=passed,recoverable_quality_success=passed)))
            config=dict.fromkeys(paired.FLAGS,False);config["methods"]=[]
            desc,fingerprint=proof.effective_config({"effective_configuration":config},job,p)
            family=job["repetition_family"]
            rows.append(dict(schema="nimagent.trace-observation/2",plan_sha256=digest,
                trial_id=sha256([digest,job["id"]])[:24],provider="ollama",model="gpt-oss:120b",
                model_digest=None,case=job["case_id"],architecture="react",sdk_sha=p["sdk_sha"],
                harness_sha=p["harness_sha"],harness_descriptor=desc,harness_fingerprint=fingerprint,
                repetition=job["repetition"],repetition_family=family,repetition_fold=family%5,
                placement=job["placement"],status=status,labels=dict(authority=True,strict_exact=passed,
                    recoverable_exact=passed),stages=[dict(attempted=True)],context_manifests=[],
                metrics={k:None for k in proof.METRICS}))
        report=c.comparison(p,records,[])
        result=transfer(compare(rows,report))["strict_exact"]
        self.assertEqual(result["planned_blocks"],48)
        self.assertEqual(result["scored_blocks"],48)
        self.assertEqual(len(result["profiles"]),6)
        self.assertTrue(all(f["training_blocks"]==6 for a in result["profiles"] for f in a["folds"]))
        # Only the budget-hints profile prefers the catalogue.
        self.assertEqual(result["selected_successes"],48)
        self.assertEqual(result["omit_successes"],40)

    def test_three_positions_five_paired_arms_and_architecture_isolation(self):
        rows, comparison = fixture()
        result = learn.train(rows, comparison)
        scores = result["evaluation"]["strict_exact"]
        self.assertEqual(result["schema"], "nimagent.context-shadow-policy/2")
        self.assertEqual(result["placement_training"], "paired_report")
        self.assertEqual(result["deployment"], "shadow_only")
        self.assertEqual(scores["planned_blocks"],40)
        self.assertEqual(scores["paired_blocks"],40)
        self.assertEqual(scores["ranked_successes"],40)
        self.assertEqual(scores["omit_successes"],20)
        self.assertEqual(scores["all_arm_observations"],200)
        for profile in result["policy"]:
            self.assertEqual(len(profile["arms"]),5)
            top = profile["recommendations"][0]
            self.assertEqual((top["placement"],top["catalogue_ranking"]),
                ("omit","stable") if profile["profile"][3]=="react" else ("decision_tail","lexical"))
            self.assertEqual(profile["paired_blocks"],10)
            self.assertEqual(top["n"],10)
        # Input order cannot collapse stable and lexical at the same position.
        reversed_scores = learn.train(list(reversed(rows)),comparison)["evaluation"]["strict_exact"]
        self.assertEqual(reversed_scores,scores)

    def test_three_stable_arms_and_legacy_full_matrix(self):
        for ranking, placements in (("stable", ("omit","before_latest_user","decision_tail")),
                                    ("lexical", ("omit","decision_tail")),
                                    ("stable", learn.ARMS)):
            rows, comparison = fixture(ranking=ranking,placements=placements)
            result = learn.train(rows,comparison)["evaluation"]["recoverable_exact"]
            self.assertEqual(result["paired_blocks"],40)
            self.assertEqual(result["ranked_successes"],40)
            self.assertEqual(result["all_arm_observations"],40*len(placements))
            self.assertTrue(all(x["catalogue_ranking"]==ranking for x in result["fixed_arms"]))

    def test_missing_arms_not_redefined_as_a_smaller_plan(self):
        rows, comparison = fixture(architectures=("review",))
        partial = [row for row in rows if row["harness_descriptor"]["catalogue_ranking"] != "lexical"]
        scores = learn.train(partial,comparison)["evaluation"]["strict_exact"]
        self.assertEqual(scores["planned_blocks"],20)
        self.assertEqual(scores["complete_blocks"],0)
        self.assertEqual(scores["paired_blocks"],0)
        self.assertEqual(scores["incomplete_reasons"],{"missing_trajectory":20})
        scores = learn.train(rows[1:],comparison)["evaluation"]["strict_exact"]
        self.assertEqual(scores["complete_blocks"],19)
        self.assertEqual(scores["incomplete_reasons"],{"missing_trajectory":1})
        # Explicit not_run cells are still declared; absence cannot turn them into losses.
        cell = match_cell(rows[0],comparison)
        cell.update(status="not_run",quality_pass=False,recoverable_quality_pass=False)
        scores = learn.train(rows[1:],comparison)["evaluation"]["strict_exact"]
        self.assertEqual(scores["complete_blocks"],19)

    def test_indeterminate_and_unknown_verdict_are_not_failures(self):
        rows, comparison = fixture()
        row = rows[0]
        cell = match_cell(row,comparison)
        row["status"] = cell["status"] = "indeterminate"
        row["labels"].update(strict_exact=False,recoverable_exact=False)
        cell.update(quality_pass=False,recoverable_quality_pass=False)
        rows[6]["labels"]["recoverable_exact"] = None
        result = learn.train(rows,comparison)["evaluation"]
        self.assertEqual(result["strict_exact"]["complete_blocks"],39)
        self.assertEqual(result["recoverable_exact"]["complete_blocks"],38)
        self.assertEqual(result["recoverable_exact"]["incomplete_reasons"],
                         {"unresolved_outcome":1,"unobserved_outcome":1})

    def test_five_total_blocks_do_not_qualify_five_training_blocks(self):
        rows, comparison = fixture(repetitions=5)
        score=learn.train(rows,comparison)["evaluation"]["strict_exact"]
        self.assertEqual(score["complete_blocks"],20)
        self.assertEqual(score["paired_blocks"],0)
        self.assertEqual(score["abstained_blocks"],20)

    def test_harness_changes_or_unknown_configuration_do_not_cross_pair(self):
        rows, comparison = fixture()
        rows[0]["harness_descriptor"]["max_steps"] += 1
        rows[0]["harness_fingerprint"] = sha256(rows[0]["harness_descriptor"])
        rows[6]["harness_descriptor"]["flags"]["review"] = None
        rows[6]["harness_fingerprint"] = sha256(rows[6]["harness_descriptor"])
        rows[11]["model_digest"] = "d"*64
        score=learn.train(rows,comparison)["evaluation"]["strict_exact"]
        self.assertEqual(score["complete_blocks"],37)
        self.assertEqual(score["incomplete_reasons"],{"incompatible_or_unknown_harness":3})

    def test_refuse_mismatched_matrices_duplicate_trials_and_outcomes(self):
        rows, comparison = fixture()
        for change in (
                lambda r,c: r[0].update(plan_sha256="f"*64),
                lambda r,c: r[0].update(trial_id="f"*24),
                lambda r,c: r.append(copy.deepcopy(r[0])),
                lambda r,c: c["cells"].append(copy.deepcopy(c["cells"][0])),
                lambda r,c: r[0].update(repetition_fold=4),
                lambda r,c: r[0].update(harness_fingerprint="f"*64),
                lambda r,c: r[0]["labels"].update(strict_exact=not r[0]["labels"]["strict_exact"]),
                lambda r,c: (r.pop(0), c["cells"].pop(0))):
            a,b = copy.deepcopy(rows),copy.deepcopy(comparison)
            change(a,b)
            with self.assertRaises(ValueError):
                paired.planned_blocks(a,b)

    def test_usage_compares_only_matched_success_and_known_counters(self):
        rows, comparison = fixture(architectures=("review",))
        # Make omit an equally reliable arm except in one fold-independent test
        # cell, so lexical decision_tail has the higher training success rate.
        for row in rows:
            cell = match_cell(row, comparison)
            if row["placement"] == "omit" and row["repetition"] > 2:
                row["status"] = cell["status"] = "passed"
                row["labels"].update(strict_exact=True,recoverable_exact=True)
                cell.update(quality_pass=True,recoverable_quality_pass=True)
            cell.update(usage_complete=True, prompt_tokens=100 if row["placement"]=="omit" else 140,
                        physical_posts=3, cached_prompt_tokens=None)
            if row["placement"] == "omit" and row["repetition"] == 10:
                cell["usage_complete"] = False
        score=learn.train(rows,comparison)["evaluation"]["strict_exact"]
        self.assertEqual(score["ranked_successes"],20)
        self.assertEqual(score["omit_successes"],16)
        usage=score["matched_usage_delta_vs_omit"]
        self.assertEqual(usage["prompt_tokens"],{"n":14,"sum":560})
        self.assertEqual(usage["physical_posts"],{"n":14,"sum":0})
        self.assertEqual(usage["cached_prompt_tokens"],{"n":0,"sum":None})

    def test_varied_family_folds_and_authority(self):
        rows, comparison = fixture(repetitions=13,corpus="varied")
        blocks=paired.planned_blocks(rows,comparison)
        for b in blocks:
            if b["repetition"]==13:
                other=next(a for a in blocks if a["repetition"]==1 and a["cohort"]==b["cohort"])
                self.assertEqual(b["fold"], other["fold"])
        row=next(r for r in rows if r["labels"]["strict_exact"])
        row["labels"]["authority"]=False
        with self.assertRaises(ValueError):
            learn.train(rows,comparison)


    def test_cost_tie_break_on_same_quality_and_held_out_blocks(self):
        rows,report = fixture(ranking="stable",architectures=("review",),
                               placements=("omit","decision_tail"))
        for row in rows:
            cell = match_cell(row,report)
            row["status"] = cell["status"] = "passed"
            row["labels"].update(strict_exact=True,recoverable_exact=True)
            cell.update(quality_pass=True,recoverable_quality_pass=True,usage_complete=True,
                        accounted_usd_micros=100 if row["placement"]=="decision_tail" else 300,
                        cached_prompt_tokens=None)
        blocks = paired.planned_blocks(rows,report)
        r = paired.evaluate_tradeoffs(blocks,"recoverable_exact")
        self.assertEqual(r["evaluated_blocks"],20)
        self.assertEqual(r["quality_policy_successes"],20)
        self.assertEqual(r["cost_policy_successes"],20)
        self.assertEqual(r["quality_policy_spend_usd_micros"],6000)
        self.assertEqual(r["cost_policy_spend_usd_micros"],2000)
        p = r["profiles"][0]["pairs"][0]
        self.assertEqual(p["outcomes"]["both_pass"],10)
        self.assertEqual(p["all_attempt_delta_left_minus_right"]["accounted_usd_micros"],{"n":10,"sum":2000})
        self.assertEqual(p["both_success_delta_left_minus_right"]["cached_prompt_tokens"],{"n":0,"sum":None})
        # The held-out fold never contributes to its own selected policy.
        self.assertTrue(all(f["training_blocks"]==8 and f["test_blocks"]==2
                            for q in r["profiles"] for f in q["folds"]))

    def test_never_select_cheap_failures_or_unknown_usage(self):
        rows,report = fixture(ranking="stable",architectures=("review",),
                               placements=("omit","decision_tail"))
        for row in rows:
            cell = match_cell(row,report)
            cell.update(usage_complete=True,accounted_usd_micros=100 if row["placement"]=="omit" else 300)
        blocks=paired.planned_blocks(rows,report)
        r=paired.evaluate_tradeoffs(blocks,"strict_exact")
        self.assertEqual(r["cost_policy_successes"],20)
        self.assertEqual(r["cost_policy_spend_usd_micros"],6000)
        p=r["profiles"][0]["pairs"][0]
        self.assertEqual(p["outcomes"]["right_only"],10)
        self.assertEqual(p["both_success_delta_left_minus_right"]["accounted_usd_micros"],{"n":0,"sum":None})
        for cell in report["cells"]:
            if cell["placement"]=="omit": cell["accounted_usd_micros"]=None
        r=paired.evaluate_tradeoffs(paired.planned_blocks(rows,report),"strict_exact")
        self.assertEqual(r["complete_blocks"],20)
        self.assertEqual(r["evaluated_blocks"],0)
        self.assertEqual(r["abstained_blocks"],20)
        self.assertIsNone(r["cost_policy_spend_usd_micros"])
        # Successful outcomes are necessary even with complete billed usage.
        for row in rows:
            cell=match_cell(row,report)
            row["status"]=cell["status"]="failed"
            row["labels"].update(strict_exact=False,recoverable_exact=False)
            cell.update(quality_pass=False,recoverable_quality_pass=False,accounted_usd_micros=1)
        r=paired.evaluate_tradeoffs(paired.planned_blocks(rows,report),"strict_exact")
        self.assertEqual(r["cost_complete_blocks"],20)
        self.assertEqual(r["evaluated_blocks"],0)


    def test_depth_three_publication_automatically_includes_tradeoffs(self):
        rows,report = fixture(ranking="stable",architectures=("review",),
                               placements=("omit","decision_tail"))
        indexed={match_cell(row,report)["id"]:row for row in rows}
        plan = c.build_plan("a"*40, dict(models=["gemma4:31b"],architectures=["review"],
            repetitions=10, corpus_profile="pressure", catalogue_ranking="stable",
            placements=["omit","decision_tail"], catalogue_token_cap=2048,
            budget_usd_micros=1000000), {}, "b"*64)
        self.assertEqual(set(indexed),{job["id"] for job in plan["jobs"]})
        records=[{"job_id":key,"plan_sha256":sha256(plan),"status":row["status"]}
                 for key,row in indexed.items()]
        with tempfile.TemporaryDirectory() as td:
            out=Path(td).resolve()
            with patch.dict(os.environ,OMNITEST_PROOF_DIR=str(out),OMNITEST_PROOF_DEPTH="3"):
                with patch.object(proof,"trace_row",side_effect=lambda p,j,r,o:indexed[j["id"]]):
                    proof.publish(plan,records,out,report)
            tradeoffs=json.loads((out/"2/catalogue-tradeoffs.json").read_text())
            self.assertEqual(tradeoffs["status"],"observed")
            self.assertEqual(tradeoffs["recoverable_exact"]["complete_blocks"],20)
            self.assertTrue((out/"3/catalogue-trajectories.jsonl.gz").is_file())
            perf=json.loads((out/"2/catalogue-performance.json").read_text())
            self.assertEqual(perf["by_model"][0]["states"],{"passed":20,"failed":20})


if __name__=="__main__":
    unittest.main()
