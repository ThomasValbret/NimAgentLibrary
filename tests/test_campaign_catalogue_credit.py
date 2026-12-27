"""Delayed supervision from observed, joined receipts; no provider calls."""
import copy
from collections import Counter
import gzip
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts/qa"))
import catalogue_credit_dataset as credit
from catalogue_fixtures import MISSION_CASES, REPAIR_CASES, MISSION_REPAIR_CASES, repetition_family


def trajectory(repair=False, extended=False):
    case = (MISSION_REPAIR_CASES if extended else REPAIR_CASES if repair else MISSION_CASES)[0]
    family = repetition_family(case,1)
    events, manifests, reads, actions = [], [], [], []
    def add(kind, **kw):
        events.append(dict(i=len(events),kind=kind,elapsed_ms=len(events)*10,**kw))
        return events[-1]
    add("jekRunStarted")
    def turn(tool, path=None, rev=None, kind=None):
        inference = len(manifests)+1
        parent = inference*2-1
        a = parent+1
        add("jekInferenceStarted",action=parent,manifest=inference)
        def item(p,r):
            return dict(ref=p,revision=r,path=p,handle=p,kind="code",
                forecast_features=dict(kind="code",mode="progressive",phase="initial",
                    overlap=2,baseline_rank=p,query_terms=4,mission_overlap=2,mission_terms=4,
                    search_rank=0,recently_read=False,fully_read=False))
        manifests.append(dict(manifest=inference,stage="initial",layout_status="admitted",step=inference,
                              estimated_prompt_tokens=1000,context_limit_tokens=10000,catalogue_tokens=100,
                              catalogue_rows=[item(i,i) for i in range(1,5 if extended else 3)]))
        if tool is None:
            return
        add("jekToolRequested",action=a,parent=parent,tool=tool)
        done = add("jekToolCompleted",action=a,parent=parent,tool=tool)
        if repair:
            r = dict(kind=kind,action=a,ordinal=done["i"],inference=inference,path=path,revision=rev)
            if kind == "read": r.update(start_line=1,end_line=2)
            if kind == "verify": r.update(passed=True,final_snapshot_match=True)
            actions.append(r)
        else:
            reads.append(dict(tool=tool,action=a,ref=path,revision=rev,path=path,handle=path,
                              oracle_supports=path==1,start_line=1,end_line=2))
    if repair:
        for path in range(1,5 if extended else 3):
            turn("workRead",path,path,"read")
            turn("workEdit",path,path+4,"edit")
        turn("workCommand",kind="verify")
    else:
        turn("read_context_fragment",1,1)
        turn("scopeReadFile",2,2)
    turn(None)
    add("jekRunCompleted")
    labels = dict(run_status="rsCompleted",completed=True)
    if repair:
        labels.update(repair_hidden_pass=True,repair_agent_verified_final=True,repair_verified_edit_count=4 if extended else 2)
        if extended: labels["repair_target_count"]=4
    return dict(schema="nimagent.trace-observation/2",case=case,trial_id="test",repetition=1,
        repetition_family=family,repetition_fold=family%5,provider="ollama",model="model",
        architecture="review",harness_sha="a"*40,harness_fingerprint="b"*64,sdk_sha="d"*40,
        plan_sha256="c"*64,placement="before_history",harness_descriptor=dict(catalogue_ranking="progressive"),
        status="passed",labels=dict(authority=True,recoverable_exact=True),context_manifests=manifests,
        stages=[dict(stage="initial",labels=labels,events=events,verified_reads=reads,repair_actions=actions)])


def samples(row):
    data = credit.datasets([row])
    return next(iter(data.values()))["trials"][0]["samples"] if data else []


class CreditDatasetTests(unittest.TestCase):
    def test_declared_long_horizon_preserves_late_decisions_and_old_limits(self):
        row = trajectory(True, extended=True)
        events = row["stages"][0]["events"]
        for i in range(11,65):
            events.insert(-1,dict(i=len(events)-1,kind="jekInferenceStarted",
                                  action=1000+i,manifest=i))
        events[-1]["i"] = len(events)-1
        self.assertEqual(samples(row), [])
        row["harness_descriptor"].update(max_steps=64, catalogue_ranking="search_handoff")
        for manifest in row["context_manifests"]:
            for entry in manifest["catalogue_rows"]:
                entry["forecast_features"]["mode"] = "search_handoff"
        data, = credit.datasets([row]).values()
        self.assertEqual(data["schema"], credit.LONG_SCHEMA)
        self.assertEqual(samples(row)[0]["remaining_inferences"], 63)
        self.assertEqual(next(iter(credit.datasets([trajectory()]).values()))["schema"], credit.SCHEMA)
        events.insert(-1,dict(i=len(events)-1,kind="jekInferenceStarted",action=1065,manifest=65))
        events[-1]["i"] = len(events)-1
        self.assertEqual(samples(row), [])
        row["harness_descriptor"]["max_steps"] = 65
        self.assertEqual(samples(row), [])

    def test_outcome_is_not_a_prefix_feature(self):
        row = trajectory()
        original = samples(row)
        self.assertEqual(len(original),2)
        self.assertEqual([x["direct_credit"] for x in original],[True,False])
        self.assertEqual([x["remaining_inferences"] for x in original],[2,1])
        self.assertEqual(len(original[0]["features"]),14)
        row["labels"]["recoverable_exact"] = False
        row["status"] = "failed"
        changed = samples(row)
        self.assertEqual([x["features"] for x in changed],[x["features"] for x in original])
        self.assertEqual([x["direct_credit"] for x in changed],[False,False])

    def test_only_exact_manifest_edition_and_handle(self):
        row = trajectory()
        r = row["stages"][0]["verified_reads"][0]
        r["revision"] = 99
        self.assertEqual(len(samples(row)),1)
        r["revision"] = 1
        r["handle"] = 99
        self.assertEqual(len(samples(row)),1)
        r["handle"] = 1
        row["context_manifests"][0]["catalogue_rows"] = row["context_manifests"][0]["catalogue_rows"][1:]
        self.assertEqual(len(samples(row)),1)
        row["stages"][0]["events"][3]["parent"] = 99
        self.assertEqual(samples(row),[])

    def test_exclude_nonterminal_and_unidentified(self):
        for key,value in (("status","blocked"),("placement","omit"),("sdk_sha",None)):
            row = trajectory()
            row[key] = value
            self.assertEqual(samples(row),[])
        row = trajectory()
        row["stages"][0]["events"][-1]["kind"] = "jekRunFailed"
        self.assertEqual(samples(row),[])
        row = trajectory()
        row["stages"][0]["labels"]["completed"] = False
        self.assertEqual(samples(row),[])

    def test_repair_credit_requires_read_edit_final_verify(self):
        row = trajectory(True)
        self.assertEqual([x["direct_credit"] for x in samples(row)],[True,True])
        self.assertEqual([x["remaining_inferences"] for x in samples(row)],[5,3])
        a = row["stages"][0]["repair_actions"]
        a[-1]["final_snapshot_match"] = False
        self.assertEqual([x["direct_credit"] for x in samples(row)],[False,False])
        a[-1]["final_snapshot_match"] = True
        a[0]["end_line"] = 1
        self.assertEqual([x["direct_credit"] for x in samples(row)],[False,True])
        a[2]["ordinal"] += 1
        self.assertEqual(samples(row),[])

    def test_extended_repair_requires_four_joined_edit_chains(self):
        row = trajectory(True, extended=True)
        self.assertEqual([x["direct_credit"] for x in samples(row)],[True]*4)
        row["stages"][0]["labels"]["repair_verified_edit_count"] = 2
        self.assertEqual([x["direct_credit"] for x in samples(row)],[False]*4)
        row["stages"][0]["labels"]["repair_verified_edit_count"] = 4
        row["stages"][0]["labels"]["repair_target_count"] = 2
        self.assertEqual([x["direct_credit"] for x in samples(row)],[False]*4)

    def test_profile_requires_exact_sdk_and_family(self):
        row = trajectory()
        other = copy.deepcopy(row)
        other.update(trial_id="other",sdk_sha="e"*40)
        self.assertEqual(len(credit.datasets([row,other])),2)
        other["repetition_fold"] = (other["repetition_fold"]+1)%5
        with self.assertRaises(ValueError): credit.datasets([row,other])
        with self.assertRaises(ValueError): credit.datasets([row,row])

    def test_verified_publication_digest(self):
        row = trajectory()
        with tempfile.TemporaryDirectory() as td:
            p = Path(td)/"trace.jsonl.gz"
            p.write_bytes(gzip.compress((json.dumps(row)+"\n").encode()))
            expected = hashlib.sha256(p.read_bytes()).hexdigest()
            self.assertEqual(list(credit.checked_rows(p,expected)),[row])
            with self.assertRaises(ValueError): list(credit.checked_rows(p,"0"*64))


if __name__ == "__main__":
    unittest.main()
