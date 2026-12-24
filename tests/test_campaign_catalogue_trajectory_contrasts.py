"""Matched stage/trajectory contrasts, including censored and autonomous work."""
from pathlib import Path
import sys
import unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts/qa"))
import catalogue_trajectory_contrasts as c

OMIT=("omit","stable")
P=("before_decision","progressive")
ARMS=(OMIT,P)


def block(case, initial, whole, *, status=None, authority=None, rep=1):
    profile=("ollama","beam",case,"react","a"*40,"b"*64,"c"*64,"c"*64,"lane")
    rows={a:{"status":s,"labels":{"authority":auth,"strict_exact":w,"recoverable_exact":w},
        "stages":[{"stage":"initial","attempted":i is not None,"labels":{"strict_exact":i,"recoverable_exact":i}}]}
        for a,i,w,s,auth in zip(ARMS,initial,whole,status or ["passed","passed"],authority or [True,True])}
    return dict(cohort=("lane","beam",case,"react",131072,2048),profile=profile,
        arms=ARMS,rows=rows,verified_arms=set(ARMS),repetition=rep)


class TrajectoryContrastTests(unittest.TestCase):
    def test_same_support_disambiguates_first_request_and_full_trajectory(self):
        b=[block("catalogue-code-varied",[True,True],[True,False]),
           block("catalogue-code-varied",[False,True],[False,True],rep=2),
           block("catalogue-code-varied",[True,None],[True,False],rep=3),
           block("catalogue-code-varied",[True,True],[True,False],status=["passed","blocked"],rep=4)]
        # Third block has a verified attempt but missing initial verdict.
        b[2]["rows"][P]["stages"][0]["attempted"]=True
        report=c.evaluate(b,"strict_exact")
        self.assertEqual(report["planned_blocks"],4)
        self.assertEqual(report["complete_blocks"],3)
        self.assertEqual(report["cohorts"][0]["excluded"],{"unresolved_outcome":1})
        profile=report["profiles"][0]
        self.assertEqual(profile["initial_and_whole_blocks"],2)
        self.assertEqual(profile["initial_unobserved_blocks"],1)
        pair=profile["pairs"][0]
        self.assertEqual(pair["initial"],{"both_pass":1,"left_only":0,"right_only":1,"neither_pass":0})
        self.assertEqual(pair["whole_on_initial_support"],{"both_pass":0,"left_only":1,"right_only":1,"neither_pass":0})
        self.assertEqual(pair["whole_all_complete"]["left_only"],2)
        self.assertEqual(profile["initial_to_whole"][1]["initial_pass_whole_fail"],1)

    def test_single_external_request_is_not_a_single_inference(self):
        row=block("catalogue-code-repair-python-clamp",[True,False],[True,False])
        result=c.evaluate([row],"strict_exact")["profiles"][0]
        self.assertEqual(result["regime"],"autonomous_code_repair")
        self.assertEqual(result["external_requests"],1)
        self.assertIsNone(result["initial_and_whole_blocks"])
        self.assertIsNone(result["pairs"][0]["initial"])
        self.assertEqual(result["pairs"][0]["whole_all_complete"]["left_only"],1)

    def test_missing_authority_or_inconsistent_initial_labels_never_impute_stage(self):
        case="catalogue-documents-long"
        rows=[block(case,[True,True],[True,False],authority=[True,False]),
              block(case,[False,True],[True,True],rep=2)]
        result=c.evaluate(rows,"recoverable_exact")["profiles"][0]
        self.assertEqual(result["whole_complete_blocks"],2)
        self.assertEqual(result["initial_and_whole_blocks"],0)
        self.assertEqual(result["initial_unobserved_blocks"],2)
        self.assertEqual(result["regime"],"directed_document_8_requests")

if __name__ == "__main__": unittest.main()
