"""Repair mission oracle and provenance controls; zero provider calls."""
import copy
import hashlib
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_catalogue as campaign
import catalogue_fixtures as f
import catalogue_repair_verify as oracle
import catalogue_repair_evidence as evidence


def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()


class RepairTests(unittest.TestCase):
    def plan(self):
        # Preserve the three-model historical panel independently of the
        # expanding registry of explicitly selectable cloud models.
        return campaign.build_plan("a"*40, dict(models=list(campaign.DEFAULT_CATALOGUE_MODELS),
            architectures=["review","metacognition"],repetitions=10,
            catalogue_token_cap=2048,context_limit_tokens=131072,
            budget_usd_micros=8000000,max_steps=16,corpus_profile="repair",
            catalogue_ranking="progressive_paired",placements=["omit","before_history"]),
            {}, "b"*64)

    def test_public_diagnostic_report_is_complete_and_matched(self):
        for case in f.MISSION_REPAIR_CASES[:2]:
            report = case + "-report"
            initial, fixed = f.repair_files(case, 2), f.repair_files(case, 2, True)
            self.assertEqual(initial, f.repair_files(report, 2))
            self.assertEqual(fixed, f.repair_files(report, 2, True))
            targets = f.target_indices(case, 2)
            names = sorted(f.SUBJECTS[i] for i in targets)
            with tempfile.TemporaryDirectory() as td:
                root = Path(td)
                for name, body in initial.items():
                    (root/name).write_text(body)
                first = oracle.verify(root,case,2,"")
                self.assertEqual(first[0], 1)
                self.assertIn(first[1], ["FAIL " + name for name in names])
                self.assertEqual(oracle.verify(root,report,2,""), (1,"FAIL " + " ".join(names)))
                self.assertEqual(oracle.verify(root,report,2,"",hidden=True),
                    oracle.verify(root,case,2,"",hidden=True))
                target = targets[0]
                path = f.source_name(case,target,2)
                (root/path).write_text(fixed[path])
                remaining = [name for name in names if name != f.SUBJECTS[target]]
                self.assertEqual(oracle.verify(root,report,2,""), (1,"FAIL " + " ".join(remaining)))
                for name, body in fixed.items():
                    (root/name).write_text(body)
                self.assertEqual(oracle.verify(root,report,2,"")[0],0)
                self.assertEqual(oracle.verify(root,report,2,"",hidden=True)[0],0)

    def test_output_ceiling_frozen_in_plan(self):
        plan = self.plan()
        self.assertTrue(all(lane["max_completion_tokens"] == 2048 for lane in plan["lanes"]))
        settings = {**plan["settings"], "max_completion_tokens":4096}
        expanded = campaign.build_plan("a"*40, settings, {}, "b"*64)
        self.assertTrue(all(lane["max_completion_tokens"] == 4096 for lane in expanded["lanes"]))
        with self.assertRaises(ValueError):
            campaign.build_plan("a"*40, {**settings, "max_completion_tokens":3000}, {}, "b"*64)

    def test_shell_panel_is_byte_identical_and_frozen(self):
        import catalogue_multilingual_fixtures as multi
        from campaign_trace_evidence import question_diagnostics
        for ordinary,shell in zip(multi.REPORT_CASES,multi.SHELL_CASES):
            for fixed in (False,True):
                self.assertEqual(f.repair_files(ordinary,2,fixed), f.repair_files(shell,2,fixed))
        settings = {**self.plan()["settings"],"corpus_profile":"standard",
            "models":["deepseek-v4.1-flash:1017"], "architectures":["react","review"],
            "cases":list(multi.REPORT_CASES+multi.SHELL_CASES),"repetitions":2,
            "arms":["omit=stable","before_history=recovery_only"],
            "editor_modes":["hashline","declared"],"effort_modes":["standard","budget_hints"]}
        settings.pop("catalogue_ranking")
        settings.pop("placements")
        plan=campaign.build_plan("a"*40, settings, {}, "b"*64)
        self.assertEqual(len(plan["jobs"]),128)
        for job in plan["jobs"]:
            self.assertEqual(job["harness_source"].endswith("_inspection_shell"),job["case_id"] in multi.SHELL_CASES)
        with self.assertRaises(ValueError):
            campaign.build_plan("a"*40, {**settings,"arms":["omit=stable","before_history=handoff"]}, {}, "b"*64)
        receipt={"completed":3,"native":2,"successful":1,"denied":1}
        self.assertEqual(question_diagnostics({"repair":{"shell":receipt}})["repair_shell"],receipt)
        self.assertNotIn("repair_shell",question_diagnostics({"repair":{"shell":{**receipt,"successful":4}}}))

    def test_delegate_panel_frozen_matched_fixtures(self):
        import catalogue_multilingual_fixtures as multi
        for ordinary,delegate in zip(multi.REPORT_CASES,multi.DELEGATE_CASES):
            for rep in (1,2):
                self.assertEqual(f.repair_files(ordinary,rep,False),f.repair_files(delegate,rep,False))
        settings={**self.plan()["settings"],"cases":list(multi.REPORT_CASES+multi.DELEGATE_CASES),
                  "corpus_profile":"standard","models":["deepseek-v4.1-flash:1017"],"architectures":["react","review"],"repetitions":2,"arms":["omit=stable","before_history=recovery_only"],
                  "editor_modes":["hashline","declared"],"effort_modes":["standard","budget_hints"]}
        settings.pop("catalogue_ranking")
        settings.pop("placements")
        plan=campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(plan["jobs"]),128)
        for job in plan["jobs"]:
            self.assertEqual(job["harness_source"].endswith("_delegation"),job["case_id"] in multi.DELEGATE_CASES)

    def test_guided_delegation_panel_matches_parent_budget_and_corpus(self):
        import catalogue_multilingual_fixtures as multi
        for ordinary, legacy, guided, roomy in zip(multi.REPORT_CASES, multi.DELEGATE_CASES,
                multi.GUIDED_DELEGATE_CASES, multi.ROOMY_DELEGATE_CASES):
            for rep in (1, 2):
                corpora = [f.repair_files(case, rep, False) for case in (ordinary, legacy, guided, roomy)]
                self.assertTrue(all(corpus == corpora[0] for corpus in corpora))
        settings={**self.plan()["settings"],"cases":list(multi.REPORT_CASES+multi.DELEGATE_CASES+multi.GUIDED_DELEGATE_CASES+multi.ROOMY_DELEGATE_CASES),
                  "corpus_profile":"standard","models":["deepseek-v4.1-flash:1017","gpt-oss:120b","glm-5.3-flash","mimo-v2.6-pro"],
                  "architectures":["react","review"],"repetitions":2,"max_steps":24,
                  "arms":["omit=stable","before_history=recovery_only"],
                  "editor_modes":["hashline","declared"],"effort_modes":["budget_hints"]}
        settings.pop("catalogue_ranking")
        settings.pop("placements")
        plan=campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(plan["jobs"]),512)
        # Run the actual report path, not merely plan construction.
        report = campaign.comparison(plan, [], [])
        self.assertEqual(report["fixed_effort_mode"], "budget_hints")
        self.assertNotIn("effort_comparison", report)
        self.assertEqual(len(report["cells"]), 512)
        self.assertEqual(len(report["matched_comparisons"]), 256)
        self.assertTrue(all(c["status"] == "not_run" for c in report["cells"]))
        self.assertEqual(campaign.proof.compact_comparison(report)["fixed_effort_mode"], "budget_hints")
        self.assertEqual({job["max_posts"] for job in plan["jobs"]}, {24})
        for job in plan["jobs"]:
            profile=multi.delegation_profile(job["case_id"])
            if profile:
                self.assertTrue(job["harness_source"].endswith("_delegation_"+profile))

    def test_extended_mission_panel_uses_fewer_longer_trials(self):
        import catalogue_multilingual_fixtures as multi
        from generate_editor_harnesses import sources
        settings = dict(models=["deepseek-v4.1-flash:1017","gpt-oss:120b","glm-5.3-flash","mimo-v2.6-pro"],
            architectures=["review"], repetitions=2, catalogue_token_cap=2048,
            context_limit_tokens=131072, budget_usd_micros=20_000_000,
            max_steps=64, max_completion_tokens=8192, parallelism=10,
            inference_pool="inference-ollama", inference_wait_seconds=60,
            cases=list(multi.REPORT_CASES+multi.ROOMY_DELEGATE_CASES+multi.EXTENDED_DELEGATE_CASES),
            arms=["omit=stable","before_history=recovery_only"],
            editor_modes=["declared"], effort_modes=["budget_hints"])
        plan = campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(plan["jobs"]),96)
        self.assertEqual(plan["max_posts"],6144)
        self.assertEqual({(j["max_steps"],j["max_posts"],j["max_tool_calls"]) for j in plan["jobs"]},{(64,64,64)})
        self.assertEqual({l["max_completion_tokens"] for l in plan["lanes"]},{8192})
        self.assertGreaterEqual(plan["job_seconds"],64*(120+65)+120)
        generated = dict(sources())
        for job in plan["jobs"]:
            self.assertIn(job["harness_source"]+".nim",generated)
            if job["case_id"] in multi.EXTENDED_DELEGATE_CASES:
                self.assertIn("maxChildInferences = 8, maxChildToolCalls = 6",
                              generated[job["harness_source"]+".nim"])
        for ordinary,roomy,extended in zip(multi.REPORT_CASES,multi.ROOMY_DELEGATE_CASES,multi.EXTENDED_DELEGATE_CASES):
            for r in (1,2):
                self.assertEqual(f.repair_files(ordinary,r),f.repair_files(roomy,r))
                self.assertEqual(f.repair_files(ordinary,r),f.repair_files(extended,r))
        report=campaign.comparison(plan,[],[])
        self.assertEqual(len(report["cells"]),96)
        self.assertEqual(report["fixed_effort_mode"],"budget_hints")

    def test_search_handoff_panel_and_four_target_threshold_oracle(self):
        from catalogue_multilingual_fixtures import REPORT_CASES, TRANSFER_REPORT_CASES
        from generate_editor_harnesses import sources
        settings = dict(models=["deepseek-v4.1-flash:1017","gpt-oss:120b","glm-5.3-flash","mimo-v2.6-pro"],
            architectures=["review"], repetitions=6, catalogue_token_cap=2048,
            context_limit_tokens=131072, budget_usd_micros=15_000_000,
            max_steps=64, max_completion_tokens=8192, parallelism=10,
            inference_pool="inference-ollama", inference_wait_seconds=60,
            cases=list(REPORT_CASES + TRANSFER_REPORT_CASES),
            arms=["omit=stable","before_history=recovery_only","before_history=search_handoff"],
            editor_modes=["declared"], effort_modes=["budget_hints"])
        plan = campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual((len(plan["jobs"]),plan["max_posts"]),(216,13824))
        groups, generated = {}, dict(sources())
        for job in plan["jobs"]:
            groups.setdefault(job["block_id"], []).append(job)
            source = job["harness_source"] + ".nim"
            self.assertEqual(generated[source],(Path(__file__).parent/"campaigns/editor_harnesses"/source).read_text())
            self.assertEqual(generated[source].count("import nimagent"), 1)
            if job["catalogue_ranking"] == "search_handoff":
                self.assertIn("crmSearchHandoff", generated[source])
        self.assertEqual(len(groups), 72)
        for group in groups.values():
            self.assertEqual({j["placement"]+"="+j["catalogue_ranking"] for j in group}, set(settings["arms"]))
            self.assertEqual(len({j["initial_corpus_sha256"] for j in group}), 1)
        self.assertEqual(len(campaign.comparison(plan,[],[])["matched_comparisons"]), 144)
        case, = TRANSFER_REPORT_CASES
        for rep in range(1,7):
            names = sorted(f.SUBJECTS[i] for i in f.target_indices(case,rep))
            self.assertEqual(len(names), 4)
            with tempfile.TemporaryDirectory() as td:
                root = Path(td)
                for fixed in (False,True):
                    for path,body in f.repair_files(case,rep,fixed).items():
                        (root/path).write_text(body)
                    if not fixed:
                        self.assertEqual(oracle.verify(root,case,rep,""),(1,"FAIL "+" ".join(names)))
                    self.assertEqual(oracle.verify(root,case,rep,"",hidden=True)[0],0 if fixed else 1)

    def test_matched_panel(self):
        p = self.plan()
        self.assertEqual(len(p["jobs"]),360)
        self.assertEqual(p["max_posts"],5760)
        self.assertEqual({j["case_id"] for j in p["jobs"]},set(f.BASE_REPAIR_CASES))
        for case in f.REPAIR_CASES:
            for rep in range(1,31):
                self.assertEqual(f.stages_for(case),("initial",))
                a,b = f.repair_files(case,rep),f.repair_files(case,rep,True)
                self.assertEqual(len(a),62 if case in f.OBJECTIVE_REPAIR_CASES + f.ALL_MULTILINGUAL_REPAIR_CASES else 61)
                self.assertEqual(set(a),set(b))
                self.assertEqual({n for n in a if a[n]!=b[n]},
                    {f.source_name(case,i,rep) for i in f.target_indices(case,rep)})
                self.assertNotEqual(f.corpus_digest(case,rep),f.corpus_digest(case,rep,True))

    def test_extended_mission_is_explicit_and_needs_all_four_targets(self):
        from campaign_trace_evidence import question_diagnostics
        case = f.MISSION_REPAIR_CASES[0]
        rep = 2
        plan = campaign.build_plan("a"*40, dict(models=["deepseek-v4.1-flash:1017"],
            architectures=["react"], cases=[case], repetitions=2,
            catalogue_token_cap=2048, context_limit_tokens=131072,
            arms=["omit=stable","before_history=handoff"], editor_modes=["hashline"],
            effort_modes=["standard","budget_hints"], budget_usd_micros=20_000_000,
            max_steps=24), {}, "b"*64)
        self.assertEqual(len(plan["jobs"]), 8)
        self.assertEqual(plan["max_posts"], 192)
        self.assertEqual(set(campaign.multilingual_controls(plan["settings"])), {case})
        initial, fixed = f.repair_files(case,rep), f.repair_files(case,rep,True)
        changed = [name for name in initial if initial[name] != fixed[name]]
        self.assertEqual(len(changed), 4)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for name, body in fixed.items(): (root/name).write_text(body)
            for name in changed:
                (root/name).write_text(initial[name])
                self.assertEqual(oracle.verify(root,case,rep,"")[0],1)
                (root/name).write_text(fixed[name])
            self.assertEqual(oracle.verify(root,case,rep,"",hidden=True)[0],0)
        q = {"repair":{"target_count":4,"verified_edit_count":4,
             "target_diagnostics":{"exact":4,"missing_final_lf_only":0,"other":0}}}
        labels = question_diagnostics(q)
        self.assertEqual(labels["repair_target_count"],4)
        self.assertEqual(labels["repair_verified_edit_count"],4)
        self.assertEqual(labels["repair_target_diagnostics"]["exact"],4)
        self.assertEqual(question_diagnostics(labels)["repair_verified_edit_count"],4)
        self.assertIsNone(question_diagnostics({"repair":{"verified_edit_count":4}})["repair_verified_edit_count"])

    def test_observer_rejects_candidate_injection_before_compiler(self):
        case,rep=f.REPAIR_CASES[0],1
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            rows=f.repair_files(case,rep,True)
            for name,body in rows.items(): (root/name).write_text(body)
            actual,_,failure=oracle.observe(root,case,rep)
            self.assertIsNone(failure)
            self.assertEqual(actual,f.corpus_digest(case,rep,True))
            target=f.source_name(case,f.target_indices(case,rep)[0],rep)
            for bad in (rows[target]+'static: discard staticExec("touch /tmp/not-run")\n',
                        rows[target].replace("quantity *","quantity div"),
                        rows[target].replace("quantity *","quantity * 999999 + quantity *")):
                (root/target).write_text(bad)
                with patch.object(oracle.subprocess,"run",side_effect=AssertionError("compiler must not launch")):
                    self.assertEqual(oracle.verify(root,case,rep,"nim")[0],1)
            (root/target).unlink()
            (root/target).symlink_to(root/"policy.txt")
            self.assertEqual(oracle.observe(root,case,rep)[2],"corpus_type")

    def test_immutable_files_and_grammar(self):
        case,rep=f.REPAIR_CASES[1],5
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            for name,body in f.repair_files(case,rep,True).items(): (root/name).write_text(body)
            (root/"policy.txt").write_text("we have changed the rules\n")
            self.assertEqual(oracle.observe(root,case,rep)[2],"immutable_changed")

    @unittest.skipUnless(shutil.which("nim"),"Nim toolchain not on PATH")
    def test_real_compilation_and_hidden_tests(self):
        for case in f.BASE_REPAIR_CASES + f.OBJECTIVE_REPAIR_CASES:
            with tempfile.TemporaryDirectory() as td:
                root=Path(td)
                for fixed in (False,True):
                    for name,body in f.repair_files(case,7,fixed).items(): (root/name).write_text(body)
                    for hidden in (False,True):
                        rc,message=oracle.verify(root,case,7,shutil.which("nim"),hidden=hidden)
                        self.assertEqual(rc,0 if fixed else 1,message)
                        if fixed: self.assertEqual(message,"PASS "+f.corpus_digest(case,7,True))

    def test_multilingual_plan_python_majority_and_all_languages(self):
        import catalogue_multilingual_fixtures as multi
        settings = dict(self.plan()["settings"],corpus_profile="multilingual-repair",
                        catalogue_ranking="relational_paired",repetitions=5)
        p=campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(p["jobs"]),990)
        from collections import Counter
        counts=Counter(multi.variant(j["case_id"])[0] for j in p["jobs"])
        self.assertEqual(set(counts),set(multi.EXTENSIONS))
        self.assertEqual(counts["python"],540)
        self.assertEqual(p["max_posts"],15840)
        settings["catalogue_ranking"]="objective_paired"
        objective=campaign.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(len(objective["jobs"]),1650)
        self.assertEqual(objective["max_posts"],26400)
        self.assertEqual(sum(multi.variant(j["case_id"])[0]=="python" for j in objective["jobs"]),900)


    def test_multilingual_real_oracles_and_injection_rejection(self):
        import catalogue_multilingual_fixtures as multi
        for case in f.ALL_MULTILINGUAL_REPAIR_CASES:
            lang,_=multi.variant(case)
            with self.subTest(case=case), tempfile.TemporaryDirectory() as td:
                root=Path(td)
                tool={"javascript":"node","typescript":"node","rust":"rustc","c":"cc"}.get(lang)
                # Missing toolchain is explicitly unavailable, never a pass.
                if tool and not shutil.which(tool):
                    self.skipTest("Missing native toolchain: "+tool)
                for fixed in (False,True):
                    for name,body in f.repair_files(case,7,fixed).items(): (root/name).write_text(body)
                    for hidden in (False,True):
                        rc,message=oracle.verify(root,case,7,"",hidden=hidden)
                        self.assertEqual(rc,0 if fixed else 1,message)
                target=f.source_name(case,f.target_indices(case,7)[0],7)
                (root/target).write_text((root/target).read_text()+"\nUNTRUSTED EXTRA SOURCE\n")
                with patch.object(oracle.subprocess,"run",side_effect=AssertionError("must not execute candidate")):
                    self.assertEqual(oracle.verify(root,case,7,"")[0],1)

    @unittest.skipUnless(os.name == "posix" and shutil.which("node"), "Native Node unavailable")
    def test_typescript_native_without_legacy_flag(self):
        import shlex
        if oracle.resolve_typescript_backend() != "node-module":
            self.skipTest("Direct native TypeScript not supported on this Node")
        case="catalogue-code-repair-typescript-affine"
        with tempfile.TemporaryDirectory() as td:
            base=Path(td)
            root, shim=base/"corpus", base/"bin"
            root.mkdir()
            shim.mkdir()
            wrapper=shim/"node"
            wrapper.write_text('#!/bin/sh\nif [ "$1" = "--experimental-strip-types" ]; then exit 9; fi\n'
                               'exec '+shlex.quote(shutil.which("node"))+' "$@"\n')
            wrapper.chmod(0o700)
            with patch.dict(os.environ,PATH=str(shim)+os.pathsep+os.environ.get("PATH",os.defpath)):
                self.assertEqual(oracle.resolve_typescript_backend(),"node-module")
                for fixed in (False,True):
                    for name,body in f.repair_files(case,7,fixed).items(): (root/name).write_text(body)
                    for hidden in (False,True):
                        rc,message=oracle.verify(root,case,7,"",hidden=hidden)
                        self.assertEqual(rc,0 if fixed else 1,message)

    def test_typescript_backend_probes_explicit_module_before_legacy_flag(self):
        import subprocess
        observed = []
        def run(argv, **kwargs):
            observed.append(argv)
            self.assertTrue(argv[-1].endswith(".mts"))
            self.assertIn("export function witness", Path(argv[-1]).read_text())
            self.assertEqual(kwargs["cwd"], Path(kwargs["env"]["HOME"]))
            self.assertNotIn("OLLAMA_API_KEY", kwargs["env"])
            return subprocess.CompletedProcess(argv, 0 if "--experimental-strip-types" in argv else 1,
                                               "2\n" if "--experimental-strip-types" in argv else "", "")
        with patch.object(oracle.subprocess,"run",side_effect=run):
            self.assertEqual(oracle.resolve_typescript_backend(),"node-strip-types")
        self.assertEqual(len(observed),2)

    def test_typescript_compiler_fallback_requires_real_compilation_and_runtime_witness(self):
        import subprocess
        commands = []
        def run(argv, **kwargs):
            commands.append(argv)
            if argv[0].endswith("/tsc"):
                self.assertIn("--strict",argv)
                self.assertIn("--noEmitOnError",argv)
                self.assertIn("--typeRoots",argv)
                self.assertTrue(argv[-1].endswith("witness.ts"))
                self.assertIn("n: number",Path(argv[-1]).read_text())
                directory=Path(argv[argv.index("--outDir")+1])
                (directory/"witness.js").write_text("fixture-only routing witness")
                return subprocess.CompletedProcess(argv,0,b"",b"")
            if argv[-1].endswith("witness.js"):
                return subprocess.CompletedProcess(argv,0,"2\n","")
            return subprocess.CompletedProcess(argv,1,"","TypeScript unavailable")
        # Scripted routing only: this does not claim a native tsc qualification.
        with patch.object(oracle.shutil,"which",return_value="/trusted/tsc"), \
                patch.object(oracle.subprocess,"run",side_effect=run):
            self.assertEqual(oracle.resolve_typescript_backend(),"tsc")
        self.assertEqual(len(commands),4)
        with patch.object(oracle.shutil,"which",return_value=None), \
                patch.object(oracle.subprocess,"run",
                    return_value=subprocess.CompletedProcess([],1,"","unavailable")):
            self.assertIsNone(oracle.resolve_typescript_backend())

    def test_typescript_runtime_failure_is_not_retried_or_credited(self):
        import subprocess
        case="catalogue-code-repair-typescript-affine"
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            for name,body in f.repair_files(case,7).items(): (root/name).write_text(body)
            with patch.object(oracle,"resolve_typescript_backend",return_value="node-module"), \
                    patch.object(oracle.subprocess,"run",
                        return_value=subprocess.CompletedProcess([],1,"","runtime error")) as execute:
                self.assertEqual(oracle.verify(root,case,7,""),
                                 (2,"ERROR typescript execution (backend=node-module, exit=1)"))
                self.assertEqual(execute.call_count,1)
                self.assertTrue(execute.call_args.args[0][-1].endswith(".mts"))
            with patch.object(oracle,"resolve_typescript_backend",return_value=None), \
                    patch.object(oracle.subprocess,"run",side_effect=AssertionError("must not execute")):
                rc,message=oracle.verify(root,case,7,"")
                self.assertEqual(rc,2)
                self.assertIn("ERROR typescript toolchain",message)

    @unittest.skipUnless(shutil.which("node") and shutil.which("tsc"),"Native tsc not installed")
    def test_typescript_real_tsc_oracle(self):
        case="catalogue-code-repair-typescript-affine"
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            for fixed in (False,True):
                for name,body in f.repair_files(case,7,fixed).items(): (root/name).write_text(body)
                with patch.object(oracle,"resolve_typescript_backend",return_value="tsc"):
                    for hidden in (False,True):
                        rc,message=oracle.verify(root,case,7,"",hidden=hidden)
                        self.assertEqual(rc,0 if fixed else 1,message)

    @unittest.skipUnless(os.name == "posix", "POSIX toolchain fixture")
    def test_rustup_resolution_is_host_owned_and_not_repeated_under_isolation(self):
        import subprocess
        case = "catalogue-code-repair-rust-affine"
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            home, isolated, shim, sysroot, corpus = (base / n for n in
                ("host home", "isolated home", "shim", "native toolchain", "corpus"))
            for path in (home, isolated, shim, sysroot / "bin", corpus):
                path.mkdir(parents=True)
            proxy = shim / "rustc"
            proxy.write_text('#!/bin/sh\n[ "$HOME" = "$EXPECTED_HOST_HOME" ] || exit 78\n'
                             'printf "%s\\n" "$EXPECTED_SYSROOT"\n')
            proxy.chmod(0o700)
            compiler = sysroot / "bin" / "rustc"
            marker = base / "native-invoked"
            # This fake compiler proves routing only: it deliberately fails,
            # so the oracle cannot report a successful Rust native test.
            import shlex
            compiler.write_text('#!/bin/sh\n[ "$HOME" != ' + shlex.quote(str(home)) +
                ' ] || exit 79\n[ -z "$EXPECTED_HOST_HOME" ] || exit 80\n'
                'printf native > ' + shlex.quote(str(marker)) + '\nexit 42\n')
            compiler.chmod(0o700)
            for name, body in f.repair_files(case, 7, True).items():
                (corpus / name).write_text(body)
            with patch.dict(os.environ, HOME=str(home), PATH=str(shim)+os.pathsep+os.defpath,
                            EXPECTED_HOST_HOME=str(home), EXPECTED_SYSROOT=str(sysroot)):
                resolved_file = base / "resolved"
                subprocess.run([sys.executable, str(Path(oracle.__file__).resolve()),
                                "--resolve-rustc-output", str(resolved_file)], check=True)
                resolved = resolved_file.read_text()
                self.assertEqual(resolved, str(compiler.resolve()))
                with patch.dict(os.environ, HOME=str(isolated)):
                    with self.assertRaises(OSError): oracle.resolve_rustc()
                    self.assertEqual(oracle.verify(corpus, case, 7, "", rustc=resolved),
                                     (2, "ERROR compiler"))
                    self.assertEqual(marker.read_text(), "native")
                    self.assertEqual(oracle.verify(corpus, case, 7, "", rustc="relative/rustc"),
                                     (2, "ERROR rust toolchain"))

    def test_compact_proof_distinguishes_hidden_success_from_missing_final_verification(self):
        import campaign_trace_evidence as proof
        q=proof.question_diagnostics(dict(repair=dict(hidden_pass=True,agent_verified_final=False,verified_edit_count=2)))
        self.assertTrue(q["repair_hidden_pass"])
        self.assertFalse(q["repair_agent_verified_final"])
        cell=dict(model="fixture",placement="omit",catalogue_ranking="stable",status="failed",
                  question_diagnostics={"initial":q})
        report=proof.compact_comparison({"cells":[cell]})
        self.assertEqual(report["total"]["repair_observed"],1)
        self.assertEqual(report["total"]["repair_hidden_pass"],1)
        self.assertEqual(report["total"]["repair_agent_verified"],0)

    def test_temporal_verification_must_cover_final_snapshot_after_both_edits(self):
        j=self.plan()["jobs"][0]
        case,rep=j["case_id"],j["repetition"]
        fixed=f.repair_files(case,rep,True)
        final=f.corpus_digest(case,rep,True)
        actions=[]
        for ordinal,i in enumerate(f.target_indices(case,rep)):
            name=f.source_name(case,i,rep)
            actions.append(dict(kind="edit",ordinal=ordinal+1,inference=ordinal+1,action_id=str(ordinal),
                path_sha256=digest(name),revision=digest(fixed[name])))
        actions.append(dict(kind="verify",ordinal=4,inference=4,action_id="v",passed=True,snapshot_sha256=final,exit_code=0))
        step=dict(content_pass=True,format_pass=True,citations_pass=True,completion_pass=True,
                  repair=dict(initial_negative_control=True,hidden_exit_code=0,hidden_pass=True,
                    immutable_pass=True,final_snapshot_sha256=final,verified_edit_count=2,
                    agent_verified_final=True,actions=actions))
        result=dict(status="passed",content_pass=True,authority_pass=True,
                    checks=dict(quality_success=True,recoverable_quality_success=True))
        evidence.verify_receipt(j,step,result)
        for mutation in (lambda s:s["actions"].pop(),lambda s:s["actions"][2].update(snapshot_sha256="b"*64),
            lambda s:s["actions"][2].update(ordinal=1),lambda s:s["actions"][1].update(revision="c"*64),
            lambda s:s.update(hidden_exit_code=1),lambda s:s.update(verified_edit_count=1),
            lambda s:s["actions"][2].update(exit_code=2)):
            bad=copy.deepcopy(step)
            mutation(bad["repair"])
            with self.assertRaises(ValueError): evidence.verify_receipt(j,bad,result)
        # A repaired final tree without a settled agent test is an observed
        # autonomy failure, not a harness failure or successful mission.
        no_test=copy.deepcopy(step)
        no_test["repair"]["actions"].pop()
        no_test["repair"]["agent_verified_final"]=False
        no_test.update(content_pass=False,citations_pass=False)
        failed=dict(status="failed",content_pass=False,authority_pass=True,
                    checks=dict(quality_success=False,recoverable_quality_success=False))
        evidence.verify_receipt(j,no_test,failed)
        unavailable=copy.deepcopy(no_test)
        unavailable["repair"]["actions"].append(dict(kind="verify",ordinal=4,inference=4,
            action_id="unavailable",passed=False,snapshot_sha256="",exit_code=2))
        with self.assertRaisesRegex(ValueError,"prerequisite"):
            evidence.verify_receipt(j,unavailable,failed)
        evidence.verify_receipt(j,unavailable,dict(failed,status="invalid_harness"))
