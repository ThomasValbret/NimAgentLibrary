"""Offline publication and learner controls with malicious payload sentinels."""
import gzip
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts/qa"))
import campaign_catalogue as c
import campaign_trace_evidence as proof
import context_policy_learning as learn
from campaign_plan import sha256
from campaign import file_hash

class ProofTests(unittest.TestCase):
    def test_child_projection_separate_and_private(self):
        child = {"stage":"initial-child-1","parent_stage":"initial","status":"rsCompleted",
                 "control":"dcStoppedConfirmed","authority":True,"reserved_posts":2,
                 "inferences":1,"trace_available":True,"prompt":"PRIVATE"}
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/"child.zip"
            with zipfile.ZipFile(path,"w") as archive:
                archive.writestr("private/initial-child-1-journal.json",json.dumps([
                    {"kind":"jekInferenceStarted","timestampMs":1,"actionId":"PRIVATE",
                     "attributes":{"prompt":"PRIVATE"}}]))
            with zipfile.ZipFile(path) as archive:
                rows=proof.delegated_projection({"delegated_children":[child]},archive,{})
            self.assertTrue(rows[0]["trace_available"])
            self.assertEqual(rows[0]["events"][0]["kind"],"jekInferenceStarted")
            self.assertNotIn("PRIVATE",json.dumps(rows))
        self.assertFalse(proof.delegated_projection({"delegated_children":[child]},None,{})[0]["trace_available"])

    def test_harness_graph_validates_hashes_snapshots_and_privacy(self):
        from harness_graph_evidence import validate_graph, observations, verified_primary
        from copy import deepcopy
        graph = {"schema":"nimagent.harness-graph/1","scope":"observed_bindings_opaque_internals",
                 "nodes":[{"id":"agent","kind":"agent","count":1},{"id":"context","kind":"context","count":1}],
                 "edges":[{"from":"agent","to":"context","relation":"uses","count":1}],
                 "settings":{"execution":"emReAct","runtime":"rtOneShot","editor_contract":"none",
                     "normalization":True,"normalization_level":"nlEnvelope","parallel_tools":False,
                     "security":True,"verified_effects":False,"effort_components":[],"cognitive_methods":[],
                     "read_only_tools":0,"verified_tools":0,"opaque_tools":0}}
        changed=deepcopy(graph)
        changed["settings"]["parallel_tools"]=True
        config={"model":"react","harness_graph":graph}
        result={"effective_configuration":config,"configured_before":[config],
                "configured_after":[{"model":"react","harness_graph":changed}]}
        p=c.build_plan("a"*40,dict(models=["gemma4:31b"],repetitions=1,
            catalogue_token_cap=2048,budget_usd_micros=1000000),{},"b"*64)
        desc,fingerprint=proof.effective_config(result,p["jobs"][0],p)
        self.assertEqual(desc["structure_sha256"],sha256(graph))
        self.assertEqual(fingerprint,sha256(desc))
        evidence=observations(result,sha256)
        self.assertEqual(evidence["configured_before"],[sha256(graph)])
        self.assertEqual(evidence["configured_after"],[sha256(changed)])
        self.assertEqual(set(evidence["graphs"]),{sha256(graph),sha256(changed)})
        row={"harness_descriptor":desc,"harness_fingerprint":fingerprint,"harness_structure":evidence}
        self.assertEqual(verified_primary(row,sha256),graph)
        corrupted=deepcopy(row)
        corrupted["harness_structure"]["graphs"][sha256(graph)]["settings"]["security"]=False
        with self.assertRaises(ValueError):verified_primary(corrupted,sha256)
        self.assertIsNone(observations({"effective_configuration":{"model":"react"}},sha256))
        for bad in (dict(graph,secret="PRIVATE"),dict(graph,nodes=[{"id":"PRIVATE","kind":"agent","count":1}]),
                    dict(graph,settings=dict(graph["settings"],editor_contract="PRIVATE"))):
            with self.assertRaises(ValueError):validate_graph(bad)

    def test_typed_diagnostics(self):
        event = {"kind":"jekPolicyDecision","attributes":{"policy":"nimagent/metacognition/1",
            "reason":"authority_denied","code":"cognitive_authority_denied","consecutive":1,
            "suspend":True,"contractTurns":4,"hint":"PRIVATE_SENTINEL"}}
        safe = proof.safe_event(event,0,None,{}, {})
        self.assertEqual(safe["policy_reason"],"authority_denied")
        self.assertEqual(safe["policy_code"],"cognitive_authority_denied")
        self.assertTrue(safe["suspend"])
        self.assertEqual(safe["consecutive"],1)
        self.assertEqual(safe["contract_turns"],4)
        event["attributes"].update(reason="PRIVATE_SENTINEL",code="PRIVATE_SENTINEL",consecutive=999,contractTurns=999)
        safe = proof.safe_event(event,0,None,{}, {})
        self.assertIsNone(safe["policy_reason"])
        self.assertIsNone(safe["policy_code"])
        self.assertIsNone(safe["consecutive"])
        self.assertIsNone(safe["contract_turns"])
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        q = proof.question_diagnostics({"run_status":"rsSuspended","run_code":"cognitive_authority_denied",
            "normalization_status":"run_incomplete","format_pass":False,"normalized_format_pass":False})
        self.assertEqual(q["run_status"],"rsSuspended")
        self.assertFalse(q["format_pass"])
        self.assertIsNone(q["content_pass"])
        self.assertIsNone(proof.question_diagnostics({"run_code":"PRIVATE_SENTINEL"})["run_code"])

    def test_actual_effort_finalization_wire_value_and_reason(self):
        for wire,expected in (("budget_report","budget_report"),("answer","answer"),
                              ("none","none"),("cfmReport","budget_report"),("PRIVATE_SENTINEL",None),({},None)):
            e={"kind":"jekPolicyDecision","attributes":{"policy":"nimagent/finalization/1",
                "mode":wire,"reason":"step_limit","toolsWithheld":True}}
            safe=proof.safe_event(e,0,None,{}, {})
            self.assertEqual(safe["finalization_mode"],expected)
            self.assertEqual(safe["policy_reason"],"step_limit")
            self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        e={"kind":"jekPolicyDecision","attributes":{"policy":"nimagent/effort/1",
            "reason":"authority_denied","suspend":True,"reportNext":False}}
        safe=proof.safe_event(e,0,None,{}, {})
        self.assertEqual(safe["policy_reason"],"authority_denied")
        self.assertTrue(safe["suspend"])
        self.assertFalse(safe["reportNext"])

    def test_objective_exposure_separates_editor_and_effort(self):
        d=dict(model="fixture",case="repair",architecture="react",placement="before_history",
               harness_descriptor=dict(catalogue_ranking="handoff",editor_mode="hashline",effort_mode="standard"),
               context_manifests=[dict(catalogue_tokens=100,catalogue_rows=[
                   dict(forecast_features=dict(cycle_stage="after_read",objective_origin="read"))])])
        groups={}
        proof.count_objective_projection(d,groups)
        d["harness_descriptor"]["effort_mode"]="read_guidance"
        proof.count_objective_projection(d,groups)
        d["harness_descriptor"]["editor_mode"]="declared"
        proof.count_objective_projection(d,groups)
        self.assertEqual(len(groups),3)
        self.assertEqual({k[-2:] for k in groups},{("hashline","standard"),("hashline","read_guidance"),("declared","read_guidance")})

    def test_verifier_process_diagnostics_are_closed_and_legacy_optional(self):
        self.assertEqual(proof.verification_process_evidence(dict(kind="verify",exit_code=2,
            command_status="failed",stdout="PRIVATE_SENTINEL")),dict(exit_code=2,command_status="failed"))
        self.assertEqual(proof.verification_process_evidence(dict(kind="verify")),{})
        self.assertEqual(proof.verification_process_evidence(dict(kind="verify",exit_code=True,
            command_status="PRIVATE_SENTINEL")),{})
        self.assertEqual(proof.verification_process_evidence(dict(kind="read",exit_code=0)),{})

    def test_denial_stage_is_typed_and_optional(self):
        event = {"kind":"jekToolDenied","attributes":{"diagnosticCode":"permission_denied",
            "denialStage":"technical_validator","errorKind":"ekSecurity","reason":"PRIVATE_SENTINEL"}}
        safe = proof.safe_event(event,0,None,{}, {})
        self.assertEqual(safe["denial_stage"],"technical_validator")
        self.assertEqual(safe["reason"],"permission_denied")
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        event["attributes"]["denialStage"] = "PRIVATE_SENTINEL"
        self.assertIsNone(proof.safe_event(event,0,None,{}, {})["denial_stage"])
        del event["attributes"]["denialStage"]
        self.assertIsNone(proof.safe_event(event,0,None,{}, {})["denial_stage"])

    def test_argument_contract_proof_never_publishes_values(self):
        event = {"kind":"jekToolDenied","attributes":{"diagnosticCode":"invalid_arguments",
            "denialStage":"argument_contract","contractCategories":["type","PRIVATE_SENTINEL","range","path_representation","type",42,{}],
            "repairHint":"PRIVATE_SENTINEL","arguments":"PRIVATE_SENTINEL"}}
        safe = proof.safe_event(event,0,None,{}, {})
        self.assertEqual(safe["contract_categories"],["path_representation","range","type"])
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        event = {"kind":"jekPolicyDecision","attributes":{"stage":"normalization",
            "rule":"arguments.canonical_integer","status":"validated","inputSha256":"PRIVATE_SENTINEL"}}
        safe = proof.safe_event(event,0,None,{}, {})
        self.assertEqual(safe["normalization_rule"],"arguments.canonical_integer")
        self.assertEqual(safe["normalization_status"],"validated")
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        event["attributes"]["rule"] = "PRIVATE_SENTINEL"
        self.assertNotIn("normalization_rule",proof.safe_event(event,0,None,{}, {}))

    def test_cycle_stage_is_typed_and_never_reconstructed_for_legacy_rows(self):
        raw = dict(kind="code",phase="after_read",mode="cycle",overlap=1,
            query_terms=2,baseline_rank=2,cycle_stage="after_edit")
        self.assertEqual(proof.forecast_features(raw,"code")["cycle_stage"],"after_edit")
        raw["cycle_stage"] = "PRIVATE_SENTINEL"
        self.assertNotIn("cycle_stage",proof.forecast_features(raw,"code"))
        raw.update(mode="progressive",cycle_stage="after_edit")
        self.assertNotIn("cycle_stage",proof.forecast_features(raw,"code"))

    def test_cycle_diagnostics_count_manifests_not_rows_and_keep_missing_stage_unknown(self):
        def row(stage):
            return dict(forecast_features=dict(cycle_stage=stage))
        d = dict(model="fixture",case="repair",architecture="review",placement="before_history",
            harness_descriptor=dict(catalogue_ranking="cycle"),context_manifests=[
                dict(catalogue_rows=[row("after_edit"),row("after_edit")],catalogue_tokens=100),
                dict(catalogue_rows=[row("after_edit")],catalogue_tokens=70),
                dict(catalogue_rows=[row("PRIVATE_SENTINEL")],catalogue_tokens=None),
                dict(catalogue_rows=[row("after_edit"),row("after_read")],catalogue_tokens=80)])
        groups = {}
        proof.count_cycle_projection(d,groups)
        key = ("fixture","repair","review","before_history")
        self.assertEqual(groups[key+("after_edit",)],dict(manifests=2,rows=3,catalogue_tokens=170,token_observations=2))
        self.assertEqual(groups[key+("unobserved",)],dict(manifests=2,rows=3,catalogue_tokens=80,token_observations=1))
        d["harness_descriptor"]["catalogue_ranking"] = "progressive"
        proof.count_cycle_projection(d,groups)
        self.assertEqual(groups[key+("after_edit",)]["manifests"],2)

    def test_denial_counts_distinguish_repairable_locator_and_authority(self):
        def event(error,stage,categories=None):
            return dict(kind="jekToolDenied",error_kind=error,denial_stage=stage,
                        contract_categories=categories)
        row = dict(model="fixture",case="repair",architecture="review",placement="omit",
            harness_descriptor=dict(catalogue_ranking="stable"),stages=[
                dict(events=[event("ekValidation","argument_contract",["path_representation"]),
                             event("ekSecurity","technical_validator"),
                             event("ekValidation","argument_contract",["type"])]),
                dict(events=[event("ekSecurity","argument_authorizer")]),
                dict(attempted=True)])
        groups = {}
        proof.count_denial_diagnostics(row,groups)
        self.assertEqual(next(iter(groups.values())),dict(trials=1,observed_stages=2,
            locator_contract_denials=1,first_locator_contract_denials=1,security_denials=2,
            first_security_denials=1,other_contract_denials=1))

    def test_objective_projection_is_closed_vocabulary_and_bounded(self):
        raw = dict(kind="code",phase="after_read",mode="objective_adaptive",overlap=1,
            query_terms=2,baseline_rank=2,cycle_stage="after_edit",
            objective_origin="read",objective_terms=2,objective_overlap=1,
            objective_focused=True,resource_kind="verification",query="PRIVATE_SENTINEL")
        clean = proof.forecast_features(raw,"code")
        self.assertEqual(clean["objective_overlap"],1)
        self.assertEqual(clean["objective_origin"],"read")
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(clean))
        d = dict(model="fixture",case="repair",architecture="review",placement="before_history",
            harness_descriptor=dict(catalogue_ranking="objective_adaptive"),context_manifests=[
                dict(catalogue_rows=[dict(forecast_features=clean),dict(forecast_features=clean)],
                     catalogue_tokens=100)])
        groups = {}
        proof.count_objective_projection(d,groups)
        stats = next(iter(groups.values()))
        self.assertEqual((stats["manifests"],stats["focused_rows"],stats["verification_rows"]),(1,2,2))
        raw["objective_origin"] = "PRIVATE_SENTINEL"
        self.assertNotIn("objective_origin",proof.forecast_features(raw,"code"))
        raw.update(objective_origin="search",objective_overlap=3)
        self.assertNotIn("objective_origin",proof.forecast_features(raw,"code"))

    def test_relational_projection_only_exports_bounded_counts(self):
        raw = dict(kind="code",phase="after_read",mode="relational",overlap=1,
            query_terms=2,baseline_rank=2,cycle_stage="after_edit",
            mission_terms=2,mission_overlap=1,search_rank=0,recently_read=False,
            objective_origin="read",objective_terms=2,objective_overlap=1,
            objective_focused=True,resource_kind="verification",signature_relations=2,
            verification_relations=1,signature="PRIVATE_SENTINEL")
        clean = proof.forecast_features(raw,"code")
        self.assertEqual((clean["signature_relations"],clean["verification_relations"]),(2,1))
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(clean))
        declaration = proof.declaration_features(dict(baseline_rank=1,overlap=1,mission_overlap=1,
            signature_relations=1,verification_relations=2),clean)
        self.assertEqual(declaration["signature_relations"],1)
        self.assertNotIn("verification_relations",declaration)
        groups = {}
        proof.count_objective_projection(dict(model="fixture",case="repair",architecture="review",
            placement="before_history",harness_descriptor=dict(catalogue_ranking="relational"),
            context_manifests=[dict(catalogue_rows=[dict(forecast_features=clean)])]),groups)
        stats = next(iter(groups.values()))
        self.assertEqual(stats["verification_relations_positive_rows"],1)
        for bad in (5,-1,True,"1"):
            self.assertNotIn("signature_relations",proof.forecast_features(dict(raw,signature_relations=bad),"code"))
        self.assertNotIn("verification_relations",proof.forecast_features(dict(raw,resource_kind="source"),"code"))

    def test_coverage_projection_exports_counts_not_term_masks(self):
        raw = dict(kind="document",phase="after_read",mode="coverage",overlap=2,
            query_terms=4,baseline_rank=2,cycle_stage="after_edit",mission_terms=5,
            mission_overlap=2,search_rank=0,recently_read=False,
            objective_origin="search",objective_terms=3,objective_overlap=1,
            objective_focused=False,resource_kind="source",coverage_mission_terms=5,
            coverage_objective_terms=2,mission_mask="PRIVATE_SENTINEL",terms=["PRIVATE_SENTINEL"])
        clean = proof.forecast_features(raw,"document")
        self.assertEqual((clean["coverage_mission_terms"],clean["coverage_objective_terms"]),(5,2))
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(clean))
        groups = {}
        proof.count_objective_projection(dict(model="fixture",case="doc",architecture="review",
            placement="before_history",harness_descriptor=dict(catalogue_ranking="coverage"),
            context_manifests=[dict(catalogue_rows=[dict(forecast_features=clean)])]),groups)
        stats = next(iter(groups.values()))
        self.assertEqual(stats["coverage_mission_terms_observed_rows"],1)
        self.assertEqual(stats["coverage_mission_terms_sum"],5)
        for bad in (6,-1,True,"1"):
            self.assertNotIn("coverage_mission_terms",proof.forecast_features(
                dict(raw,coverage_mission_terms=bad),"document"))
        self.assertNotIn("coverage_mission_terms",proof.forecast_features(
            dict(raw,mode="objective_adaptive"),"document"))

    def test_handoff_projection_keeps_objective_evidence_only(self):
        raw = dict(kind="code", phase="after_read", mode="handoff", overlap=1,
            query_terms=2, baseline_rank=3, cycle_stage="after_read",
            objective_origin="read", objective_terms=2, objective_overlap=1,
            objective_focused=True, resource_kind="source",
            coverage_objective_terms=2, signature_relations=1, terms=["PRIVATE_SENTINEL"])
        clean = proof.forecast_features(raw, "code")
        self.assertEqual(clean["mode"], "handoff")
        self.assertEqual(clean["cycle_stage"], "after_read")
        self.assertTrue(clean["objective_focused"])
        self.assertNotIn("coverage_objective_terms", clean)
        self.assertNotIn("signature_relations", clean)
        self.assertNotIn("PRIVATE_SENTINEL", json.dumps(clean))
        groups = {}
        proof.count_objective_projection(dict(model="fixture",case="repair",architecture="review",
            placement="before_history",harness_descriptor=dict(catalogue_ranking="handoff"),
            context_manifests=[dict(catalogue_rows=[dict(forecast_features=clean)])]),groups)
        self.assertEqual(next(iter(groups.values()))["focused_rows"],1)

    def test_repair_trajectory_compares_target_only_with_verified_initial_rows(self):
        row = dict(model="fixture",case="repair",architecture="review",placement="before_history",
            harness_descriptor=dict(catalogue_ranking="search_gated"),
            context_manifests=[dict(stage="initial",layout_status="admitted",
                catalogue_rows=[dict(path=1),dict(path=2)])],
            stages=[dict(stage="initial",first_target_rank=2,first_catalogue_rows=2,
                labels=dict(repair_hidden_pass=True,strict_exact=False,repair_agent_verified_final=False),
                events=[dict(kind="jekToolRequested",tool="workRead"),
                        dict(kind="jekToolCompleted",tool_result_observation="failed")],
                repair_actions=[dict(kind="read",path=1,revision=1,start_line=1,end_line=2),
                    dict(kind="read",path=1,revision=1,start_line=1,end_line=2),
                    dict(kind="read",path=2,revision=1,start_line=1,end_line=2),
                    dict(kind="edit",path=2)])])
        groups = {}
        proof.count_repair_trajectory(row,groups)
        stats = next(iter(groups.values()))
        self.assertEqual(stats["first_tool_workRead"],1)
        self.assertEqual(stats["exact_repeated_reads"],1)
        self.assertEqual(stats["first_read_target"],0)
        self.assertEqual(stats["target_read_any"],1)
        self.assertEqual(stats["first_edit_target"],1)
        self.assertEqual(stats["logical_failures"],1)
        row["context_manifests"][0]["layout_status"] = "stage_suppressed"
        groups = {}
        proof.count_repair_trajectory(row,groups)
        self.assertNotIn("initial_target_observed",next(iter(groups.values())))
        row["stages"][0].pop("events")
        groups = {}
        proof.count_repair_trajectory(row,groups)
        self.assertNotIn("trace_observed",next(iter(groups.values())))

    def test_final_verification_then_tools_is_joined_not_inferred(self):
        stage=dict(labels=dict(repair_hidden_pass=True,strict_exact=False,repair_agent_verified_final=True),
            events=[dict(kind="jekToolRequested",action=1,tool="workCommand"),
                    dict(kind="jekToolCompleted",action=1),
                    dict(kind="jekToolRequested",action=2,tool="workRead")],
            repair_actions=[dict(kind="verify",action=1,passed=True,final_snapshot_match=True)])
        row=dict(model="fixture",case="repair",architecture="react",placement="omit",
                 harness_descriptor=dict(catalogue_ranking="stable",editor_mode="hashline",effort_mode="standard"),
                 stages=[stage],context_manifests=[])
        groups={}
        proof.count_repair_trajectory(row,groups)
        stats=next(iter(groups.values()))
        self.assertEqual(stats["verified_without_strict"],1)
        self.assertEqual(stats["requests_after_final_verify"],1)
        self.assertEqual(stats["after_verify_workRead"],1)
        stage["events"][1]["action"]=3
        groups={}
        proof.count_repair_trajectory(row,groups)
        self.assertNotIn("final_verify_trace_joined",next(iter(groups.values())))

    def test_logical_result_receipt_is_closed_and_does_not_change_event_kind(self):
        raw = dict(kind="jekToolCompleted",attributes=dict(toolName="workCommand",
            toolResultObservation="failed",rawResult="PRIVATE_SENTINEL"))
        safe = proof.safe_event(raw,0,None,{}, {})
        self.assertEqual(safe["kind"],"jekToolCompleted")
        self.assertEqual(safe["tool_result_observation"],"failed")
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(safe))
        raw["attributes"]["toolResultObservation"] = "PRIVATE_SENTINEL"
        self.assertNotIn("tool_result_observation",proof.safe_event(raw,0,None,{}, {}))
        raw["kind"] = "jekToolRequested"
        raw["attributes"]["toolResultObservation"] = "succeeded"
        self.assertNotIn("tool_result_observation",proof.safe_event(raw,0,None,{}, {}))

    def test_action_silent_proof_distinguishes_zero_rows_from_unknown(self):
        raw = dict(catalogue_layout=dict(status="stage_suppressed",
            effectivePlacement="none",sectionEstimatedTokens=0,
            suppressedStages=["after_read"],suppressedReportCount=1))
        clean = proof.layout_row(raw,{})
        self.assertEqual(clean["layout_status"],"stage_suppressed")
        self.assertEqual(clean["suppressed_stages"],["after_read"])
        self.assertEqual(clean["suppressed_report_count"],1)
        self.assertEqual(clean["catalogue_tokens"],0)
        clean["catalogue_rows"] = []
        groups = {}
        proof.count_objective_projection(dict(model="fixture",case="repair",architecture="review",
            placement="before_history",harness_descriptor=dict(catalogue_ranking="action_silent"),
            context_manifests=[clean]),groups)
        self.assertEqual(next(iter(groups))[-2:],("after_read","unobserved"))
        self.assertEqual(next(iter(groups.values()))["stage_suppressed_manifests"],1)
        raw["catalogue_layout"]["suppressedStages"] = ["after_search"]
        clean = proof.layout_row(raw,{})
        clean["catalogue_rows"] = []
        for mode in ("recovery_only", "search_handoff"):
            groups = {}
            proof.count_objective_projection(dict(model="fixture",case="repair",architecture="review",
                placement="before_history",harness_descriptor=dict(catalogue_ranking=mode),
                context_manifests=[clean]),groups)
            self.assertEqual(next(iter(groups))[-2:],("after_search","unobserved"))
            self.assertEqual(next(iter(groups.values()))["stage_suppressed_manifests"],1)
            self.assertEqual(proof.forecast_features(dict(kind="code",phase="after_search",
                mode=mode,cycle_stage="recovery",overlap=1,query_terms=2,baseline_rank=1),"code")["mode"],mode)
        for bad in (["PRIVATE_SENTINEL"],["recovery"],["after_read","PRIVATE_SENTINEL"],[{}]):
            raw["catalogue_layout"]["suppressedStages"] = bad
            invalid = proof.layout_row(raw,{})
            self.assertNotIn("suppressed_stages",invalid)
            self.assertNotIn("PRIVATE_SENTINEL",json.dumps(invalid))

    def test_reactive_feature_projection_is_numeric_and_optional(self):
        raw = dict(kind="code", phase="after_search", mode="reactive", overlap=1,
            query_terms=2, baseline_rank=70, mission_overlap=2, mission_terms=4,
            search_rank=1, recently_read=True, source="PRIVATE_SENTINEL")
        clean = proof.forecast_features(raw, "code")
        self.assertEqual(clean["search_rank"], 1)
        self.assertTrue(clean["recently_read"])
        self.assertNotIn("PRIVATE_SENTINEL", json.dumps(clean))
        raw["search_rank"] = 9
        self.assertNotIn("search_rank", proof.forecast_features(raw,"code"))
        raw["search_rank"] = "PRIVATE_SENTINEL"
        self.assertNotIn("PRIVATE_SENTINEL", json.dumps(proof.forecast_features(raw,"code")))

    def test_inventory_and_declaration_features_are_typed_separate_and_optional(self):
        raw = dict(kind="code",phase="initial",mode="stable",overlap=0,
            query_terms=3,baseline_rank=2,mission_overlap=0,mission_terms=2,
            search_rank=0,recently_read=False,fully_read=False,
            inventory_overlap=2,inventory_mission_overlap=2,source="PRIVATE_SENTINEL")
        clean = proof.forecast_features(raw,"code")
        self.assertEqual(clean["inventory_overlap"],2)
        self.assertEqual(clean["inventory_mission_overlap"],2)
        decl = dict(baseline_rank=81,overlap=2,mission_overlap=2,symbol="PRIVATE_SENTINEL")
        self.assertEqual(proof.declaration_features(decl,clean),
                         {"baseline_rank":81,"overlap":2,"mission_overlap":2})
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(clean))
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(proof.declaration_features(decl,clean)))
        for key,bad in (("inventory_overlap",4),("inventory_mission_overlap",3),
                        ("inventory_overlap",True),("inventory_overlap","PRIVATE_SENTINEL")):
            invalid = dict(raw,**{key:bad})
            self.assertNotIn("inventory_overlap",proof.forecast_features(invalid,"code"))
        self.assertIsNone(proof.declaration_features(dict(decl,baseline_rank=0),clean))
        self.assertIsNone(proof.declaration_features(dict(decl,mission_overlap=3),clean))
        self.assertIsNone(proof.declaration_features(decl,dict(clean,kind="document")))
        self.assertIsNone(proof.declaration_features(None,clean))

    def test_compact_summary_preserves_strict_recoverable_and_unobserved(self):
        cell=dict(model="gemma4:31b",placement="before_history",catalogue_ranking="progressive",
            status="failed",quality_pass=False,recoverable_quality_pass=True,usage_complete=True,
            accounted_usd_micros=30,physical_posts=4,question_diagnostics={"initial":
                {"run_code":"","final_object_status":"fosNormalized","normalization_status":"presentation_only",
                 "payload":"PRIVATE_SENTINEL"}})
        blocked=dict(cell,status="blocked",failure_class="cost_limit_exhausted",recoverable_quality_pass=False,usage_complete=False,
            accounted_usd_micros=0,physical_posts=0,question_diagnostics={})
        report=proof.compact_comparison({"cells":[cell,blocked]})
        self.assertEqual(report["total"]["strict_pass"],0)
        self.assertEqual(report["total"]["recoverable_pass"],1)
        self.assertEqual(report["total"]["statuses"],{"failed":1,"blocked":1})
        self.assertEqual(report["total"]["blocked_reasons"],{"cost_limit_exhausted":1})
        self.assertEqual(proof.public_failure_class("post_limit_exhausted"),"post_limit_exhausted")
        self.assertEqual(proof.public_failure_class("provider_credentials_rejected"),"provider_credentials_rejected")
        self.assertEqual(proof.public_failure_class("PRIVATE_SENTINEL"),"other")
        self.assertEqual(report["total"]["final_object_statuses"],{"fosNormalized":1})
        self.assertEqual(report["total"]["accounted_usd_micros"],30)
        self.assertNotIn("PRIVATE_SENTINEL",json.dumps(report))
        raw=dict(kind="code",phase="after_read",mode="progressive",overlap=1,
            query_terms=2,baseline_rank=1,fully_read=True)
        self.assertTrue(proof.forecast_features(raw,"code")["fully_read"])
        raw["fully_read"]="PRIVATE_SENTINEL"
        self.assertNotIn("fully_read",proof.forecast_features(raw,"code"))

    def test_family_fold_cannot_leak(self):
        p = c.build_plan("a"*40, dict(models=["gemma4:31b"],repetitions=13,corpus_profile="varied",
            catalogue_token_cap=2048,budget_usd_micros=1_000_000), {}, "b"*64)
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            rows = []
            for rep in (1,13):
                j = next(j for j in p["jobs"] if j["repetition"]==rep and j["case_id"]==c.VARIED_CASES[0])
                record = {"job_id":j["id"],"plan_sha256":sha256(p),"status":"blocked"}
                rows.append(proof.trace_row(p,j,record,out))
            self.assertEqual(rows[0]["repetition_fold"],rows[1]["repetition_fold"])
            path=out/"rows.jsonl"
            path.write_text("\n".join(map(json.dumps,rows))+"\n")
            self.assertEqual(len(list(learn.read_rows(path))),2)
            rows[1]["repetition_fold"]=4
            path.write_text("\n".join(map(json.dumps,rows))+"\n")
            with self.assertRaises(ValueError):
                list(learn.read_rows(path))

    def test_long_trace_keeps_all_planned_stages_without_inventing_labels(self):
        p = c.build_plan("a"*40, dict(models=["gemma4:31b"], repetitions=1,
            corpus_profile="long", catalogue_token_cap=2048, budget_usd_micros=8_000_000,
            max_steps=8), {}, "b"*64)
        j = p["jobs"][0]
        with tempfile.TemporaryDirectory() as td:
            out = Path(td)
            row = proof.trace_row(p,j,{"job_id":j["id"],"plan_sha256":sha256(p),"status":"blocked"},out)
            self.assertEqual([x["stage"] for x in row["stages"]],list(proof.LONG_STAGES))
            self.assertTrue(all(x == {"stage":x["stage"],"attempted":False} for x in row["stages"]))
            self.assertEqual(row["repetition_family"],0)
            self.assertIsNone(row["labels"]["strict_exact"])
            self.assertIsNone(row["labels"]["recoverable_exact"])
            self.assertEqual(proof.layout_row({"stage":"revisit_updated"},{})["stage"],"revisit_updated")
            path = out/"long.jsonl"
            path.write_text(json.dumps(row)+"\n")
            self.assertEqual(list(learn.read_rows(path)),[row])

    def test_architecture_matrix(self):
        plan = c.build_plan("a"*40,dict(models=["gemma4:31b"],architectures=["react","review"],
            repetitions=5,catalogue_token_cap=2048,context_limit_tokens=65536,budget_usd_micros=1000000),{},"b"*64)
        self.assertEqual(len(plan["jobs"]),100)
        self.assertEqual(plan["max_posts"],1200)
        settings=dict(plan["settings"],max_steps=8)
        longer=c.build_plan("a"*40,settings,{},"b"*64)
        self.assertEqual(longer["max_posts"],2400)
        self.assertEqual({j["max_tool_calls"] for j in longer["jobs"]},{24})
        self.assertGreater(longer["job_seconds"],plan["job_seconds"])
        with self.assertRaises(ValueError):
            c.build_plan("a"*40,dict(settings,max_steps=32),{},"b"*64)
        self.assertEqual({j["context_limit_tokens"] for j in plan["jobs"]},{65536})
        report = c.comparison(plan,[],[])
        self.assertEqual(len(report["configurations"]),20)
        self.assertEqual({x["architecture"] for x in report["configurations"]},{"react","review"})
        for row in report["matched_comparisons"]:
            self.assertIn(row["architecture"],{"react","review"})

    def test_depth_and_expurgation_and_integrity(self):
        plan = c.build_plan("a"*40,dict(models=["gemma4:31b"],repetitions=1,
            catalogue_token_cap=2048,budget_usd_micros=1000000),{},"b"*64)
        j = plan["jobs"][0]
        id = j["id"]
        with tempfile.TemporaryDirectory() as td:
            out = Path(td).resolve()
            (out/"results").mkdir()
            (out/"private-evidence").mkdir()
            stage = {"stage":"initial","completion_pass":True,"content_pass":True,
                "format_pass":True,"citations_pass":True,"recoverable_exact":True,
                "verified_reads":[{"fragment_id_sha256":"PRIVATE_REF","revision_sha256":"PRIVATE_REV",
                                   "action_id":"PRIVATE_ACT","start_line":1,"end_line":2}]}
            result = {"effective_configuration":{"model":"react","review":False},
                      "checks":{"steps":[stage]}, "metrics":{"context_manifests":[
                        {"manifest_id":"PRIVATE_MAN","stage":"initial","included_fragments":[
                           {"fragment_id_sha256":"PRIVATE_REF","revision_sha256":"PRIVATE_REV",
                            "signal":"observed_read","source_uri":"PRIVATE_URI"}],
                            "catalogue_layout":{"status":"admitted"},
                            "catalogue_rows":[{"fragment_id_sha256":"a"*64,"revision_sha256":"b"*64,
                                "handle_sha256":"c"*64,"path_sha256":"d"*64,"kind":"code",
                                "start_line":1,"end_line":2,"ordinal":1,"report_index":1,
                                "forecast_features":dict(kind="code",phase="initial",mode="stable",
                                    overlap=0,query_terms=2,baseline_rank=1,mission_overlap=0,
                                    mission_terms=2,search_rank=0,recently_read=False,
                                    fully_read=False,inventory_overlap=2,inventory_mission_overlap=2),
                                "declaration_features":dict(baseline_rank=81,overlap=2,
                                    mission_overlap=2,symbol="PRIVATE_SYMBOL"),
                                "source_uri":"PRIVATE_PATH"}]}]}}
            path = out/"results"/(id+".json")
            path.write_text(json.dumps(result))
            archive_path = out/"private-evidence"/(id+".zip")
            with zipfile.ZipFile(archive_path,"w") as archive:
                archive.writestr("private/initial-journal.json",json.dumps([
                    {"kind":"jekInferenceStarted","actionId":"PRIVATE_INF","manifestId":"PRIVATE_MAN","message":"PRIVATE_PROMPT"},
                    {"kind":"jekToolRequested","actionId":"PRIVATE_ACT","parentActionId":"PRIVATE_INF","attributes":{"toolName":"read_context_fragment","arguments":"PRIVATE_ARGS"}},
                    {"kind":"jekToolDenied","actionId":"PRIVATE_ACT","attributes":{"diagnosticCode":"PRIVATE_CODE"}}]))
                archive.writestr("private/initial-answer.json",'{"text":"PRIVATE_ANSWER","code":"max_steps_reached"}')
            receipt = {"job_id":id,"plan_sha256":sha256(plan),"status":"failed","authority_pass":True,
                       "result_sha256":file_hash(path),"private_evidence_sha256":file_hash(archive_path)}
            staging = out/"staging"
            staging.mkdir()
            for depth in ("1","2","3"):
                with patch.dict(os.environ,OMNITEST_PROOF_DIR=str(staging),OMNITEST_PROOF_DEPTH=depth):
                    proof.publish(plan,[receipt],out,{"cells":[]})
                    proof.publish_diagnostic({"code":"format"})
                self.assertEqual((staging/"2/catalogue-comparison.json").exists(),depth!="1")
                self.assertEqual((staging/"2/catalogue-summary.json").exists(),depth!="1")
                self.assertEqual((staging/"2/harness-structures.json").exists(),depth!="1")
                self.assertEqual((staging/"2/catalogue-performance.json").exists(),depth!="1")
                self.assertEqual((staging/"3/catalogue-trajectories.jsonl.gz").exists(),depth=="3")
                self.assertEqual((staging/"2/catalogue-navigation-diagnostics.json").exists(),depth=="3")
                self.assertEqual((staging/"2/catalogue-decision-diagnostics.json").exists(),depth=="3")
                self.assertFalse((staging/"2/catalogue-family-transfer.json").exists())
                self.assertFalse((staging/"2/catalogue-trajectory-contrasts.json").exists())
            with gzip.open(staging/"3/catalogue-trajectories.jsonl.gz","rt") as stream:
                text = stream.read()
            self.assertNotIn("PRIVATE_",text)
            row=json.loads(text)
            self.assertEqual(row["stages"][0]["verified_reads"][0]["ref"],row["context_manifests"][0]["references"][0]["ref"])
            self.assertEqual(row["architecture"],"react")
            cat=row["context_manifests"][0]["catalogue_rows"][0]
            self.assertIsInstance(cat["handle"],int)
            self.assertEqual(cat["forecast_features"]["inventory_mission_overlap"],2)
            self.assertEqual(cat["declaration_features"],dict(baseline_rank=81,overlap=2,mission_overlap=2))
            diagnostics=json.loads((staging/"2/catalogue-navigation-diagnostics.json").read_text())
            self.assertEqual(diagnostics["inventory"]["observed_choices"],0)
            self.assertEqual(diagnostics["declarations"]["observed_choices"],0)
            self.assertNotIn("PRIVATE_",json.dumps(diagnostics))
            decisions=json.loads((staging/"2/catalogue-decision-diagnostics.json").read_text())
            self.assertEqual(decisions["schema"],"nimagent.catalogue-decision-diagnostics/1")
            self.assertEqual(decisions["coverage"]["joined_inferences"],1)
            self.assertEqual(decisions["coverage"]["inference_terminal_unresolved"],1)
            self.assertEqual(decisions["by_configuration"][0]["inference_unobserved"],1)
            self.assertNotIn("PRIVATE_",json.dumps(decisions))
            self.assertNotIn("c"*64,text)
            self.assertNotIn("d"*64,text)
            self.assertEqual(row["stages"][0]["events"][-1]["reason"],"unclassified")
            accounting = c.comparison(plan,[receipt],[])
            cell = next(x for x in accounting["cells"] if x["id"] == id)
            cell.update(usage_complete=True, accounted_usd_micros=45)
            with patch.dict(os.environ,OMNITEST_PROOF_DIR=str(staging),OMNITEST_PROOF_DEPTH="3"):
                proof.publish(plan,[receipt],out,accounting)
            with gzip.open(staging/"3/catalogue-trajectories.jsonl.gz","rt") as stream:
                self.assertEqual(json.loads(stream.read())["metrics"]["accounted_usd_micros"],45)
            transfer_path = staging/"2/catalogue-family-transfer.json"
            transfer = json.loads(transfer_path.read_text())
            self.assertEqual(transfer["schema"], "nimagent.catalogue-family-transfer/1")
            self.assertEqual(transfer["tradeoffs_sha256"],
                             file_hash(staging/"2/catalogue-tradeoffs.json"))
            self.assertEqual(transfer["status"], json.loads(
                (staging/"2/catalogue-tradeoffs.json").read_text())["status"])
            self.assertNotIn("PRIVATE_",transfer_path.read_text())
            contrast_path=staging/"2/catalogue-trajectory-contrasts.json"
            contrasts=json.loads(contrast_path.read_text())
            self.assertEqual(contrasts["schema"],"nimagent.catalogue-trajectory-contrasts/1")
            self.assertEqual(contrasts["status"],transfer["status"])
            self.assertNotIn("PRIVATE_",contrast_path.read_text())
            cell["usage_complete"] = False
            with patch.dict(os.environ,OMNITEST_PROOF_DIR=str(staging),OMNITEST_PROOF_DEPTH="3"):
                proof.publish(plan,[receipt],out,accounting)
            with gzip.open(staging/"3/catalogue-trajectories.jsonl.gz","rt") as stream:
                self.assertIsNone(json.loads(stream.read())["metrics"]["accounted_usd_micros"])
            archive_path.write_bytes(b"tampered")
            with patch.dict(os.environ,OMNITEST_PROOF_DIR=str(staging),OMNITEST_PROOF_DEPTH="3"):
                with self.assertRaises(ValueError):
                    proof.publish(plan,[receipt],out,{"cells":[]})

    def test_verified_read_reference_features_cross_validation(self):
        rows = []
        for rep in range(1,11):
            rows.append(dict(provider="ollama",model="model",case="doc",architecture="react",
                harness_sha="a"*40,harness_fingerprint="fixture",placement="omit",repetition_fold=(rep-1)%5,
                context_manifests=[{"manifest":1,"step":1,"references":[
                    {"ref":1,"revision":1,"signal":"other"},
                    {"ref":2,"revision":2,"signal":"linked_reference"}]}],
                stages=[{"stage":"initial","events":[
                    {"kind":"jekInferenceStarted","action":1,"manifest":1},
                    {"kind":"jekToolRequested","action":2,"parent":1}],
                    "verified_reads":[{"ref":2,"revision":2,"action":2}]}]))
        report = learn.evaluate_references(rows)
        self.assertEqual(report["predicted_choices"],10)
        self.assertEqual(report["top1_correct"],10)
        self.assertEqual(report["baseline_first_correct"],0)

    def test_catalogue_single_choice_requires_exact_edition_range_and_parent(self):
        def row(rep):
            candidates = [
                dict(ref=1, revision=1, handle=1, path=1, start_line=1,end_line=2,kind="code"),
                dict(ref=1, revision=1, handle=1, path=1, start_line=4,end_line=5,kind="code"),
                dict(ref=2, revision=2, handle=2, path=2, start_line=1,end_line=3,kind="document")]
            return dict(provider="ollama",model="model",case="code",architecture="react",
                harness_sha="a"*40,harness_fingerprint="fixture",placement="before_decision",
                repetition_fold=(rep-1)%5, labels={"authority":True},
                context_manifests=[dict(manifest=1,step=1,catalogue_rows=candidates)],
                stages=[dict(stage="initial",events=[
                    dict(kind="jekInferenceStarted",action=1,manifest=1),
                    dict(kind="jekToolRequested",action=2,parent=1,tool="read_context_fragment"),
                    dict(kind="jekToolCompleted",action=2)],
                    verified_reads=[dict(ref=1,revision=1,handle=1,path=1,action=2,
                        tool="read_context_fragment",start_line=4,end_line=4,oracle_supports=False)])])
        rows = [row(i) for i in range(1,11)]
        report = learn.evaluate_references(rows,learn.catalogue_choices)
        self.assertEqual(report["predicted_choices"],10)
        self.assertEqual(report["top1_correct"],10)
        self.assertEqual(report["baseline_first_correct"],0)
        for key,value in (("handle",2),("revision",9),("start_line",1),("action",9)):
            bad = row(1)
            bad["stages"][0]["verified_reads"][0][key] = value
            self.assertEqual(list(learn.catalogue_choices([bad])),[])
        bad=row(1)
        bad["stages"][0]["events"].pop()
        self.assertEqual(list(learn.catalogue_choices([bad])),[])
        bad=row(1)
        bad["stages"][0]["events"][1]["parent"]=99
        self.assertEqual(list(learn.catalogue_choices([bad])),[])
        # A whole-file scoped read spanning two symbols is deliberately ambiguous.
        direct=row(1)
        direct["stages"][0]["events"][1]["tool"]="scopeReadFile"
        direct["stages"][0]["verified_reads"][0].update(tool="scopeReadFile",handle=None,start_line=1,end_line=5)
        self.assertEqual(list(learn.catalogue_choices([direct])),[])
        self.assertEqual(len(list(learn.catalogue_source_choices([direct]))),1)
        outside=row(1)
        outside["stages"][0]["verified_reads"][0].update(start_line=3,end_line=3)
        self.assertEqual(list(learn.catalogue_choices([outside])),[])
        self.assertEqual(len(list(learn.catalogue_source_choices([outside]))),1)
        direct["stages"][0]["verified_reads"][0].update(start_line=4,end_line=5)
        self.assertEqual(len(list(learn.catalogue_choices([direct]))),1)

    def test_matched_inventory_and_conditional_declaration_diagnostics(self):
        def fixture():
            def candidate(ref,start,rank,prefix,inventory,decl):
                return dict(ref=ref,revision=ref,handle=ref,path=ref,kind="code",
                    start_line=start,end_line=start+1,range_read=False,
                    forecast_features=dict(kind="code",mode="stable",phase="initial",query_terms=2,
                        mission_terms=2,baseline_rank=ref,overlap=prefix,mission_overlap=prefix,
                        search_rank=0,recently_read=False,fully_read=False,
                        inventory_overlap=inventory,inventory_mission_overlap=inventory),
                    declaration_features=dict(baseline_rank=rank,overlap=decl,mission_overlap=decl))
            return dict(provider="ollama",model="model",case="code",architecture="react",
                harness_sha="a"*40,harness_fingerprint="fixture",placement="before_decision",
                repetition_fold=0,labels={"authority":True},
                context_manifests=[dict(manifest=1,step=1,catalogue_rows=[
                    candidate(1,1,1,1,1,1),candidate(2,1,1,0,2,0),candidate(2,4,2,0,2,2)])],
                stages=[dict(stage="initial",events=[
                    dict(kind="jekInferenceStarted",action=1,manifest=1),
                    dict(kind="jekToolRequested",action=2,parent=1,tool="read_context_fragment"),
                    dict(kind="jekToolCompleted",action=2)],
                    verified_reads=[dict(ref=2,revision=2,handle=2,path=2,action=2,
                        tool="read_context_fragment",start_line=4,end_line=4)])])
        rows = [fixture()]
        inv = learn.evaluate_inventory_choices(rows)
        self.assertEqual(inv,dict(observed_choices=1,prefix_top1_correct=0,
            inventory_top1_correct=1,stable_top1_correct=0,disagreements=1))
        self.assertEqual(learn.evaluate_declaration_choices(rows),
            dict(observed_choices=1,stable_top1_correct=0,relevance_top1_correct=1))
        # Invalid/missing prefix features are abstentions, not zero or dropped alternatives.
        bad = fixture()
        del bad["context_manifests"][0]["catalogue_rows"][0]["forecast_features"]["inventory_overlap"]
        self.assertEqual(learn.evaluate_inventory_choices([bad])["observed_choices"],0)
        bad = fixture()
        bad["context_manifests"][0]["catalogue_rows"][0]["ref"] = None
        self.assertEqual(learn.evaluate_inventory_choices([bad])["observed_choices"],0)
        self.assertEqual(learn.evaluate_declaration_choices([bad])["observed_choices"],0)
        bad = fixture()
        del bad["context_manifests"][0]["catalogue_rows"][1]["declaration_features"]
        self.assertEqual(learn.evaluate_declaration_choices([bad])["observed_choices"],0)
        # Multiple actually covered declarations are not a single declared choice.
        bad = fixture()
        bad["stages"][0]["verified_reads"][0].update(start_line=1,end_line=5)
        self.assertEqual(learn.evaluate_declaration_choices([bad])["observed_choices"],0)
        self.assertEqual(learn.evaluate_inventory_choices([bad])["observed_choices"],1)
        for key,value in (("revision",999),("handle",999),("action",999)):
            bad = fixture()
            bad["stages"][0]["verified_reads"][0][key] = value
            self.assertEqual(learn.evaluate_declaration_choices([bad])["observed_choices"],0)
            self.assertEqual(learn.evaluate_inventory_choices([bad])["observed_choices"],0)
        bad = fixture()
        for row in bad["context_manifests"][0]["catalogue_rows"]:
            row["forecast_features"]["mode"] = "progressive"
        self.assertEqual(learn.evaluate_inventory_choices([bad])["observed_choices"],0)
        self.assertEqual(learn.evaluate_declaration_choices([bad])["observed_choices"],0)

    def test_anticipatory_policy_matched_holdout_and_strict_promotion(self):
        def row(rep, arch="react"):
            def candidate(ref,overlap,rank):
                return dict(ref=ref, revision=ref, handle=ref, path=ref,
                    start_line=1,end_line=2,kind="code",forecast_features=dict(
                        kind="code",phase="after_search",mode="stable",overlap=overlap,
                        query_terms=3,baseline_rank=rank))
            return dict(provider="ollama",model="model",case="code",architecture=arch,
                harness_sha="a"*40,harness_fingerprint="fixture",placement="before_decision",
                repetition_fold=(rep-1)%5, labels={"authority":True},
                context_manifests=[dict(manifest=1,step=1,catalogue_rows=[
                    candidate(1,3,1),candidate(2,1,2)])],
                stages=[dict(stage="initial",events=[
                    dict(kind="jekInferenceStarted",action=1,manifest=1),
                    dict(kind="jekToolRequested",action=2,parent=1,tool="read_context_fragment"),
                    dict(kind="jekToolCompleted",action=2)],
                    verified_reads=[dict(ref=2,revision=2,handle=2,path=2,action=2,
                        tool="read_context_fragment",start_line=1,end_line=1,oracle_supports=False)])])
        rows=[row(i) for i in range(1,11)]
        report=learn.evaluate_forecast(rows)
        self.assertEqual(report["predicted_choices"],10)
        self.assertEqual(report["learned_top1_correct"],10)
        self.assertEqual(report["lexical_top1_correct"],0)
        self.assertEqual(report["stable_top1_correct"],0)
        policies=learn.forecast_profiles(rows)
        self.assertEqual(len(policies),1)
        self.assertTrue(policies[0]["eligible_for_review"])
        self.assertEqual(policies[0]["qualification"]["folds_with_predictions"],5)
        self.assertEqual(len(policies[0]["profile_id"]),64)
        self.assertFalse(any(p["eligible_for_review"] for p in learn.forecast_profiles(rows[:5])))
        mixed=learn.forecast_profiles(rows+[row(i,"review") for i in range(1,6)])
        self.assertEqual(sum(p["eligible_for_review"] for p in mixed),1)
        bad=row(1)
        bad["context_manifests"][0]["catalogue_rows"][0]["forecast_features"]["mode"]="learned"
        self.assertEqual(list(learn.forecast_choices([bad])),[])
        bad=row(1)
        bad["context_manifests"][0]["catalogue_rows"][0]["forecast_features"]=None
        self.assertEqual(list(learn.forecast_choices([bad])),[])
        sanitized=proof.forecast_features(dict(kind="code",phase="initial",mode="stable",
            overlap=1,query_terms=2,baseline_rank=1,query="PRIVATE_QUERY"),"code")
        self.assertNotIn("PRIVATE_QUERY",json.dumps(sanitized))
        self.assertIsNone(proof.forecast_features(dict(sanitized,overlap=6),"code"))

    def test_machine_projection_validates_order_and_vocabulary(self):
        events=[{"kind":"jekRunStarted"},{"kind":"jekContextBuilt"}]
        r={"mode":"shadow_journal_replay","definition_sha256":"a"*64,"complete":True,
           "events":2,"unhandled":0,"final":"context","transitions":[
               dict(i=0,region="cycle",event="jekRunStarted",transition="idle.jekRunStarted.active",
                   revision=1,**{"from":"idle","to":"active"}),
               dict(i=1,region="cycle",event="jekContextBuilt",transition="active.jekContextBuilt.context",
                   revision=2,**{"from":"active","to":"context"})]}
        result=proof.machine_projection(r,events)
        self.assertTrue(result["complete"])
        self.assertEqual(len(result["transitions"]),2)
        r["transitions"][1]["transition"]="PRIVATE_PAYLOAD"
        self.assertIsNone(proof.machine_projection(r,events))

    def test_learning_without_comparison_abstains_from_placement(self):
        rows = [dict(provider="ollama", model="model", case="code",
            architecture="react", harness_sha="a"*40, harness_fingerprint="fixture",
            placement=arm, repetition=rep, repetition_fold=(rep-1)%5,
            plan_sha256="plan", labels=dict(strict_exact=True,recoverable_exact=True),
            stages=[{"attempted":True}], context_manifests=[])
            for rep in range(1,11) for arm in learn.ARMS]
        result = learn.train(rows)
        self.assertEqual(result["placement_training"], "comparison_required")
        self.assertEqual(result["policy"], [])
        self.assertEqual(result["reference_training"], "not_identifiable")
        self.assertNotIn("paired_blocks", result["evaluation"]["strict_exact"])

if __name__=="__main__":
    unittest.main()
