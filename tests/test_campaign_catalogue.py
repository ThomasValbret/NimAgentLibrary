"""C05g plan/accounting controls; no provider credentials or network."""
import copy
import hashlib
from collections import Counter
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import os
import subprocess
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as c
import catalogue_fixtures as fixtures
from campaign_budget import Ledger, BudgetError
from campaign_plan import sha256
from catalogue_omnicard import make_card
import campaign_live as live
import catalogue_status as status
from campaign_credentials import CredentialError


def plan(repetitions=1):
    return c.build_plan("a" * 40, {"version": c.VERSION, "models": list(c.DEFAULT_CATALOGUE_MODELS),
                        "repetitions": repetitions, "catalogue_token_cap": 2048,
                        "budget_usd_micros": 3_000_000}, {"nim": "fixture"}, "b" * 64)


class CatalogueCampaignTests(unittest.TestCase):
    def test_independent_execution_and_inference_capacity(self):
        old = plan()
        settings = dict(old["settings"], parallelism=20)
        with self.assertRaises(ValueError):
            c.build_plan("a"*40, settings, {}, "b"*64)
        settings.update(inference_pool="inference-ollama", inference_wait_seconds=30)
        pooled = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(pooled["settings"]["parallelism"], 20)
        self.assertEqual(pooled["request_seconds"], old["request_seconds"])
        self.assertGreaterEqual(pooled["job_seconds"], old["job_seconds"])
        self.assertEqual(pooled["max_posts"], old["max_posts"])
        self.assertEqual(pooled["budget_usd_micros"], old["budget_usd_micros"])
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            worker = out / "worker-bin/catalogue-worker"
            worker.parent.mkdir()
            worker.write_bytes(b"fixture")
            frozen = c.build_plan("a"*40, settings, {}, c.offline.file_hash(worker))
            (out / "plan.json").write_text(json.dumps(frozen))
            argv = make_card(out, 530, sha256(frozen), "/private/keys")["commands"][0]
            self.assertEqual(argv[argv.index("--parallelism")+1], "20")
            self.assertEqual(argv[argv.index("--inference-pool")+1], "inference-ollama")
            self.assertEqual(argv[argv.index("--inference-wait-seconds")+1], "30")
        for bad in (dict(inference_pool="../bad"), dict(inference_wait_seconds=0),
                    dict(inference_wait_seconds=True), dict(parallelism=65)):
            with self.assertRaises(ValueError):
                c.build_plan("a"*40, dict(settings, **bad), {}, "b"*64)

    def test_explicit_mixed_matrix_527_roundtrip_and_budget(self):
        cases = ["catalogue-code-varied", "catalogue-documents-varied", "catalogue-documents-long",
                 "catalogue-documents-navigation-mission", "catalogue-code-repair",
                 "catalogue-code-repair-python-affine", "catalogue-code-repair-python-clamp",
                 "catalogue-code-repair-typescript-affine"]
        arms = ["omit=stable", "before_history=progressive", "before_decision=progressive",
                "before_history=handoff", "before_history=recovery_only"]
        settings = dict(plan()["settings"], models=["gpt-oss:120b","deepseek-v4.1-flash:1017","gemma4:31b","glm-5.3-flash","beam"],
            cases=cases, arms=arms, architectures=["react","review","metacognition"],
            repetitions=2, max_steps=16, trajectory_max_steps=8,
            context_limit_tokens=131072, budget_usd_micros=15000000, parallelism=10)
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["lanes"]),5)
        self.assertEqual(len(p["jobs"]),1200)
        self.assertEqual(p["max_posts"],28800)
        self.assertEqual(p["job_seconds"],64*c.REQUEST_SECONDS+120)
        self.assertEqual(p["budget_usd_micros"],15_000_000)
        self.assertEqual(p["provider_budgets_usd_micros"],{"ollama":15_000_000})
        self.assertEqual(sum(lane["max_posts"] for lane in p["lanes"]),p["max_posts"])
        self.assertEqual({lane["base_url"] for lane in p["lanes"]},{"https://ollama.com/api"})
        self.assertEqual([lane["model"] for lane in p["lanes"]],settings["models"])
        self.assertEqual({lane["model"]:lane["input_usd_micros_per_million"] for lane in p["lanes"]},
                         {"gpt-oss:120b":150000,"deepseek-v4.1-flash:1017":300000,
                          "gemma4:31b":140000,"glm-5.3-flash":150000,"beam":125000})
        self.assertEqual(c.multilingual_controls(settings),tuple(cases[-3:]))
        groups = {}
        for job in p["jobs"]:
            stages = len(fixtures.stages_for(job["case_id"]))
            self.assertEqual(job["max_steps"],8 if stages>1 else 16)
            self.assertEqual(job["max_posts"],stages*job["max_steps"])
            self.assertEqual(job["max_tool_calls"],job["max_posts"])
            groups.setdefault(job["block_id"],[]).append(job)
        self.assertEqual(len(groups),240)
        self.assertEqual(len(set(j["id"] for j in p["jobs"])),1200)
        for group in groups.values():
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in group},
                             {tuple(a.split("=")) for a in arms})
            self.assertEqual({j["position"] for j in group},set(range(1,6)))
            self.assertEqual(len({j["initial_corpus_sha256"] for j in group}),1)
        self.assertNotEqual(p["jobs"][0]["case_id"],next(j["case_id"] for j in p["jobs"] if j["repetition"]==2))
        self.assertEqual(len({j["lane_id"] for j in p["jobs"]}),5)
        for bad in ({"budget_usd_micros":20_000_001}, {"cases":cases+[cases[0]]}, {"cases":["not-a-fixture"]},
                    {"cases":[]}, {"arms":arms+[arms[0]]}, {"arms":arms[1:]},
                    {"arms":["omit=progressive",arms[1]]}, {"arms":[arms[0],"before_history=learned"]},
                    {"corpus_profile":"long"}, {"placements":["omit","before_history"]},
                    {"catalogue_ranking":"lexical"}, {"trajectory_max_steps":16},
                    {"max_steps":4}, {"model_placements":{m:"before_history" for m in settings["models"]}}):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,**bad),{},"b"*64)
        with tempfile.TemporaryDirectory() as td:
            out = Path(td).resolve()
            worker = out/"worker-bin/catalogue-worker"
            worker.parent.mkdir()
            worker.write_bytes(b"fixture")
            frozen = c.build_plan("a"*40,settings,{},c.offline.file_hash(worker))
            (out/"plan.json").write_text(json.dumps(frozen))
            argv = make_card(out,527,sha256(frozen),"/private/keys")["commands"][0]
            self.assertEqual(argv[argv.index("--cases")+1:argv.index("--cases")+1+len(cases)],cases)
            self.assertEqual(argv[argv.index("--arms")+1:argv.index("--arms")+1+len(arms)],arms)
            self.assertEqual(argv[argv.index("--trajectory-max-steps")+1],"8")
            self.assertEqual(argv[argv.index("--budget-usd")+1],"15")
            self.assertEqual(argv[argv.index("--authorize-plan")+1],sha256(frozen))

    def test_distinct_harnesses_and_hashline_repeat_override(self):
        from collections import Counter
        from generate_editor_harnesses import sources
        settings = dict(plan()["settings"], models=["deepseek-v4.1-flash:1017","gpt-oss:120b","gemma4:31b","mimo-v2.6-pro"],
            cases=["catalogue-code-repair-python-affine","catalogue-code-repair-python-clamp","catalogue-code-repair-typescript-affine"],
            arms=["omit=stable","before_history=progressive","before_decision=progressive","before_history=handoff","before_history=recovery_only"],
            architectures=["react","review","metacognition"], editor_modes=["exact","hashline","patch","declared"],
            editor_repetitions={"hashline":2}, budget_usd_micros=20_000_000, max_steps=16,
            context_limit_tokens=131072, parallelism=20, inference_pool="inference-ollama", inference_wait_seconds=60)
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),900)
        self.assertEqual(p["max_posts"],14400)
        sources_by_name = dict(sources())
        selected = {job["harness_source"]+".nim" for job in p["jobs"]}
        self.assertEqual(len(selected),60)
        self.assertEqual(selected,{name for name in sources_by_name if name!="registry.nim" and "_action_silent" not in name and "_inspection_shell" not in name and "_delegation" not in name and not any(name.endswith("_"+m+".nim") for m in ("budget_hints","read_guidance","reserve_report","guarded_report","budget_aware"))})
        for name in selected:
            self.assertEqual(sources_by_name[name].count("import nimagent"),1)
            self.assertIn("newAgent(",sources_by_name[name])
            self.assertEqual((Path(__file__).parent/"campaigns/editor_harnesses"/name).read_text(),sources_by_name[name])
        counts = Counter(job["editor_mode"] for job in p["jobs"])
        self.assertEqual(counts, {"hashline":360,"exact":180,"patch":180,"declared":180})
        self.assertTrue(all(job["editor_mode"]=="hashline" for job in p["jobs"] if job["repetition"]==2))
        for bad in ({"hashline":0},{"bogus":2},{"hashline":True}):
            with self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,editor_repetitions=bad),{},"b"*64)

    def test_effort_panel_exact_sources_and_matched_outcomes(self):
        from collections import Counter
        from generate_editor_harnesses import sources
        settings = dict(plan()["settings"], models=["deepseek-v4.1-flash:1017","gpt-oss:120b","gemma4:31b","mimo-v2.6-pro"],
            cases=["catalogue-code-repair-python-clamp","catalogue-code-repair-python-threshold","catalogue-code-repair-typescript-affine"],
            arms=["omit=stable","before_history=handoff","before_history=recovery_only"],
            architectures=["react","review"], editor_modes=["hashline","declared"],
            effort_modes=["standard","budget_aware"], repetitions=3, max_steps=16,
            context_limit_tokens=131072,budget_usd_micros=20_000_000,parallelism=10,
            inference_pool="inference-ollama",inference_wait_seconds=60)
        p = c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),864)
        self.assertEqual(p["max_posts"],13824)
        self.assertEqual(Counter(j["effort_mode"] for j in p["jobs"]),{"standard":432,"budget_aware":432})
        names = {j["harness_source"]+".nim" for j in p["jobs"]}
        self.assertEqual(len(names),24)
        generated = dict(sources())
        for name in names:
            self.assertIn(name,generated)
            self.assertEqual((Path(__file__).parent/"campaigns/editor_harnesses"/name).read_text(),generated[name])
            self.assertEqual("cfg.budgetAwareEffort = true" in generated[name],name.endswith("_budget_aware.nim"))
        for a,b in zip(p["jobs"][::2],p["jobs"][1::2]):
            self.assertEqual({a["effort_mode"],b["effort_mode"]},{"standard","budget_aware"})
            self.assertEqual(a["initial_corpus_sha256"],b["initial_corpus_sha256"])
            self.assertEqual(a["max_posts"],b["max_posts"])
        report=c.comparison(p,[],[])
        self.assertEqual(report["effort_comparison"]["total"]["planned_pairs"],432)
        self.assertEqual(report["effort_comparison"]["total"]["resolved_pairs"],0)
        self.assertEqual(len(report["configurations"]),288)
        for bad in ({"effort_modes":["budget_aware"]},{"editor_modes":["patch"]},{"architectures":["metacognition"]}):
            with self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,**bad),{},"b"*64)

    def test_effort_ablation_plan_and_independent_sources(self):
        from catalogue_effort import MODES, COMPONENTS
        from generate_editor_harnesses import sources
        settings = dict(plan()["settings"], models=["deepseek-v4.1-flash:1017","gpt-oss:120b","gemma4:31b","mimo-v2.6-pro"],
            cases=["catalogue-code-repair-python-clamp","catalogue-code-repair-python-threshold",
                   "catalogue-code-repair-python-floor","catalogue-code-repair-typescript-affine"],
            arms=["omit=stable","before_history=handoff","before_history=recovery_only"],
            architectures=["react"], editor_modes=["hashline","declared"],
            effort_modes=list(MODES), repetitions=2,max_steps=16,context_limit_tokens=131072,
            budget_usd_micros=20_000_000,parallelism=10,inference_pool="inference-ollama",
            inference_wait_seconds=60)
        p=c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),1152)
        self.assertEqual(p["max_posts"],18432)
        self.assertEqual(Counter(j["effort_mode"] for j in p["jobs"]),dict.fromkeys(MODES,192))
        generated=dict(sources())
        selected={j["harness_source"]+".nim" for j in p["jobs"]}
        self.assertEqual(len(selected),36)
        for group in range(0,len(p["jobs"]),len(MODES)):
            batch=p["jobs"][group:group+len(MODES)]
            self.assertEqual({j["effort_mode"] for j in batch},set(MODES))
            for field in ("case_id","initial_corpus_sha256","placement","catalogue_ranking","architecture","editor_mode","lane_id","max_posts"):
                self.assertEqual(len({j[field] for j in batch}),1)
            for j in batch:
                f=j["harness_source"]+".nim"
                self.assertEqual(generated[f],(Path(__file__).parent/"campaigns/editor_harnesses"/f).read_text())
                self.assertEqual(generated[f].count("import nimagent"),1)
                m=j["effort_mode"]
                self.assertEqual("cfg.budgetAwareEffort = true" in generated[f],m=="budget_aware")
                if m not in ("standard","budget_aware"):
                    self.assertIn("cfg.effortComponents = {"+", ".join(COMPONENTS[m])+"}",generated[f])
        report=c.comparison(p,[],[])["effort_comparison"]
        self.assertEqual(report["schema"],"nimagent.catalogue-effort-comparison/2")
        self.assertEqual(report["planned_blocks"],192)
        self.assertEqual(len(report["contrasts"]),9)
        self.assertTrue(all(x["total"]["resolved_pairs"]==0 and x["total"]["planned_pairs"]==192 for x in report["contrasts"]))
        self.assertEqual({(a["reference_mode"],a["candidate_mode"]) for a in report["contrasts"]},
                         {(MODES[0],m) for m in MODES[1:]} | set(zip(MODES,MODES[1:])))
        for bad in (dict(effort_modes=list(MODES[:-1])),dict(architectures=["review"])):
            with self.assertRaises(ValueError):c.build_plan("a"*40,dict(settings,**bad),{},"b"*64)

    def test_focused_phase_architecture_panel_has_independent_sources(self):
        from catalogue_effort import FOCUSED_MODES
        from generate_editor_harnesses import sources
        settings = dict(plan()["settings"], models=["deepseek-v4.1-flash:1017","gpt-oss:120b","gemma4:31b","mimo-v2.6-pro"],
            cases=["catalogue-code-repair-python-clamp","catalogue-code-repair-python-threshold",
                   "catalogue-code-repair-python-floor","catalogue-code-repair-typescript-affine"],
            arms=["omit=stable","before_history=handoff","before_history=recovery_only","before_history=action_silent"],
            architectures=["react","review"], editor_modes=["hashline","declared"],
            effort_modes=list(FOCUSED_MODES), repetitions=2,max_steps=16,context_limit_tokens=131072,
            budget_usd_micros=20_000_000,parallelism=10,inference_pool="inference-ollama",
            inference_wait_seconds=60)
        p=c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),1024)
        self.assertEqual(p["max_posts"],16384)
        generated=dict(sources())
        selected={j["harness_source"]+".nim" for j in p["jobs"]}
        self.assertEqual(len(selected),32)
        for f in selected:
            self.assertEqual(generated[f],(Path(__file__).parent/"campaigns/editor_harnesses"/f).read_text())
            self.assertEqual(generated[f].count("import nimagent"),1)
        report=c.comparison(p,[],[])["effort_comparison"]
        self.assertEqual(report["modes"],list(FOCUSED_MODES))
        self.assertEqual(report["planned_blocks"],512)
        self.assertEqual(len(report["contrasts"]),1)

    def test_effort_ablation_adjacent_resolved_contrasts(self):
        from catalogue_effort import MODES,compare_effort
        base=dict(model="fixture",case_id="fixture",architecture="react",editor_mode="declared",
                  placement="omit",catalogue_ranking="stable",repetition=1)
        cells=[]
        for i,m in enumerate(MODES):
            good=i in (1,3,5)
            cells.append(dict(base,effort_mode=m,status="indeterminate" if i==4 else "passed" if good else "failed",
                quality_pass=good,question_diagnostics={"initial":{"repair_hidden_pass":good,"repair_agent_verified_final":good}},
                usage_complete=i!=4,physical_posts=6-i,accounted_usd_micros=(6-i)*100,elapsed_ms=(6-i)*1000))
        result=compare_effort(cells,MODES)
        d={(x["reference_mode"],x["candidate_mode"]):x["total"] for x in result["contrasts"]}
        self.assertEqual(d["budget_hints","read_guidance"]["outcomes"]["strict"],{"reference_only":1})
        self.assertEqual(d["read_guidance","reserve_report"]["outcomes"]["strict"],{"candidate_only":1})
        self.assertEqual(d["reserve_report","guarded_report"]["outcomes"]["strict"],{"unobserved":1})
        self.assertEqual(d["guarded_report","budget_aware"]["usage_pairs"],0)
        self.assertEqual(d["standard","budget_aware"]["candidate_minus_reference"]["physical_posts"],{"n":1,"sum":-5})
        with self.assertRaises(ValueError):compare_effort(cells[:-1],MODES)

    def test_effort_comparison_keeps_unknown_outcomes_and_usage_separate(self):
        from catalogue_effort import compare_effort
        base = dict(model="fixture", case_id="fixture", architecture="react",
                    editor_mode="hashline", placement="omit", catalogue_ranking="stable")
        def cell(rep, mode, status, strict, hidden, verified, posts, usage):
            return dict(base, repetition=rep, effort_mode=mode, status=status,
                        quality_pass=strict, question_diagnostics={"initial":{
                            "repair_hidden_pass":hidden,"repair_agent_verified_final":verified}},
                        usage_complete=usage, physical_posts=posts,
                        accounted_usd_micros=100*posts,elapsed_ms=1000*posts)
        cells = [cell(1,"standard","failed",False,True,True,8,True),
                 cell(1,"budget_aware","passed",True,True,True,5,True),
                 cell(2,"standard","indeterminate",False,None,None,2,False),
                 cell(2,"budget_aware","passed",True,True,True,4,True),
                 cell(3,"standard","passed",True,True,True,6,True),
                 cell(3,"budget_aware","failed",False,False,False,7,False)]
        result=compare_effort(cells)["total"]
        self.assertEqual(result["planned_pairs"],3)
        self.assertEqual(result["resolved_pairs"],2)
        self.assertEqual(result["usage_pairs"],1)
        self.assertEqual(result["outcomes"]["strict"],{"effort_only":1,"unobserved":1,"standard_only":1})
        self.assertEqual(result["outcomes"]["hidden"],{"both_pass":1,"unobserved":1,"standard_only":1})
        self.assertEqual(result["effort_minus_standard"]["physical_posts"],{"n":1,"sum":-3})
        with self.assertRaises(ValueError):
            compare_effort(cells[:-1])

    def test_editor_panel_frozen_matched_design_and_card(self):
        cases = ["catalogue-code-repair-python-affine", "catalogue-code-repair-typescript-affine"]
        modes = list(c.EDITOR_MODES)
        arms = ["omit=stable", "before_history=progressive", "before_history=handoff"]
        settings = dict(plan()["settings"], models=["gpt-oss:120b", "mimo-v2.6-pro"],
            cases=cases, editor_modes=modes, arms=arms, architectures=["react","review","metacognition"],
            repetitions=2, max_steps=16, budget_usd_micros=20_000_000, parallelism=8)
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]), 288)
        by_block = {}
        for job in p["jobs"]:
            by_block.setdefault(job["block_id"], []).append(job)
        self.assertEqual(len(by_block), 96)
        self.assertEqual(len({j["id"] for j in p["jobs"]}),288)
        for group in by_block.values():
            self.assertEqual(len(group),3)
            self.assertEqual(len({j["editor_mode"] for j in group}),1)
            self.assertEqual(len({j["initial_corpus_sha256"] for j in group}),1)
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in group},
                {tuple(a.split("=")) for a in arms})
        report = c.comparison(p, [], [])
        self.assertEqual({row["editor_mode"] for row in report["configurations"]},set(modes))
        self.assertEqual(len(report["configurations"]),144)
        for bad in ({"editor_modes":[]},{"editor_modes":["exact","exact"]},
                    {"editor_modes":["other"]},{"cases":["catalogue-documents-long"]}):
            with self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,**bad),{},"b"*64)
        with tempfile.TemporaryDirectory() as td:
            out=Path(td).resolve()
            worker=out/"worker-bin/catalogue-worker"
            worker.parent.mkdir()
            worker.write_bytes(b"fixture")
            frozen=c.build_plan("a"*40,settings,{},c.offline.file_hash(worker))
            (out/"plan.json").write_text(json.dumps(frozen))
            argv=make_card(out,528,sha256(frozen),"/private/keys")["commands"][0]
            self.assertEqual(argv[argv.index("--editor-modes")+1:argv.index("--editor-modes")+5],modes)
            self.assertEqual(argv[argv.index("--budget-usd")+1],"20")

    def test_mixed_plan_status_checks_only_selected_multilingual_controls(self):
        settings = dict(plan()["settings"], models=["beam"], cases=["catalogue-documents-long",
            "catalogue-code-repair-python-clamp"], arms=["omit=stable","before_history=handoff"],
            max_steps=16, trajectory_max_steps=8)
        p = c.build_plan("a"*40,settings,{},"b"*64)
        with tempfile.TemporaryDirectory() as td:
            out=Path(td).resolve()
            with c.offline.campaign_lock(out):
                c.offline.atomic_json(out/"plan.json",p)
            observed=status.inspect(out)
            self.assertEqual(set(observed["stages"]),set(status.STAGES)|{"multilingual-catalogue-code-repair-python-clamp"})
            self.assertEqual(observed["ledger"],"absent")

    def test_cycle_is_paired_against_progressive_at_each_fixed_placement(self):
        settings = dict(plan()["settings"], architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=16, corpus_profile="repair", catalogue_ranking="cycle_paired",
            placements=["omit","before_history","before_decision"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),600)
        self.assertEqual(p["max_posts"],9600)
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        for block in {j["block_id"] for j in p["jobs"]}:
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]
                if j["block_id"] == block}, {("omit","stable"),
                ("before_history","progressive"),("before_history","cycle"),
                ("before_decision","progressive"),("before_decision","cycle")})

    def test_objective_plan_is_fixed_placement_five_arm_ablation(self):
        settings = dict(plan()["settings"], architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=16, corpus_profile="objective-repair", catalogue_ranking="objective_paired",
            placements=["omit","before_history"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),600)
        self.assertEqual(p["max_posts"],9600)
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        for block in {j["block_id"] for j in p["jobs"]}:
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]
                if j["block_id"] == block}, {("omit","stable"),
                ("before_history","progressive"),("before_history","cycle"),
                ("before_history","objective"),("before_history","objective_adaptive")})

    def test_relational_plan_keeps_corpus_placement_and_adaptive_baseline_fixed(self):
        settings = dict(plan()["settings"], architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=16, corpus_profile="objective-repair", catalogue_ranking="relational_paired",
            placements=["omit","before_history"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),360)
        self.assertEqual(p["max_posts"],5760)
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        for block in {j["block_id"] for j in p["jobs"]}:
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]
                if j["block_id"] == block}, {("omit","stable"),
                ("before_history","objective_adaptive"),("before_history","relational")})

    def test_multilingual_fixed_model_placement_panel(self):
        mapping = {"gpt-oss:120b":"before_history",
                   "deepseek-v4.1-flash:1017":"before_history", "gemma4:31b":"before_decision"}
        for ranking, modes in [("objective_adaptive_paired", {"progressive","objective_adaptive"}),
                               ("relational_paired", {"objective_adaptive","relational"}),
                               ("coverage_paired", {"objective_adaptive","coverage"}),
                               ("handoff_paired", {"objective_adaptive","handoff"})]:
            settings = dict(plan()["settings"], architectures=["review","metacognition"],
                repetitions=3, context_limit_tokens=131072, budget_usd_micros=8000000,
                max_steps=16, corpus_profile="multilingual-repair", catalogue_ranking=ranking,
                placements=["omit","before_history","before_decision"], model_placements=mapping)
            p = c.build_plan("a"*40, settings, {}, "b"*64)
            self.assertEqual(len(p["jobs"]),594)
            self.assertEqual(p["max_posts"],9504)
            self.assertEqual(sum("python" in j["case_id"] for j in p["jobs"]),324)
            lanes = {lane["id"]:lane["model"] for lane in p["lanes"]}
            blocks = {}
            for j in p["jobs"]:
                blocks.setdefault(j["block_id"],[]).append(j)
            for block in blocks.values():
                self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in block},
                    {("omit","stable")} | {(mapping[lanes[block[0]["lane_id"]]],m) for m in modes})
            with tempfile.TemporaryDirectory() as td:
                out = Path(td)
                worker = out/"worker-bin/catalogue-worker"
                worker.parent.mkdir()
                worker.write_bytes(b"fixture")
                frozen = c.build_plan("a"*40,settings,{},c.offline.file_hash(worker))
                (out/"plan.json").write_text(json.dumps(frozen))
                argv = make_card(out,518,sha256(frozen),"/private/keys")["commands"][0]
                start = argv.index("--model-placements")+1
                self.assertEqual(argv[start:start+3],[f"{m}={mapping[m]}" for m in settings["models"]])
            for invalid in ({}, dict(mapping, unknown="before_history"), dict(mapping, **{"gemma4:31b":"omit"})):
                with self.assertRaises(ValueError):
                    c.build_plan("a"*40, dict(settings,model_placements=invalid), {}, "b"*64)

    def test_action_silent_and_full_panel_share_matched_control(self):
        mapping = {"gpt-oss:120b":"before_history",
                   "deepseek-v4.1-flash:1017":"before_history", "gemma4:31b":"before_decision"}
        matrix = dict(plan()["settings"], architectures=["review","metacognition"],
            repetitions=2, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=16, corpus_profile="multilingual-repair",
            placements=["omit","before_history","before_decision"], model_placements=mapping,
            parallelism=10)
        panel = {"stable","lexical","reactive","progressive","cycle","objective",
                 "objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only"}
        for label, modes in [("action_silent_paired",{"objective_adaptive","coverage","handoff","action_silent"}),
                             ("search_gated_paired",{"objective_adaptive","action_silent","search_gated"}),
                             ("recovery_probe_paired",{"handoff","action_silent","search_gated","recovery_only"}),
                             ("catalogue_panel",panel)]:
            p = c.build_plan("a"*40,dict(matrix,catalogue_ranking=label),{},"b"*64)
            self.assertEqual(len(p["jobs"]),132*(len(modes)+1))
            self.assertEqual(p["max_posts"],len(p["jobs"])*16)
            lanes = {lane["id"]:lane["model"] for lane in p["lanes"]}
            blocks = {}
            for job in p["jobs"]:
                blocks.setdefault(job["block_id"],[]).append(job)
            self.assertEqual(len(blocks),132)
            for block in blocks.values():
                self.assertEqual(len(block),len(modes)+1)
                self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in block},
                    {("omit","stable")} | {(mapping[lanes[block[0]["lane_id"]]],m) for m in modes})
                self.assertEqual(len({j["initial_corpus_sha256"] for j in block}),1)
                self.assertEqual(len({j["updated_corpus_sha256"] for j in block}),1)

    def test_recovery_probe_526_retains_handoff_and_is_budget_bounded(self):
        models=["gpt-oss:120b","deepseek-v4.1-flash:1017"]
        settings=dict(plan()["settings"], models=models, architectures=["review","metacognition"],
            repetitions=2,context_limit_tokens=131072,budget_usd_micros=8000000,
            max_steps=16,corpus_profile="multilingual-repair",catalogue_ranking="recovery_probe_paired",
            placements=["omit","before_history"],model_placements={m:"before_history" for m in models},
            parallelism=10)
        p=c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),440)
        self.assertEqual(p["max_posts"],7040)
        blocks={}
        for job in p["jobs"]:
            blocks.setdefault(job["block_id"],[]).append(job)
        self.assertEqual(len(blocks),88)
        for block in blocks.values():
            self.assertEqual(len(block),5)
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in block},
                {("omit","stable")} | {("before_history",m) for m in
                    ("handoff","action_silent","search_gated","recovery_only")})
            self.assertEqual(len({j["initial_corpus_sha256"] for j in block}),1)
            self.assertEqual(len({j["updated_corpus_sha256"] for j in block}),1)

    def test_coverage_parallel_card_has_matched_frozen_arms(self):
        mapping = {"gpt-oss:120b":"before_history",
                   "deepseek-v4.1-flash:1017":"before_history", "gemma4:31b":"before_decision"}
        settings = dict(plan()["settings"], architectures=["review","metacognition"],
            repetitions=3, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=16, corpus_profile="multilingual-repair", catalogue_ranking="coverage_paired",
            placements=["omit","before_history","before_decision"], model_placements=mapping,
            parallelism=10)
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),594)
        self.assertEqual(p["max_posts"],9504)
        self.assertEqual(p["settings"]["parallelism"],10)
        blocks = {}
        for j in p["jobs"]:
            blocks.setdefault(j["block_id"], []).append(j)
        self.assertEqual(len(blocks),198)
        for block in blocks.values():
            self.assertEqual({j["catalogue_ranking"] for j in block},
                             {"stable","objective_adaptive","coverage"})
            self.assertEqual(len({j["initial_corpus_sha256"] for j in block}),1)
        self.assertNotEqual(sha256(p),sha256(c.build_plan("a"*40,dict(settings,parallelism=1),{},"b"*64)))

    def test_reactive_paired_plan_and_unobserved_pairs(self):
        settings = dict(plan()["settings"], models=list(c.DEFAULT_CATALOGUE_MODELS), architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=8, corpus_profile="long", catalogue_ranking="reactive_paired",
            placements=["omit","before_history"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),360)
        self.assertEqual(p["max_posts"],23040)
        self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]},
            {("omit","stable"),("before_history","lexical"),("before_history","reactive")})
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        report = c.comparison(p,[],[])
        self.assertEqual(len(report["reactive_pairs"]),120)
        self.assertTrue(all(not r["observed"] and r["reactive_normalized"] is None and
            not r["normalized_usage_matched"] for r in report["reactive_pairs"]))
        self.assertEqual(report["ranking_pairs"],[])
        self.assertEqual(len(report["reactive_comparisons"]),12)
        selected = next(j for j in p["jobs"] if j["catalogue_ranking"]=="reactive")
        baseline = next(j for j in p["jobs"] if j["block_id"]==selected["block_id"]
                        and j["catalogue_ranking"]=="lexical")
        def receipt(j, strict):
            return dict(job_id=j["id"], status="passed" if strict else "failed",
                authority_pass=True, checks=dict(quality_success=strict,recoverable_quality_success=True))
        report = c.comparison(p,[receipt(selected,True),receipt(baseline,False)],[])
        pair = next(x for x in report["reactive_pairs"] if x["block_id"]==selected["block_id"])
        self.assertTrue(pair["reactive_strict"])
        self.assertFalse(pair["lexical_strict"])
        self.assertTrue(pair["reactive_normalized"] and pair["lexical_normalized"])
        self.assertFalse(pair["normalized_usage_matched"])
        agg = next(x for x in report["reactive_comparisons"] if x["observed_pairs"]==1)
        self.assertEqual(agg["strict_outcomes"],{"reactive_only":1,"unobserved":9})
        self.assertEqual(agg["normalized_outcomes"],{"both_pass":1,"unobserved":9})
        self.assertEqual(agg["paired_normalized_deltas"]["prompt_tokens"],{"n":0,"sum":None})

    def test_single_mission_panel_requests_one_global_task_and_four_targets(self):
        p = c.build_plan("a"*40, dict(models=list(c.DEFAULT_CATALOGUE_MODELS),architectures=["review","metacognition"],
            repetitions=10,catalogue_token_cap=2048,context_limit_tokens=131072,
            budget_usd_micros=8000000,max_steps=16,corpus_profile="mission",
            catalogue_ranking="progressive_paired",placements=["omit","before_history"]),{},"b"*64)
        self.assertEqual(len(p["jobs"]),360)
        self.assertEqual(p["max_posts"],5760)
        self.assertEqual({j["case_id"] for j in p["jobs"]},set(fixtures.MISSION_CASES))
        self.assertEqual({j["max_steps"] for j in p["jobs"]},{16})
        for case in fixtures.MISSION_CASES:
            self.assertEqual(fixtures.stages_for(case),("initial",))
            for rep in range(1,11):
                self.assertEqual(len(set(fixtures.target_indices(case,rep))),4)
        self.assertEqual(len(c.comparison(p,[],[])["progressive_pairs"]),120)
        j=next(j for j in p["jobs"] if j["placement"]=="omit")
        step=dict(stage="initial",content_pass=True,format_pass=True,citations_pass=True,
            completion_pass=True,run_status="rsCompleted",run_code="",first_catalogue_rows=0,
            first_target_rank=0,normalization_source="sdk_runtime",final_object_status="fosValidated",
            recoverable_exact=True,normalized_format_pass=True,normalized_content_pass=True,
            normalized_citations_pass=True,mission_target_count=4,mission_read_count=4,
            verified_reads=[dict(path_sha256=hashlib.sha256(fixtures.source_name(j["case_id"],i,j["repetition"]).encode()).hexdigest(),
                oracle_supports=True,start_line=1,end_line=2) for i in fixtures.target_indices(j["case_id"],j["repetition"])])
        checks={k:j[k] for k in ("placement","catalogue_token_cap","context_limit_tokens",
            "initial_corpus_sha256","updated_corpus_sha256","catalogue_ranking")}
        checks.update(question_count=1,completed_questions=1,quality_success=True,citations_pass=True,
                      recoverable_quality_success=True,steps=[step])
        result=dict(protocol="nimagent-self-service-worker/1",job_id=j["id"],case_id=j["case_id"],
            architecture=j["architecture"],content_pass=True,format_pass=True,authority_pass=True,
            completion_pass=True,configured_before=[{"model":j["architecture"]}],
            configured_after=[{"model":j["architecture"]}],status="passed",checks=checks,
            metrics={"context_manifests":[{"stage":"initial","catalogue_layout":
                {"requestedPlacement":"omit","admittedReports":0},"catalogue_rows":[]}]})
        with tempfile.TemporaryDirectory() as td:
            path=Path(td)/"mission.json"
            path.write_text(json.dumps(result))
            self.assertEqual(live.worker_result(path,j),result)
            for mutation in (lambda s:s["verified_reads"].pop(),
                             lambda s:s["verified_reads"].__setitem__(1,s["verified_reads"][0]),
                             lambda s:s["verified_reads"][0].update(start_line=3,end_line=3),
                             lambda s:s.update(mission_read_count=3)):
                bad=copy.deepcopy(result)
                mutation(bad["checks"]["steps"][0])
                path.write_text(json.dumps(bad))
                with self.assertRaises(c.offline.CampaignError): live.worker_result(path,j)

    def test_navigation_panel_preserves_old_mission_plan(self):
        settings = dict(models=list(c.DEFAULT_CATALOGUE_MODELS),architectures=["react","review","metacognition"],
            repetitions=10,catalogue_token_cap=2048,context_limit_tokens=131072,
            budget_usd_micros=8000000,max_steps=16,corpus_profile="navigation",
            catalogue_ranking="progressive_paired",placements=["omit","before_history"])
        p=c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),270)
        self.assertEqual(p["max_posts"],4320)
        self.assertEqual({j["case_id"] for j in p["jobs"]},set(fixtures.NAVIGATION_CASES))
        self.assertEqual(len(c.comparison(p,[],[])["progressive_pairs"]),90)
        self.assertEqual({len(fixtures.target_indices(j["case_id"],j["repetition"])) for j in p["jobs"]},{4})
        self.assertEqual(set(fixtures.MISSION_CASES),{"catalogue-code-mission","catalogue-documents-mission"})

    def test_progressive_pair_is_normalized_and_usage_matched_only_when_observed(self):
        settings = dict(plan()["settings"], models=list(c.DEFAULT_CATALOGUE_MODELS), architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=8, corpus_profile="long", catalogue_ranking="progressive_paired",
            placements=["omit","before_history"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),360)
        self.assertEqual(p["max_posts"],23040)
        self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]},
            {("omit","stable"),("before_history","reactive"),("before_history","progressive")})
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        report = c.comparison(p,[],[])
        self.assertEqual(len(report["progressive_pairs"]),120)
        self.assertTrue(all(x["normalized_outcome"]=="unobserved" for x in report["progressive_pairs"]))
        candidate = next(j for j in p["jobs"] if j["catalogue_ranking"]=="progressive")
        baseline = next(j for j in p["jobs"] if j["block_id"]==candidate["block_id"]
                        and j["catalogue_ranking"]=="reactive")
        omit = next(j for j in p["jobs"] if j["block_id"]==candidate["block_id"] and j["placement"]=="omit")
        def receipt(j, strict):
            return dict(job_id=j["id"], status="passed" if strict else "failed",
                authority_pass=True, checks=dict(quality_success=strict,recoverable_quality_success=True))
        report = c.comparison(p,[receipt(candidate,True),receipt(baseline,False),receipt(omit,False)],[])
        pair = next(x for x in report["progressive_pairs"] if x["block_id"]==candidate["block_id"])
        self.assertTrue(pair["progressive_strict"])
        self.assertFalse(pair["reactive_strict"])
        self.assertEqual(pair["normalized_outcome"],"both_pass")
        self.assertFalse(pair["normalized_usage_matched"])
        self.assertIsNone(pair["delta_normalized"]["prompt_tokens"])
        shifted = next(x for x in report["matched_comparisons"] if x["block_id"]==candidate["block_id"]
                       and x["catalogue_ranking"]=="progressive")
        self.assertEqual(shifted["normalized_outcome"],"both_pass")
        self.assertFalse(shifted["quality_matched"])

    def test_all_rankings_plan_retains_admitted_stable_training_control(self):
        settings = dict(plan()["settings"], models=list(c.DEFAULT_CATALOGUE_MODELS), architectures=["review","metacognition"],
            repetitions=10, context_limit_tokens=131072, budget_usd_micros=8000000,
            max_steps=8, corpus_profile="long", catalogue_ranking="all_rankings",
            placements=["omit","before_history"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]),480)
        self.assertEqual(p["max_posts"],30720)
        self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in p["jobs"]},
            {("omit","stable"),("before_history","stable"),("before_history","lexical"),
             ("before_history","reactive")})
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()),{10})
        report = c.comparison(p,[],[])
        self.assertEqual(len(report["ranking_pairs"]),120)
        self.assertEqual(len(report["reactive_pairs"]),120)
        self.assertTrue(all(not r["observed"] for r in report["ranking_pairs"]+report["reactive_pairs"]))

    def test_varied_balanced_families_and_sources(self):
        p = c.build_plan("a"*40, dict(models=list(c.DEFAULT_CATALOGUE_MODELS), architectures=["review","metacognition"],
            repetitions=12, catalogue_token_cap=2048, context_limit_tokens=65536,
            budget_usd_micros=6_000_000, max_steps=8, corpus_profile="varied",
            catalogue_ranking="paired", placements=["omit","before_latest_user","decision_tail"]), {}, "b"*64)
        self.assertEqual(len(p["jobs"]), 720)
        self.assertEqual(p["max_posts"], 17280)
        self.assertEqual(set(Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
            j["catalogue_ranking"]) for j in p["jobs"]).values()), {12})
        for case in fixtures.VARIED_CASES:
            for stage in range(3):
                self.assertEqual(len({fixtures.target_indices(case,r)[stage] for r in range(1,13)}),12)
                self.assertGreater(len({fixtures.target_name(case,r,stage) for r in range(1,13)}),5)
            for r in range(1,31):
                names = {fixtures.source_name(case,i,r) for i in range(12)} | {
                    fixtures.source_name(case,i,r,noise=True) for i in range(48)}
                self.assertEqual(len(names),60)
                self.assertNotEqual(fixtures.corpus_digest(case,r),fixtures.corpus_digest(case,r,True))
            self.assertEqual(fixtures.repetition_family(case,1),fixtures.repetition_family(case,13))
        for j in p["jobs"]:
            self.assertEqual(j["repetition_family"], fixtures.repetition_family(j["case_id"],j["repetition"]))

    def test_long_trajectory_balanced_plan_and_stage_integrity(self):
        settings = dict(models=list(c.DEFAULT_CATALOGUE_MODELS), architectures=["review", "metacognition"],
                        repetitions=6, catalogue_token_cap=2048, context_limit_tokens=131072,
                        budget_usd_micros=8_000_000, max_steps=8, corpus_profile="long",
                        catalogue_ranking="paired", placements=["omit", "before_history", "before_latest_user"])
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]), 360)
        self.assertEqual(p["max_posts"], 23040)
        self.assertEqual({j["max_posts"] for j in p["jobs"]}, {64})
        self.assertEqual({j["case_id"] for j in p["jobs"]}, set(fixtures.LONG_CASES))
        self.assertEqual({j["repetition_family"] for j in p["jobs"]}, set(range(6)))
        self.assertEqual(set(Counter(j["block_id"] for j in p["jobs"]).values()), {5})
        with self.assertRaises(ValueError):
            c.build_plan("a"*40, dict(settings, max_steps=16), {}, "b"*64)
        j = next(j for j in p["jobs"] if j["placement"] == "omit")
        case, rep = j["case_id"], j["repetition"]
        stages = fixtures.stages_for(case)
        self.assertEqual(len(stages), 8)
        self.assertEqual(fixtures.target_name(case,rep,0), fixtures.target_name(case,rep,4))
        self.assertEqual(fixtures.target_name(case,rep,4), fixtures.target_name(case,rep,7))
        self.assertNotEqual(j["initial_corpus_sha256"],j["updated_corpus_sha256"])
        self.assertEqual({x["question_count"] for x in c.comparison(p,[],[])["cells"]},{8})
        checks = {k:j[k] for k in ("placement","catalogue_token_cap","context_limit_tokens",
                                    "initial_corpus_sha256","updated_corpus_sha256","catalogue_ranking")}
        checks.update(question_count=8, completed_questions=8, quality_success=True, citations_pass=True,
                      recoverable_quality_success=True, steps=[dict(stage=s, content_pass=True, format_pass=True,
                        citations_pass=True, completion_pass=True, run_status="rsCompleted", run_code="",
                        first_catalogue_rows=0, first_target_rank=0, normalization_source="sdk_runtime",
                        final_object_status="fosValidated", recoverable_exact=True, normalized_format_pass=True,
                        normalized_content_pass=True, normalized_citations_pass=True) for s in stages])
        r = dict(protocol="nimagent-self-service-worker/1",job_id=j["id"],case_id=case,
                 architecture=j["architecture"], content_pass=True,format_pass=True,authority_pass=True,
                 completion_pass=True, configured_before=[{"model":j["architecture"]}],
                 configured_after=[{"model":j["architecture"]}],status="passed",checks=checks,
                 metrics={"context_manifests":[{"stage":s,"catalogue_layout":
                    {"requestedPlacement":"omit","admittedReports":0},"catalogue_rows":[]} for s in stages]})
        with tempfile.TemporaryDirectory() as td:
            path = Path(td)/"result.json"
            path.write_text(json.dumps(r))
            self.assertEqual(live.worker_result(path,j),r)
            for mutate in (lambda x:x["checks"]["steps"].pop(),
                           lambda x:x["checks"]["steps"][-1].update(final_object_status="fosRefused"),
                           lambda x:x["metrics"]["context_manifests"].pop()):
                bad = copy.deepcopy(r)
                mutate(bad)
                path.write_text(json.dumps(bad))
                with self.assertRaises(c.offline.CampaignError): live.worker_result(path,j)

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

    def test_replicated_matrix_and_rotation(self):
        p = plan(30)
        jobs = p["jobs"]
        self.assertEqual(len(jobs), 900)
        self.assertEqual(len({j["id"] for j in jobs}), 900)
        self.assertEqual(p["max_posts"], 10800)
        self.assertLess(len(json.dumps(p).encode()), 8 * 1024 * 1024)
        counts = Counter((j["lane_id"], j["case_id"], j["placement"]) for j in jobs)
        self.assertEqual(len(counts), 30)
        self.assertEqual(set(counts.values()), {30})
        positions = Counter((j["lane_id"], j["case_id"], j["placement"], j["position"]) for j in jobs)
        self.assertEqual(len(positions), 150)
        self.assertEqual(set(positions.values()), {6})
        groups = {}
        for j in jobs:
            groups.setdefault(j["block_id"], []).append(j)
        self.assertEqual(len(groups), 180)
        for group in groups.values():
            self.assertEqual(len(group), 5)
            self.assertEqual(len({j["initial_corpus_sha256"] for j in group}), 1)
            self.assertEqual(len({j["updated_corpus_sha256"] for j in group}), 1)
        for case in c.CASES:
            self.assertEqual(len({j["initial_corpus_sha256"] for j in jobs if j["case_id"] == case}), 30)
        report = c.comparison(p, [], [])
        self.assertEqual(len(report["configurations"]), 30)
        for row in report["configurations"]:
            self.assertEqual(row["planned"], 30)
            self.assertEqual(row["statuses"], {"not_run": 30})
            self.assertIsNone(row["totals"]["prompt_tokens"])
            if row["placement"] != "omit":
                self.assertEqual(row["paired_deltas"]["prompt_tokens"], {"n": 0, "sum": None})
        for invalid in (0, 31, True):
            with self.assertRaises(ValueError):
                plan(invalid)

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
        group = next(x for x in report["configurations"] if x["model"] == p["lanes"][0]["model"]
                     and x["case_id"] == first["case_id"] and x["placement"] == other["placement"])
        self.assertEqual(group["paired_deltas"]["prompt_tokens"], {"n": 1, "sum": -20})
        self.assertEqual(group["paired_deltas"]["cached_prompt_tokens"], {"n": 0, "sum": None})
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


    def test_child_catalogue_is_not_parent_arm_and_unverified_stages_are_rejected(self):
        for placement in ("omit", "before_history"):
            parent = {"stage": "initial", "catalogue_layout": {
                "requestedPlacement": placement, "admittedReports": int(placement != "omit")}}
            child = {"stage": "initial-child-1", "parent_stage": "initial",
                     "trace_available": True, "authority": True}
            child_manifest = {"stage": child["stage"], "catalogue_layout": None,
                              "catalogue_rows": []}
            result = {"authority_pass": True, "metrics": {
                "delegated_children": [child], "context_manifests": [parent, child_manifest]}}
            job = {"placement": placement}
            self.assertEqual(live.validate_catalogue_manifests(result, job, ("initial",)),
                             [parent, child_manifest])
            for mutation, code in (
                (lambda r: r["metrics"]["context_manifests"][0]["catalogue_layout"].update(requestedPlacement="decision_tail"),
                 "parent_catalogue_layout"),
                (lambda r: r["metrics"]["delegated_children"][0].update(trace_available=False),
                 "manifest_stage"),
                (lambda r: r["metrics"]["delegated_children"][0].update(authority=False),
                 "delegated_child_receipt"),
                (lambda r: r["metrics"]["context_manifests"][1].update(stage="unverified-child"),
                 "manifest_stage"),
                (lambda r: r["metrics"]["context_manifests"][1].update(catalogue_rows=[{}]),
                 "child_catalogue_layout")):
                bad = copy.deepcopy(result)
                mutation(bad)
                with self.assertRaises(c.offline.CampaignError) as err:
                    live.validate_catalogue_manifests(bad, job, ("initial",))
                self.assertEqual(live.receipt_diagnostic(err.exception), code)
        self.assertEqual(live.receipt_diagnostic(c.offline.CampaignError("PRIVATE")), "other_receipt_validation")

    def test_first_target_rank_is_cross_checked_against_first_manifest_only(self):
        import hashlib
        p = plan()
        j = next(j for j in p["jobs"] if j["placement"] == "decision_tail"
                 and j["case_id"] == "catalogue-code")
        checks = {k: j[k] for k in ("placement", "catalogue_token_cap", "context_limit_tokens",
                    "initial_corpus_sha256", "updated_corpus_sha256")}
        checks.update(question_count=3, completed_questions=3, quality_success=True, citations_pass=True,
                      steps=[dict(stage=s, content_pass=True, format_pass=True, citations_pass=True,
                                  completion_pass=True,first_catalogue_rows=1,first_target_rank=0)
                             for s in ("initial","reuse","update")])
        r = dict(protocol="nimagent-self-service-worker/1", job_id=j["id"], case_id=j["case_id"],
                 architecture="react", content_pass=True, format_pass=True, authority_pass=True,
                 completion_pass=True, configured_before=[{"model":"react"}],
                 configured_after=[{"model":"react"}], status="passed", checks=checks,
                 metrics={"context_manifests": [{"stage": s, "catalogue_layout":
                      {"requestedPlacement": "decision_tail", "admittedReports":1},
                      "catalogue_rows":[{"path_sha256":"a"*64}]} for s in ("initial","reuse","update")]})
        r["metrics"]["context_manifests"].append({"stage":"initial","catalogue_layout":{
            "requestedPlacement":"decision_tail","admittedReports":1},"catalogue_rows":[
            {"path_sha256":hashlib.sha256(b"unit_07.nim").hexdigest()}]})
        with tempfile.TemporaryDirectory() as td:
            path=Path(td)/"result.json"
            path.write_text(json.dumps(r))
            self.assertEqual(live.worker_result(path,j),r)
            r["checks"]["steps"][0]["first_target_rank"]=1
            path.write_text(json.dumps(r))
            with self.assertRaises(c.offline.CampaignError):
                live.worker_result(path,j)

    def test_omnitest_card_is_explicit_pinned_and_cloud_only(self):
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            bin_dir = out / "worker-bin"
            bin_dir.mkdir()
            worker = bin_dir / "catalogue-worker"
            worker.write_bytes(b"fixture")
            p = c.build_plan("a"*40, dict(plan(30)["settings"], budget_usd_micros=6_000_000), {}, c.offline.file_hash(worker))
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
            argv = card["commands"][0]
            self.assertEqual(argv[argv.index("--repetitions") + 1], "30")
            self.assertEqual(argv[argv.index("--budget-usd") + 1], "6")
            self.assertEqual(card["timeout_seconds"], 604800)

    def test_rank_mode_frozen_and_lexical_card_generator(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            worker=out/"worker-bin/catalogue-worker"
            worker.parent.mkdir()
            worker.write_bytes(b"fixture")
            settings=dict(plan()["settings"],catalogue_ranking="lexical")
            p=c.build_plan("a"*40,settings,{},c.offline.file_hash(worker))
            self.assertTrue(all(j["catalogue_ranking"]=="lexical" for j in p["jobs"]))
            self.assertNotEqual(p["campaign_id"],plan()["campaign_id"])
            (out/"plan.json").write_text(json.dumps(p))
            card=make_card(out,506,sha256(p),"/private/keys")
            argv=card["commands"][0]
            self.assertEqual(argv[argv.index("--catalogue-ranking")+1],"lexical")
            self.assertTrue(all(row["catalogue_ranking"]=="lexical" for row in c.comparison(p,[],[])["cells"]))
            # A learned runtime policy must be independently approved and is
            # deliberately not an automatic campaign setting.
            with self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,catalogue_ranking="learned"),{},"b"*64)

    def test_paired_pressure_panel_and_no_mixed_rank_aggregates(self):
        settings = dict(plan(10)["settings"], catalogue_ranking="paired", corpus_profile="pressure",
                        architectures=["react", "metacognition"],
                        placements=["omit", "before_latest_user", "decision_tail"],
                        max_steps=8, context_limit_tokens=65536)
        p = c.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(p["jobs"]), 600)
        self.assertEqual(p["max_posts"], 14400)
        groups = {}
        for j in p["jobs"]:
            groups.setdefault(j["block_id"], []).append(j)
        for group in groups.values():
            self.assertEqual(len(group), 5)
            self.assertEqual(len({j["initial_corpus_sha256"] for j in group}), 1)
            self.assertEqual(len({j["updated_corpus_sha256"] for j in group}), 1)
            self.assertEqual({(j["placement"],j["catalogue_ranking"]) for j in group},
                {("omit","stable"), ("before_latest_user","stable"), ("before_latest_user","lexical"),
                 ("decision_tail","stable"), ("decision_tail","lexical")})
        self.assertEqual({j["case_id"] for j in p["jobs"]}, set(c.PRESSURE_CASES))
        self.assertEqual(len({j["id"] for j in p["jobs"]}), 600)
        positions = Counter((j["lane_id"],j["case_id"],j["architecture"],j["placement"],
                             j["catalogue_ranking"],j["position"]) for j in p["jobs"])
        self.assertEqual(len(positions), 300)
        self.assertEqual(set(positions.values()), {2})
        group = next(iter(groups.values()))
        stable, lexical = (next(j for j in group if j["placement"]=="decision_tail"
                                and j["catalogue_ranking"]==mode) for mode in ("stable","lexical"))
        def receipt(j, passed, rank):
            return {"job_id": j["id"], "status": "passed" if passed else "failed",
                "authority_pass": True, "checks": {"quality_success": passed, "steps": [
                    {"stage":"initial","first_catalogue_rows":10,"first_target_rank":rank}]}}
        report = c.comparison(p,[receipt(stable, False, 0),receipt(lexical, True, 1)],[])
        self.assertEqual(len(report["configurations"]), 60)
        self.assertEqual(len(report["ranking_pairs"]), 240)
        pair = next(x for x in report["ranking_pairs"] if x["block_id"] == stable["block_id"]
                    and x["placement"] == "decision_tail")
        self.assertTrue(pair["lexical_pass"])
        self.assertFalse(pair["stable_pass"])
        self.assertEqual(pair["target_admission_pairs"],
                         [{"stage":"initial","stable_rank":0,"lexical_rank":1}])
        self.assertFalse(pair["usage_matched"])
        result = next(x for x in report["ranking_comparisons"] if x["model"] == p["lanes"][0]["model"]
                      and x["case_id"] == stable["case_id"] and x["architecture"] == stable["architecture"]
                      and x["placement"] == "decision_tail")
        self.assertEqual(result["outcomes"], {"lexical_only":1,"unobserved":9})
        self.assertEqual(result["first_inference_target_admission"]["lexical_shown"],1)
        self.assertEqual(result["first_inference_target_admission"]["stable_shown"],0)
        self.assertEqual(result["paired_deltas"]["prompt_tokens"],{"n":0,"sum":None})
        for placements in (["omit"], ["omit","omit"], ["decision_tail","before_latest_user"]):
            with self.assertRaises(ValueError):
                c.build_plan("a"*40,dict(settings,placements=placements),{},"b"*64)

    def test_blocked_cli_reports_phase_not_exception_text(self):
        for phase in ("source", "plan", "authorization", "accounting", "availability"):
            def fail(argv, *, diagnostics):
                diagnostics["phase"] = phase
                raise c.offline.CampaignError("private path or key: NEVER-PUBLISH")
            err = StringIO()
            with patch.object(c, "main", side_effect=fail), redirect_stderr(err):
                self.assertEqual(c.cli([]), 2)
            self.assertIn("OMNITEST_DIAGNOSTIC_V1=" + phase, err.getvalue())
            self.assertNotIn("NEVER-PUBLISH", err.getvalue())
        def credential_fail(argv, *, diagnostics):
            diagnostics["phase"] = "credentials"
            raise CredentialError("Credential file is missing or cannot be opened safely")
        err = StringIO()
        with patch.object(c, "main", side_effect=credential_fail), redirect_stderr(err):
            self.assertEqual(c.cli([]), 2)
        self.assertIn("credential_file_unreadable", err.getvalue())
        self.assertIn("OMNITEST_DIAGNOSTIC_V1=credential_file_unreadable", err.getvalue())

    def test_generated_command_reaches_credentials_and_metadata_without_post(self):
        # Real git/worktree, prepare/frozen plan/generator/ledger/resume path.
        # Only the compiler and provider GET are fixtures; no model is called.
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            repo, output, tools = root / "repo", root / "output", root / "tools"
            repo.mkdir()
            tools.mkdir()
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            (repo / "fixture").write_text("source")
            subprocess.run(["git", "-C", str(repo), "add", "fixture"], check=True)
            subprocess.run(["git", "-C", str(repo), "-c", "user.name=fixture",
                            "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], check=True)
            corpus = [dict(case_id=case, repetition=rep, initial_corpus_sha256=c.corpus_digest(case, rep),
                           updated_corpus_sha256=c.corpus_digest(case, rep, True))
                      for case in c.ALL_CASES for rep in range(1, c.MAX_REPETITIONS + 1)]
            worker_text = "#!/usr/bin/env python3\nimport sys\nif sys.argv[1] == '--corpus-digests': print(" + repr(json.dumps(corpus)) + ")\n"
            nim = tools / "nim"
            nim.write_text("#!/usr/bin/env python3\nimport os,sys,pathlib\n"
                           "if sys.argv[1] == '--version': print('fixture Nim')\n"
                           "else:\n p=pathlib.Path(next(x[3:] for x in sys.argv if x.startswith('-o:')))\n"
                           " p.write_text(" + repr(worker_text) + ")\n p.chmod(0o700)\n")
            nim.chmod(0o700)
            nimble = tools / "nimble"
            nimble.write_text("#!/bin/sh\necho fixture Nimble\n")
            nimble.chmod(0o700)
            key = root / "keys"
            key.write_text("## NimAgentLibrary :\nollama_key fixture-only\nOtherProject=\nOLLAMA_API_KEY=foreign-fixture\n")
            key.chmod(0o600)
            baseline = dict(os.environ, PATH=str(tools) + os.pathsep + os.environ["PATH"])
            for name in ("NIMAGENT_OLLAMA_API_KEY", "NIMAGENTLIBRARY_OLLAMA_API_KEY"):
                baseline.pop(name, None)
            old_umask = os.umask(0o077)
            self.addCleanup(os.umask, old_umask)
            with patch.dict(os.environ, baseline, clear=True), patch.object(c.offline, "ROOT", repo), \
                    redirect_stdout(StringIO()):
                self.assertEqual(c.main(["--prepare", "--output", str(output), "--budget-usd", "3"]), 0)
                frozen = c.offline.read_json(output / "plan.json")
                command = make_card(output, 501, sha256(frozen), key)["commands"][0][2:]
                # Genuine missing-key-file refusal after approval (no cloud call).
                key.chmod(0o644)
                backup = key.with_suffix(".backup")
                key.rename(backup)
                err = StringIO()
                with patch.object(c, "preflight_availability") as get, redirect_stderr(err):
                    self.assertEqual(c.cli(command), 2)
                    get.assert_not_called()
                self.assertIn("credential_file_unreadable", err.getvalue())
                state = json.loads(next(line.split("=", 1)[1] for line in err.getvalue().splitlines()
                                       if line.startswith("OMNITEST_DIAGNOSTIC_V2=")))
                self.assertEqual(state, {"code": "credential_file_unreadable", "phase": "credentials",
                    "authorization": "verified", "ledger": "verified", "reserved_posts": 0,
                    "accounted_usd_micros": 0, "budget_usd_micros": 3000000,
                    "credentials": "rejected", "availability": "not_checked"})
                self.assertEqual(status.inspect(output)["reserved_posts"], 0)
                # Same plan/ledger, readable mode 0644: reach cloud metadata.
                backup.rename(key)
                err = StringIO()
                with patch.object(c, "preflight_availability", return_value={
                    "available": False, "reason": "credentials_rejected", "http_status": 401
                }) as get, patch.object(c.live, "execute_jobs") as posts, redirect_stderr(err):
                    self.assertEqual(c.cli(command), 2)
                    self.assertEqual(get.call_count, len(frozen["lanes"]))
                    posts.assert_not_called()
                self.assertIn("OMNITEST_DIAGNOSTIC_V1=availability_credentials_rejected", err.getvalue())
                state = json.loads(next(line.split("=", 1)[1] for line in err.getvalue().splitlines()
                                       if line.startswith("OMNITEST_DIAGNOSTIC_V2=")))
                self.assertEqual(state, {"code": "availability_credentials_rejected", "phase": "availability",
                    "authorization": "verified", "ledger": "verified", "reserved_posts": 0,
                    "accounted_usd_micros": 0, "budget_usd_micros": 3000000,
                    "credentials": "configured", "availability": "rejected", "http_status": 401})
                self.assertEqual(key.stat().st_mode & 0o777, 0o644)
                self.assertNotIn("fixture-only", err.getvalue())
                # Exercise a mixed prepare -> generated authorization command
                # through the real parser and selected native-control list.
                mixed = root / "mixed-output"
                self.assertEqual(c.main(["--prepare","--output",str(mixed),"--budget-usd","15",
                    "--models","beam","glm-5.3-flash","--cases","catalogue-documents-long",
                    "catalogue-code-repair-python-affine","--arms","omit=stable","before_history=handoff",
                    "--max-steps","16","--trajectory-max-steps","8"]),0)
                mixed_plan=c.offline.read_json(mixed/"plan.json")
                self.assertEqual(len(mixed_plan["jobs"]),8)
                self.assertEqual(mixed_plan["max_posts"],320)
                self.assertEqual(status.inspect(mixed)["stages"],dict.fromkeys(
                    status.STAGES+("multilingual-catalogue-code-repair-python-affine",),"passed"))
                mixed_command=make_card(mixed,527,sha256(mixed_plan),key)["commands"][0][2:]
                with patch.object(c,"preflight_availability",return_value={"available":False,
                        "reason":"model_not_found","http_status":200}) as get, \
                        patch.object(c.live,"execute_jobs") as posts, redirect_stderr(StringIO()):
                    self.assertEqual(c.cli(mixed_command),2)
                    self.assertEqual(get.call_count,2)
                    posts.assert_not_called()
                self.assertEqual(status.inspect(mixed)["reserved_posts"],0)
                diagnostic = status.inspect(output)
                self.assertEqual(diagnostic["reserved_posts"], 0)
                self.assertEqual(diagnostic["availability"]["availability-rejected.json"][0]["http_status"], 401)
                # If execution is interrupted after admission, the report must
                # refresh its ledger count instead of publishing the earlier 0.
                def fail_after_reservation(plan, output, checkout, env, binary, oracle, keys, ledger, gateway):
                    ledger.reserve(plan["jobs"][0]["id"], 1, "d" * 64)
                    raise c.offline.CampaignError("private fixture response")
                err = StringIO()
                with patch.object(c, "preflight_availability", return_value={
                    "available": True, "model_digest": "a" * 64,
                }), patch.object(c.live, "execute_jobs", side_effect=fail_after_reservation), redirect_stderr(err):
                    self.assertEqual(c.cli(command), 2)
                state = json.loads(next(line.split("=", 1)[1] for line in err.getvalue().splitlines()
                                       if line.startswith("OMNITEST_DIAGNOSTIC_V2=")))
                self.assertEqual(state["phase"], "execution")
                self.assertEqual(state["reserved_posts"], 1)
                self.assertGreater(state["accounted_usd_micros"], 0)
                self.assertEqual(state["budget_usd_micros"], 3000000)
                self.assertNotIn("private fixture response", err.getvalue())

    def test_old_output_status_is_read_only_without_inference(self):
        p = plan()
        with tempfile.TemporaryDirectory() as td:
            out = Path(td).resolve()
            with c.offline.campaign_lock(out):
                c.offline.atomic_json(out / "plan.json", p)
                auth = live.authorize(p, out, sha256(p))
                c.offline.atomic_json(out / "ledger-started.json", {"plan_sha256": sha256(p)})
                ledger = Ledger(out / "budget.sqlite3", p, auth)
                c.offline.atomic_json(out / "availability-rejected.json", {
                    row["id"]: {"available": False, "reason": "credentials_rejected",
                                "http_status": 401, "body": "NEVER-PUBLISH"}
                    for row in p["lanes"]})
                with self.assertRaises(BlockingIOError):
                    status.inspect(out)
            # Identical private bytes before/after; status does not open a
            # write-capable ledger, replay a job, or touch the key by default.
            before = {f.name: f.read_bytes() for f in out.iterdir() if f.is_file()}
            with patch.object(status, "load_credentials") as keys:
                observed = status.inspect(out)
            keys.assert_not_called()
            self.assertEqual(observed["ledger"], "verified")
            self.assertEqual(observed["reserved_posts"], 0)
            self.assertEqual(observed["authorization"], "matches")
            self.assertEqual(observed["availability"]["availability-rejected.json"][0]["http_status"], 401)
            self.assertNotIn("NEVER-PUBLISH", json.dumps(observed))
            self.assertEqual(before, {f.name: f.read_bytes() for f in out.iterdir() if f.is_file()})
            (out / "budget.sqlite3").unlink()
            self.assertEqual(status.inspect(out)["ledger"], "missing_or_unverified")
            self.assertIsNone(status.inspect(out)["reserved_posts"])
            self.assertFalse((out / "budget.sqlite3").exists())

    def test_live_without_preparation_never_loads_credentials(self):
        with tempfile.TemporaryDirectory() as td, patch.object(c.offline, "clean_revision", return_value="a"*40), \
                patch.object(c, "load_credentials") as keys, patch.object(c, "preflight_availability") as get:
            with self.assertRaises(c.offline.CampaignError):
                c.main(["--live", "--output", str(Path(td) / "new"), "--budget-usd", "3"])
            keys.assert_not_called()
            get.assert_not_called()


if __name__ == "__main__":
    unittest.main()

