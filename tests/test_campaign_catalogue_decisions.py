"""Offline diagnostic regressions: exact causal ordering, not causal credit."""
from collections import Counter
import copy
import hashlib
import gzip
import json
import tempfile
from pathlib import Path
import sys
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts/qa"))
import catalogue_decision_diagnostics as diag


def layout(mid, state="admitted", cycle="explore"):
    return dict(manifest=mid, stage="initial", layout_status=state,
        placement="before_history" if state=="admitted" else "none",
        catalogue_tokens=20 if state=="admitted" else 0,
        catalogue_rows=[dict(forecast_features=dict(cycle_stage=cycle), path="PRIVATE_SENTINEL")] if state=="admitted" else [],
        **(dict(suppressed_stages=[cycle],suppressed_report_count=1) if state=="stage_suppressed" else {}))


def fixture():
    # The five inference decisions are linked to distinct manifests; the
    # last has a completed inference but no observed requested tools.
    events = [dict(kind="jekRunStarted")]
    receipts = []
    for i, tool, result in [(1,"searchDiscovery","succeeded"),(2,"workRead",None),
                            (3,"workEdit","succeeded"),(4,"workCommand","failed"),(5,None,None)]:
        action = i*10
        events.extend([dict(kind="jekInferenceStarted",action=action,manifest=i),
                       dict(kind="jekInferenceCompleted",action=action,manifest=i)])
        if tool:
            events.extend([dict(kind="jekToolRequested",action=action+1,parent=action,tool=tool),
                           dict(kind="jekToolCompleted",action=action+1,parent=action,tool=tool,
                                tool_result_observation=result, private_text="PRIVATE_SENTINEL")])
        if i==3: receipts.append(dict(kind="edit",action=action+1))
        if i==4: receipts.append(dict(kind="verify",action=action+1,passed=False))
    for i,e in enumerate(events): e["i"]=i
    descriptor=dict(catalogue_ranking="action_silent",architecture="review",harness_sha="a"*40)
    return dict(schema="nimagent.trace-observation/2",provider="ollama", model="fixture",
        model_digest=None,case="repair",architecture="review",harness_fingerprint=diag.sha256(descriptor),
        placement="before_history",harness_descriptor=descriptor,
        plan_sha256="b"*64,sdk_sha="a"*40,trial_id="c"*24,
        labels={"strict_exact":False},
        context_manifests=[layout(1),layout(2,cycle="after_search"),
            layout(3,"stage_suppressed","after_read"),layout(4,"stage_suppressed","after_edit"),
            layout(5,cycle="recovery")],
        stages=[dict(stage="initial",attempted=True,events=events,repair_actions=receipts)])


def samples(row):
    c=Counter()
    return list(diag.decision_observations(row,c)),c


def renumber(row):
    for i,e in enumerate(row["stages"][0]["events"]): e["i"]=i


class DecisionDiagnosticsTests(unittest.TestCase):
    def test_search_handoff_counts_completed_decisions_before_exposure(self):
        row = fixture()
        events = row["stages"][0]["events"]
        row["context_manifests"] = [layout(i, "disabled") for i in range(1,6)]
        for event in events:
            if "tool" in event:
                event.update(tool="workSearch", tool_result_observation="succeeded")
        # Two searches in the same decision count only once.
        extra = copy.deepcopy(events[3:5])
        for event in extra:
            event["action"] = 12
        events[5:5] = extra
        renumber(row)
        obs,_ = samples(row)
        self.assertEqual([f["prior_search_decisions"] for f,_ in obs], [0,1,2,3,3])
        self.assertEqual(obs[2][1]["first_tool_workSearch"], 1)
        self.assertEqual(obs[2][0]["layout_status"], "disabled")
        for reason in ("failed", "unobserved", None):
            extra[1]["tool_result_observation"] = reason
            obs,_ = samples(row)
            self.assertEqual([f["prior_search_decisions"] for f,_ in obs], [0,0,1,2,3])
        for event in extra:
            event.update(tool="workRead", tool_result_observation="succeeded")
        self.assertEqual(samples(row)[0][2][0]["prior_search_decisions"], 1)

    def test_exposure_outcomes_and_previous_batch_are_separate(self):
        observations,coverage=samples(fixture())
        self.assertEqual(len(observations),5)
        self.assertEqual(coverage["inference_starts"],coverage["joined_inferences"])
        f,o=observations[0]
        self.assertEqual((f["previous_batch"],f["cycle_stage"],f["layout_status"]),("stage_entry","explore","admitted"))
        self.assertEqual(o["first_tool_searchDiscovery"],1)
        self.assertEqual(o["tool_logical_succeeded"],1)
        f,o=observations[1]
        self.assertEqual((f["previous_batch"],f["previous_outcome"]),("search","succeeded"))
        self.assertEqual(o["tool_dispatch_only"],1)
        self.assertNotIn("tool_logical_succeeded",o)
        f,o=observations[2]
        self.assertEqual((f["previous_batch"],f["previous_outcome"],f["cycle_stage"]),("read","dispatch_only","after_read"))
        self.assertEqual((f["layout_status"],f["catalogue_tokens"],f["catalogue_rows"]),("stage_suppressed",0,0))
        self.assertEqual(o["verified_edit_receipts"],1)
        f,o=observations[3]
        self.assertEqual((f["previous_batch"],f["previous_outcome"]),("edit","succeeded"))
        self.assertEqual(o["verification_failed"],1)
        self.assertEqual(o["tool_logical_failed"],1)
        f,o=observations[4]
        self.assertEqual((f["cycle_stage"],f["previous_batch"],f["previous_outcome"]),("recovery","command","failed"))
        self.assertEqual(o["first_tool_none_observed"],1)
        self.assertNotIn("strict_exact",o)

    def test_omit_is_a_real_observation_not_an_inferred_catalogue_stage(self):
        row=fixture()
        row["placement"]="omit"
        row["context_manifests"]=[layout(i,"disabled") for i in range(1,6)]
        observed,_=samples(row)
        f,o=observed[1]
        self.assertEqual((f["layout_status"],f["cycle_stage"],f["previous_batch"]),("disabled","unobserved","search"))
        self.assertEqual(f["catalogue_tokens"],0)
        self.assertEqual(o["first_tool_workRead"],1)

    def test_missing_duplicate_and_wrong_stage_manifest_do_not_gain_labels(self):
        for mutation in ("absent","duplicate","wrong_stage"):
            with self.subTest(mutation=mutation):
                row=fixture()
                if mutation=="absent": row["context_manifests"].pop(0)
                elif mutation=="duplicate": row["context_manifests"].append(copy.deepcopy(row["context_manifests"][0]))
                else: row["context_manifests"][0]["stage"]="followup"
                obs,coverage=samples(row)
                self.assertEqual(len(obs),4)
                self.assertEqual(coverage["unlinked_manifests"],1)
                # The actual preceding batch still has an independent trace.
                self.assertEqual(obs[0][0]["previous_batch"],"search")

    def test_dispatch_completion_without_matching_parent_is_not_logical_success(self):
        row=fixture()
        terminal=next(e for e in row["stages"][0]["events"] if e.get("action")==11 and e["kind"]=="jekToolCompleted")
        terminal["parent"]=999
        obs,coverage=samples(row)
        self.assertEqual(obs[0][1]["tool_terminal_unobserved"],1)
        self.assertNotIn("tool_logical_succeeded",obs[0][1])
        self.assertEqual(obs[1][0]["previous_outcome"],"unobserved")
        # A foreign/unlinked request is not classified as no observed request.
        row=fixture()
        next(e for e in row["stages"][0]["events"] if e.get("action")==11 and e["kind"]=="jekToolRequested")["parent"]=999
        obs,coverage=samples(row)
        self.assertEqual(coverage["ambiguous_request_batches"],1)
        self.assertEqual(obs[0][1]["first_tool_unobserved"],1)
        self.assertEqual(obs[1][0]["previous_batch"],"unobserved")

    def test_incomplete_inference_and_order_fail_closed(self):
        row=fixture()
        row["stages"][0]["events"].pop(2)
        renumber(row)
        obs,coverage=samples(row)
        self.assertEqual(obs[0][1]["inference_unobserved"],1)
        self.assertEqual(coverage["inference_terminal_unresolved"],1)
        self.assertNotIn("first_tool_none_observed",obs[0][1])
        row=fixture()
        row["stages"][0]["events"][3]["i"]=99
        obs,coverage=samples(row)
        self.assertEqual(obs,[])
        self.assertEqual(coverage["invalid_stage_order"],1)

    def test_mixed_requests_and_duplicate_terminal(self):
        row=fixture()
        events=row["stages"][0]["events"]
        events[5:5]=[dict(kind="jekToolRequested",action=12,parent=10,tool="workRead"),
                     dict(kind="jekToolCompleted",action=12,parent=10,tool="workRead",
                          tool_result_observation="succeeded")]
        events.insert(5,copy.deepcopy(events[4]))
        renumber(row)
        obs,_=samples(row)
        self.assertEqual(obs[0][1]["requested_tools"],2)
        self.assertEqual(obs[0][1]["tool_terminal_unobserved"],1)
        self.assertEqual(obs[0][1]["first_tool_searchDiscovery"],1)
        self.assertEqual(obs[1][0]["previous_batch"],"mixed")
        self.assertEqual(obs[1][0]["previous_outcome"],"unobserved")

    def test_conflicting_suppression_and_stage_metadata_are_unknown(self):
        for field,value in (("catalogue_tokens",1),("placement","before_history"),
            ("suppressed_stages",["recovery"]),("suppressed_report_count",0)):
            with self.subTest(field=field):
                m=layout(1,"stage_suppressed","after_read")
                m[field]=value
                f=diag.exposure(m)
                self.assertEqual(f["layout_status"],"unobserved")
                self.assertIsNone(f["catalogue_tokens"])
        m=layout(1,"stage_suppressed","after_read")
        m.update(suppressed_stages=["after_read","after_edit"],suppressed_report_count=2)
        self.assertEqual(diag.exposure(m)["cycle_stage"],"unobserved")
        m=layout(1)
        m["catalogue_rows"].append(dict(forecast_features=dict(cycle_stage="after_edit")))
        self.assertEqual(diag.exposure(m)["cycle_stage"],"unobserved")
        # Missing metadata on one row cannot make another row's stage universal.
        m=layout(1)
        m["catalogue_rows"].append({})
        self.assertEqual(diag.exposure(m)["cycle_stage"],"unobserved")

    def test_aggregate_keeps_harness_and_mode_and_no_private_fields(self):
        r=fixture()
        group,coverage={},Counter()
        diag.count_row(r,group,coverage)
        for key,value in (("architecture","metacognition"),("harness_sha","b"*40),("catalogue_ranking","search_gated")):
            new=copy.deepcopy(r)
            new["harness_descriptor"][key]=value
            if key=="architecture": new[key]=value
            new["harness_fingerprint"]=diag.sha256(new["harness_descriptor"])
            diag.count_row(new,group,coverage)
        output=diag.report("a"*64,"b"*40,group,coverage)
        self.assertEqual(sum(r["inferences"] for r in output["by_configuration"]),20)
        self.assertEqual(len(output["by_configuration"]),20)
        self.assertEqual(output["coverage"]["joined_inferences"],20)
        self.assertNotIn("PRIVATE_",json.dumps(output))
        self.assertNotIn("strict_exact",json.dumps(output))
        self.assertEqual(output["deployment"],"shadow_only")

    def test_digest_verified_replay_and_mixed_plan_rejection(self):
        with tempfile.TemporaryDirectory() as td:
            p=Path(td)/"trace.jsonl.gz"
            def write(rows):
                with gzip.open(p,"wt") as stream:
                    for row in rows: stream.write(json.dumps(row)+"\n")
                return hashlib.sha256(p.read_bytes()).hexdigest()
            row=fixture()
            digest=write([row])
            report=diag.replay(p,digest)
            self.assertEqual(report["coverage"]["joined_inferences"],5)
            self.assertEqual(report["plan_sha256"],row["plan_sha256"])
            with self.assertRaises(ValueError): diag.replay(p,"0"*64)
            other=copy.deepcopy(row)
            other["plan_sha256"]="d"*64
            other["trial_id"]="e"*24
            with self.assertRaises(ValueError): diag.replay(p,write([row,other]))

    def test_unprofiled_or_missing_trace_is_counted_not_invented(self):
        row=fixture()
        row["harness_fingerprint"]=None
        obs,c=samples(row)
        self.assertEqual(obs,[])
        self.assertEqual(c["unprofiled_trials"],1)
        row=fixture()
        row["stages"][0].pop("events")
        obs,c=samples(row)
        self.assertEqual(obs,[])
        self.assertEqual(c["missing_stage_traces"],1)


if __name__=="__main__":
    unittest.main()
