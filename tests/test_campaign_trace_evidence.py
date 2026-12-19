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
    def test_architecture_matrix(self):
        plan = c.build_plan("a"*40,dict(models=["gemma4:31b"],architectures=["react","review"],
            repetitions=5,catalogue_token_cap=2048,context_limit_tokens=65536,budget_usd_micros=1000000),{},"b"*64)
        self.assertEqual(len(plan["jobs"]),100)
        self.assertEqual(plan["max_posts"],1200)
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
                            "signal":"observed_read","source_uri":"PRIVATE_URI"}]}]}}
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
                self.assertEqual((staging/"3/catalogue-trajectories.jsonl.gz").exists(),depth=="3")
            with gzip.open(staging/"3/catalogue-trajectories.jsonl.gz","rt") as stream:
                text = stream.read()
            self.assertNotIn("PRIVATE_",text)
            row=json.loads(text)
            self.assertEqual(row["stages"][0]["verified_reads"][0]["ref"],row["context_manifests"][0]["references"][0]["ref"])
            self.assertEqual(row["architecture"],"react")
            self.assertEqual(row["stages"][0]["events"][-1]["reason"],"unclassified")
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

    def test_learning_never_crosses_architecture(self):
        rows=[]
        for repetition in range(1,11):
            for arch in ("react","review"):
                for arm in learn.ARMS:
                    rows.append(dict(provider="ollama",model="model",case="code",architecture=arch,
                        harness_sha="a"*40,harness_fingerprint="fixture",placement=arm,
                        repetition=repetition,repetition_fold=(repetition-1)%5,plan_sha256="plan",
                        labels=dict(strict_exact=arm==("omit" if arch=="react" else "decision_tail"),
                                    recoverable_exact=arm==("omit" if arch=="react" else "decision_tail")),
                        stages=[{"attempted":True}],context_manifests=[]))
        result=learn.train(rows)
        self.assertEqual(result["evaluation"]["strict_exact"]["ranked_successes"],20)
        self.assertEqual(result["reference_training"],"not_identifiable")
        self.assertEqual({x["profile"][3]:x["recommendations"][0]["placement"] for x in result["policy"]},
                         {"react":"omit","review":"decision_tail"})

if __name__=="__main__":
    unittest.main()
