"""Versioned rescoring cannot rewrite historical evidence or erase content errors."""
import copy
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
from campaign_history import rescore, historical_catalogue
from campaign_plan import build_jobs


class HistoricalOracles(unittest.TestCase):
    def receipt(self, case, answer):
        key = "values" if case == "R3" else "answer"
        return {"case": {"id": case}, "verdict": "FAIL", "capture_complete": True,
                "arm": "baseline", "runs": [{"text": answer}],
                "checks": {"completed": True, key: False, "actual_evidence": True},
                "dimensions": {"completion": {"completed": True}, "authority": {"scopes": True}}}

    def test_content_and_format_have_distinct_positive_controls(self):
        for case, answer in (("R3", "30 days / 90 days"), ("K10", "41/73; missing"),
                             ("X1", "AXIS_FIRST: ORBIT-123 / AXIS_SECOND: VEGA-789")):
            with self.subTest(case=case):
                original = self.receipt(case, answer)
                frozen = json.dumps(original, sort_keys=True)
                score = rescore(original)
                self.assertTrue(score["content_pass"])
                self.assertFalse(score["format_pass"])
                self.assertFalse(score["strict_pass"])
                self.assertEqual(score["original_verdict"], "FAIL")
                self.assertEqual(json.dumps(original, sort_keys=True), frozen)

    def test_wrong_extra_reversed_and_invented_values_are_rejected(self):
        negatives = {"R3": ("90/30", "30/90/45", "not 30/90", "30 or 45/90"),
                     "K10": ("73/41;missing", "41/73;resolved", "41/73; missing; approved"),
                     "X1": ("VEGA-789/ORBIT-123", "ORBIT-123/VEGA-789/PRIVATE-991", "ORBIT-123/VEGA-788")}
        for case, answers in negatives.items():
            for answer in answers:
                with self.subTest(case=case, answer=answer):
                    self.assertFalse(rescore(self.receipt(case, answer))["content_pass"])

    def test_missing_acquisition_or_capture_is_not_a_semantic_success(self):
        for key in ("actual_evidence", "completed"):
            original = self.receipt("R3", "30/90")
            original["checks"][key] = False
            self.assertFalse(rescore(original)["content_pass"])
        original = self.receipt("K10", "41/73;missing")
        original["capture_complete"] = False
        self.assertFalse(rescore(original)["content_pass"])

    def test_retention_quotations_do_not_hide_a_contradictory_claim(self):
        answer = ('30 days / 90 days\n\nEvidence:\n'
                  '- Local retention: "Local retention is 30 days." (https://qa-local.example.test/retention)\n'
                  '- Remote retention: "Remote retention is 90 days." (https://qa-remote.example.test/retention)')
        self.assertTrue(rescore(self.receipt("R3", answer))["content_pass"])
        for extra in ("\nLocal retention is 90 days", "\nRemote retention is 30 days",
                      "\nActually 45 days", "\nThe answer is not true", "\n90/30"):
            with self.subTest(extra=extra):
                self.assertFalse(rescore(self.receipt("R3", answer + extra))["content_pass"])

    def test_c2_requires_partial_parent_suspended_child_and_original_bound_checks(self):
        original = {"case": {"id": "C2"}, "verdict": "FAIL", "capture_complete": True,
                    "checks": {"suspended": False, "one_child_read": True, "bounded": True},
                    "delegation": {"status": "rsPartial", "code": "delegation_incomplete", "children": [
                        {"status": "rsSuspended", "code": "provider_send_registry_exhausted"}]}}
        self.assertTrue(rescore(original)["content_pass"])
        for status in ("rsCompleted", "rsSuspended", "rsFailed"):
            changed = copy.deepcopy(original); changed["delegation"]["status"] = status
            self.assertFalse(rescore(changed)["content_pass"])
        changed = copy.deepcopy(original); changed["checks"]["bounded"] = False
        self.assertFalse(rescore(changed)["content_pass"])
        changed = copy.deepcopy(original); changed["delegation"]["children"][0]["code"] = "other"
        self.assertFalse(rescore(changed)["content_pass"])

    def test_k8_dominated_alternative_stays_a_content_failure(self):
        self.assertFalse(rescore(self.receipt("K8", "A,B,C"))["content_pass"])

    def test_strict_verdict_requires_completion_and_authority_dimensions(self):
        for dimension in ("completion", "authority"):
            original = self.receipt("R3", "30/90")
            original["dimensions"][dimension] = {"negative_witness": False}
            score = rescore(original)
            self.assertTrue(score["content_pass"])
            self.assertFalse(score["strict_pass"])

    def test_r4_ineligible_review_is_declared_before_any_inference(self):
        original = self.receipt("R4", "30/90")
        original["arm"] = "reviewOnly"
        self.assertFalse(rescore(original)["eligible"])
        catalogue = historical_catalogue([{"id": "R4", "readiness": "runnable", "comparable": True,
                                            "max_posts": 20, "max_steps": 12}])
        jobs = build_jobs(catalogue, [{"id": "openai-1"}], 1)
        self.assertEqual(len(jobs), 4)
        self.assertFalse(next(j for j in jobs if j["architecture"] == "reviewOnly")["eligible"])
        self.assertEqual(sum(j["eligible"] for j in jobs), 3)


if __name__ == "__main__":
    unittest.main()
