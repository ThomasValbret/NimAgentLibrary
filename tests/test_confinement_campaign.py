"""Regression tests for the evidence reducer; no native provisioning required."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "confinement_campaign", Path(__file__).resolve().parents[1] /
    "scripts/qa/confinement_campaign.py")
campaign = importlib.util.module_from_spec(spec)
spec.loader.exec_module(campaign)


class EvidenceContract(unittest.TestCase):
    def test_completed_native_case(self):
        self.assertEqual(campaign.classify("[OK] live case\n", 0, ["live case"])["status"], "passed")

    def test_skip_cannot_pass_even_when_nim_prints_ok(self):
        for log in ("[SKIPPED] live case\n",
                    "NOT QUALIFIED: missing provisioning\n[OK] live case\n"):
            self.assertEqual(campaign.classify(log, 0, ["live case"])["status"], "not_qualified")

    def test_missing_case_nonzero_exit_and_duplicate_fail(self):
        for log, code in (("[OK] other\n", 0), ("[OK] live case\n", 1),
                          ("[FAILED] live case\n", 0),
                          ("[OK] live case\n[OK] live case\n", 0)):
            self.assertEqual(campaign.classify(log, code, ["live case"])["status"], "failed")

    def test_partial_provisioning_is_not_qualification(self):
        log = "NOT QUALIFIED: external file access canary absent\n[OK] live case\n"
        self.assertEqual(campaign.classify(log, 0, ["live case"])["status"], "not_qualified")

    def test_native_suite_plan_is_explicit(self):
        self.assertIn("disposable_shell", campaign.suite_plan("Linux"))
        self.assertIn("windows_network", campaign.suite_plan("Windows"))
        self.assertGreater(len(campaign.suite_plan("Windows")["candidate"]),
                           len(campaign.COMMON["candidate"]))
        with self.assertRaises(ValueError):
            campaign.suite_plan("Darwin")


if __name__ == "__main__":
    unittest.main()
