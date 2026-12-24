"""Process-level lease protocol tests with no actual model or provider."""
import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
from campaign_resources import ResourcePool, ResourceUnavailable


@unittest.skipUnless(os.name == "posix", "POSIX resource helper")
class ResourceTests(unittest.TestCase):
    def test_check_grant_eof_and_no_credentials(self):
        with tempfile.TemporaryDirectory() as td:
            state = Path(td)
            helper = state / "helper"
            helper.write_text(f"#!{sys.executable}\n" + '''
import json, os, sys
assert "OLLAMA_API_KEY" not in os.environ
assert "NIMAGENT_OLLAMA_API_KEY" not in os.environ
assert sys.argv[3:5] == ["lease", "inference-ollama"]
if "--check" in sys.argv:
    print(json.dumps({"resource":"inference-ollama","capacity":2}))
else:
    print("granted", flush=True)
    sys.stdin.read()
''')
            helper.chmod(0o700)
            env = {"OMNITEST_LEASE_EXE":str(helper),"OMNITEST_LEASE_STATE":td,
                   "OLLAMA_API_KEY":"fixture","NIMAGENT_OLLAMA_API_KEY":"fixture"}
            pool = ResourcePool("inference-ollama",1,env)
            self.assertEqual(pool.check(),2)
            lease = pool.acquire(lambda: False)
            process = lease.process
            self.assertIsNone(process.poll())
            lease.release()
            lease.release()
            self.assertEqual(process.returncode,0)
            with self.assertRaises(ResourceUnavailable):
                pool.acquire(lambda: True)
            with self.assertRaises(ResourceUnavailable):
                ResourcePool("inference-ollama",1,{})

    def test_missing_pool_or_bad_protocol_refuses(self):
        with tempfile.TemporaryDirectory() as td:
            state=Path(td)
            helper=state/"helper"
            helper.write_text("#!/bin/sh\necho refused\nexit 2\n")
            helper.chmod(0o700)
            pool=ResourcePool("inference-ollama",1,
                {"OMNITEST_LEASE_EXE":str(helper),"OMNITEST_LEASE_STATE":td})
            with self.assertRaises(ResourceUnavailable):
                pool.check()
            with self.assertRaises(ResourceUnavailable):
                pool.acquire(lambda: False)
