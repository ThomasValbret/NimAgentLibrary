"""Model-free, adversarial and leakage controls for catalogue family transfer."""
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts/qa"))
import catalogue_family_transfer as f
from context_policy_placement import evaluate_tradeoffs


PLAN, SDK, NEUTRAL = "a"*64, "b"*40, "c"*64
OMIT, HANDOFF, SILENT = ("omit", "stable"), ("before_history", "handoff"), ("before_history", "recovery_only")
ARMS = (OMIT,HANDOFF,SILENT)


def blocks(language, family, choices, *, model="model", architecture="review", neutral=NEUTRAL,
           cost=True, edition=PLAN, arms=ARMS):
    case="catalogue-code-repair-"+language+"-"+family
    profile=("ollama",model,case,architecture,SDK,neutral,edition,PLAN,"lane")
    result=[]
    for i, outcomes in enumerate(choices):
        rows={a:{"status":"passed" if value else "failed",
                 "labels":{"strict_exact":bool(value),"recoverable_exact":bool(value),"authority":True},
                 "stages":[{"attempted":True}]} for a,value in zip(arms,outcomes)}
        cells={a:{"usage_complete":cost,"accounted_usd_micros":100-i*2-j*10,
                   "prompt_tokens":1000-j*100,"physical_posts":5-j}
               for j,a in enumerate(arms)}
        result.append(dict(arms=arms, rows=rows, cells=cells, profile=profile,
            verified_arms=set(arms), repetition=i+1, fold=i%5))
    return result


def report(rows):
    return dict(schema=f.INPUT_SCHEMA,status="observed",deployment="shadow_only",
        plan_sha256=PLAN,sdk_sha=SDK,**{label:evaluate_tradeoffs(rows,label) for label in f.LABELS})


def fold(result, family, model="model", arch="review"):
    return next(x for p in result["strict_exact"]["profiles"]
                if p["profile"][1:3]==[model,arch]
                for x in p["folds"] if x["held_out_family"]==family)


class TransferTests(unittest.TestCase):
    def test_autonomous_reports_transfer_only_with_the_same_task_contract(self):
        rows = (blocks("python","clamp-mission-report",[(0,1,0)]*6) +
                blocks("javascript","affine-mission-report",[(0,1,0)]*6) +
                blocks("python","threshold-mission-report",[(1,0,0)]*6) +
                blocks("python","clamp",[(1,0,0)]*6) +
                blocks("python","clamp-mission",[(1,0,0)]*6) +
                blocks("python","clamp-mission-report-delegate-roomy",[(1,0,0)]*6))
        strict = f.transfer(report(rows))["strict_exact"]
        self.assertEqual(strict["eligible_blocks"], 36)
        self.assertEqual(strict["scored_blocks"], 18)
        self.assertEqual(strict["abstained_blocks"], 18)
        profiles = {p["task_variant"]:p for p in strict["profiles"]}
        self.assertEqual(set(profiles), {"directed","mission","mission-report","mission-report-delegate-roomy"})
        test = next(x for x in profiles["mission-report"]["folds"] if x["held_out_family"]=="threshold")
        self.assertEqual(test["selected"], f.arm_definition(HANDOFF))
        self.assertEqual(test["training_families"], {"clamp":6,"affine":6})

    def fixture(self):
        return (blocks("python","affine",[(1,0,0)]*3)+
                blocks("typescript","affine",[(1,0,0)]*3)+
                blocks("python","clamp",[(0,1,0)]*3)+
                blocks("python","divide",[(0,1,0)]*3))

    def test_all_affine_languages_held_out_and_no_label_leakage(self):
        rows=self.fixture()
        res=f.transfer(report(rows))
        hold=fold(res,"affine")
        self.assertEqual(hold["selected"],f.arm_definition(HANDOFF))
        self.assertEqual(hold["training_families"],{"clamp":3,"divide":3})
        self.assertEqual(hold["test_blocks"],6)
        self.assertEqual(len(hold["held_out_cases"]),2)
        self.assertEqual(hold["outcomes"]["right_only"],6)
        # Change only held-out answers; the choice and training evidence
        # cannot change, but evaluation must.
        alt=(blocks("python","affine",[(0,1,1)]*3)+
             blocks("typescript","affine",[(0,1,1)]*3)+rows[6:])
        other=fold(f.transfer(report(alt)),"affine")
        self.assertEqual(hold["selected"],other["selected"])
        self.assertEqual(hold["training_scores"],other["training_scores"])
        self.assertEqual(other["outcomes"]["left_only"],6)

    def test_family_balancing_and_omit_tie(self):
        rows=(blocks("python","affine",[(0,1,0)]*12)+
              blocks("typescript","affine",[(0,1,0)]*12)+
              blocks("python","clamp",[(1,0,0)]*3)+
              blocks("python","divide",[(1,0,0)]*3)+
              blocks("python","threshold",[(1,0,0)]*3))
        hold=fold(f.transfer(report(rows)),"threshold")
        self.assertEqual(hold["selected"],f.arm_definition(OMIT))
        self.assertEqual([x["family_balanced_success"] for x in hold["training_scores"]],[2/3,1/3,0])
        tie=(blocks("python","affine",[(1,1,0)]*3)+
             blocks("python","clamp",[(1,1,0)]*3)+
             blocks("python","divide",[(0,0,0)]*3))
        self.assertEqual(fold(f.transfer(report(tie)),"divide")["selected"],f.arm_definition(OMIT))

    def test_architecture_model_and_harness_do_not_share_training(self):
        rows=self.fixture()+blocks("python","floor",[(1,0,0)]*8,architecture="metacognition")
        rows+=blocks("python","floor",[(1,0,0)]*8,model="other")
        rows+=blocks("python","floor",[(1,0,0)]*8,neutral="d"*64)
        rows+=blocks("python","floor",[(1,0,0)]*8,edition="e"*64)
        res=f.transfer(report(rows))
        self.assertEqual(fold(res,"affine")["training_families"],{"clamp":3,"divide":3})
        self.assertEqual(fold(res,"floor","other")["status"],"abstained")
        self.assertEqual(fold(res,"floor",arch="metacognition")["status"],"abstained")
        self.assertEqual(res["strict_exact"]["abstained_blocks"],32)

    def test_insufficient_or_zero_success_abstains_and_keeps_censoring(self):
        rows=blocks("python","affine",[(0,0,0)]*3)+blocks("python","clamp",[(0,0,0)]*3)
        rows+=blocks("python","divide",[(1,0,0)]*3)
        r=report(rows)
        r["strict_exact"]["planned_blocks"]+=4
        res=f.transfer(r)
        self.assertEqual(fold(res,"divide")["reason"],"no_observed_training_success")
        self.assertEqual(res["strict_exact"]["incomplete_blocks"],4)
        one=report(rows[:3])
        self.assertEqual(fold(f.transfer(one),"affine")["reason"],"insufficient_other_families")

    def test_usage_sign_unknown_and_both_success_separation(self):
        row=fold(f.transfer(report(self.fixture())),"affine")
        self.assertEqual(row["all_attempt_delta_vs_omit"]["accounted_usd_micros"],{"n":6,"sum":-60})
        self.assertEqual(row["both_success_delta_vs_omit"]["accounted_usd_micros"],{"n":0,"sum":None})
        self.assertEqual(row["all_attempt_delta_vs_omit"]["cached_prompt_tokens"],{"n":0,"sum":None})
        missing=blocks("python","affine",[(1,1,0)]*3,cost=False)+self.fixture()[6:]
        row=fold(f.transfer(report(missing)),"affine")
        self.assertEqual(row["all_attempt_delta_vs_omit"]["accounted_usd_micros"],{"n":0,"sum":None})
        self.assertEqual(row["outcomes"]["both_pass"],3)

    def test_malformed_pairs_coverage_or_profile_rejected(self):
        valid=report(self.fixture())
        for mutate in [
            lambda r:r["strict_exact"]["profiles"][0]["pairs"].pop(),
            lambda r:r["strict_exact"]["profiles"][0]["pairs"][0]["outcomes"].update(left_only=-1),
            lambda r:r["strict_exact"]["profiles"][0]["pairs"][0].update(observed_blocks=1),
            lambda r:r["strict_exact"]["profiles"][0]["pairs"][0]["all_attempt_delta_left_minus_right"][
                "cached_prompt_tokens"].update(sum=0),
            lambda r:r["strict_exact"]["profiles"].append(r["strict_exact"]["profiles"][0]),
            lambda r:r["strict_exact"].update(complete_blocks=0),
            lambda r:r["strict_exact"]["profiles"][0]["profile"].__setitem__(7,"d"*64),
        ]:
            with self.subTest(mutation=mutate):
                r=copy.deepcopy(valid)
                mutate(r)
                with self.assertRaises(ValueError):
                    f.transfer(r)
        # Corrupt only marginal agreement, while preserving pair totals.
        r=copy.deepcopy(valid)
        pair=r["strict_exact"]["profiles"][0]["pairs"][0]
        pair["outcomes"]={k:0 for k in f.OUTCOMES}
        pair["outcomes"]["both_pass"]=pair["observed_blocks"]
        with self.assertRaises(ValueError):
            f.transfer(r)

    def test_digest_cli(self):
        with tempfile.TemporaryDirectory() as td:
            p=Path(td)/"report.json"
            raw=json.dumps(report(self.fixture())).encode()
            p.write_bytes(raw)
            sha=hashlib.sha256(raw).hexdigest()
            cmd=[sys.executable,str(Path(f.__file__)),str(p),"--tradeoffs-sha256"]
            result=subprocess.run(cmd+[sha],capture_output=True,check=True)
            data=json.loads(result.stdout)
            self.assertEqual(data["tradeoffs_sha256"],sha)
            self.assertEqual(data["deployment"],"shadow_only")
            self.assertNotEqual(subprocess.run(cmd+["0"*64],capture_output=True).returncode,0)


if __name__=="__main__":
    unittest.main()
