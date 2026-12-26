"""Offline task wrapper and shard inventory regression (no provider traffic)."""
from contextlib import redirect_stderr
import io
import os
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import local_nimble
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import verify_shards


class OfflineNimbleTests(unittest.TestCase):
    def test_isolated_task_and_exit_code(self):
        dirs = []
        def execute(argv):
            self.assertEqual(argv[:3], ["nimble", "--offline", "--useSystemNim"])
            self.assertEqual(argv[4:], ["test"])
            directory = Path(argv[3].removeprefix("--nimbleDir:"))
            self.assertEqual((directory / "packages_official.json").read_text(), "[]\n")
            dirs.append(directory)
            return subprocess.CompletedProcess(argv, 7)
        with patch.object(local_nimble.subprocess, "run", side_effect=execute):
            self.assertEqual(local_nimble.run_task(["test"]), 7)
        self.assertEqual(len(dirs), 1)
        self.assertFalse(dirs[0].exists())

    def test_inventory_preserves_environment_and_multiplicity(self):
        def execute(argv, **kwargs):
            self.assertEqual(argv, [sys.executable, str(verify_shards.LOCAL_NIMBLE), "test"])
            self.assertEqual(kwargs["env"]["NIMAGENT_QA_LIST"], "1")
            self.assertEqual(kwargs["env"]["NIMAGENT_QA_SHARD_INDEX"], "2")
            self.assertEqual(kwargs["env"]["NIMAGENT_QA_SHARD_COUNT"], "4")
            return subprocess.CompletedProcess(argv, 0,
                "noise\nQA_COMMAND one\nQA_COMMAND one\nQA_COMMAND two\n")
        with patch.object(verify_shards.subprocess, "run", side_effect=execute):
            self.assertEqual(verify_shards.inventory("test", 2, 4), {"one": 2, "two": 1})

    def test_inventory_failure_exposes_diagnostic(self):
        out = io.StringIO()
        with patch.object(verify_shards.subprocess, "run",
                          return_value=subprocess.CompletedProcess(["nimble"], 1, "fixture diagnostic\n")):
            with redirect_stderr(out), self.assertRaises(subprocess.CalledProcessError):
                verify_shards.inventory("test", 0, 1)
        self.assertIn("fixture diagnostic", out.getvalue())


if __name__ == "__main__":
    unittest.main()
