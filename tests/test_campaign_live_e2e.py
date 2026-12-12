"""Zero-paid rehearsal through worker HTTP, accounting, publication and cleanup.

This verifies the operator, not model quality. The upstream is a function that
returns a synthetic Chat Completions response; Git uses a controlled bare repo.
"""
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
import campaign_live as live
from campaign_budget import Ledger
from campaign_gateway import Gateway
from campaign_plan import PROTOCOL, sha256
from campaign_publication import (PublicationError, prepare_public_bundle, load_public_bundle,
                                  publish_bundle, cleanup_owned)


@unittest.skipUnless(os.name == "posix", "POSIX durable operator")
class ZeroPaidRehearsal(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="nimagent-live-rehearsal-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo, self.remote, self.output = (self.root / name for name in ("repo", "remote.git", "campaign"))
        self.repo.mkdir()
        self.env = campaign.sanitized_environment()
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Campaign fixture")
        self.git("config", "user.email", "fixture@invalid.test")
        (self.repo / "fixture").write_text("immutable source\n")
        self.git("add", "--", "fixture")
        self.git("commit", "-m", "Synthetic source")
        self.revision = self.git("rev-parse", "HEAD").strip()
        self.git("init", "--bare", str(self.remote))
        self.git("remote", "add", "origin", str(self.remote))
        self.git("push", "origin", "main")
        self.output.mkdir(mode=0o700)
        self.keys = {"OPENAI_API_KEY": "synthetic-private-upstream-credential-729"}
        self.calls = []
        self.response_status = 200
        self.worker = self.root / "worker"
        self.worker.write_text("#!" + sys.executable + "\n" + '''
import argparse,json,urllib.request,urllib.error
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--job');p.add_argument('--output');a=p.parse_args()
j=json.loads(Path(a.job).read_text()); success=False
Path(j['workspace']).mkdir(parents=True,exist_ok=True)
(Path(j['workspace'])/'private-capture.json').write_text(json.dumps({'synthetic_capture':'retained-for-audit'}))
body=json.dumps({'model':j['model'],'messages':[{'role':'user','content':'synthetic fixture'}],
                 'max_tokens':10,'stream':False,'service_tier':'default'}).encode()
request=urllib.request.Request(j['base_url']+'/chat/completions',data=body,
        headers={'Authorization':'Bearer '+j['api_key'],'Content-Type':'application/json'})
try:
    with urllib.request.urlopen(request,timeout=3) as response:
        payload=json.loads(response.read());success=payload['choices'][0]['message']['content']=='fixture'
except urllib.error.HTTPError:
    pass
r={k:j[k] for k in ('job_id','case_id','architecture')}
r.update(protocol='nimagent-self-service-worker/1',status='passed' if success else 'failed',
         content_pass=success,format_pass=success,completion_pass=success,authority_pass=True,
         configured_before=[{'model':j['architecture']}],configured_after=[{'model':j['architecture']}],
         oracle_version='fixture/1',metrics={'provider_posts':1,'inferences':1,'tool_calls':0,'usage_complete':True})
Path(a.output).write_text(json.dumps(r));print('synthetic HTTP worker finished')
''')
        self.worker.chmod(0o700)
        lane = {"id": "openai-1", "provider": "openai", "protocol": "openai_chat",
                "model": "synthetic-model", "base_url": "https://api.openai.com/v1",
                "service_tier": "default", "reasoning_effort": "", "use_max_completion_tokens": False,
                "max_posts": 2, "budget_usd_micros": 1000, "context_tokens_bound": 100,
                "max_completion_tokens": 10, "input_usd_micros_per_million": 1000000,
                "output_usd_micros_per_million": 1000000}
        self.plan = {"protocol": PROTOCOL, "version": "current", "campaign_id": "zero-paid-rehearsal",
                     "sdk_sha": self.revision, "harness_sha": self.revision, "lanes": [lane],
                     "budget_usd_micros": 1000, "provider_budgets_usd_micros": {"openai": 1000},
                     "max_posts": 2, "request_seconds": 2, "job_seconds": 5,
                     "publication": {"remote": "origin", "branch": "qa/rehearsal"},
                     "jobs": [{"id": f"{i:05d}", "lane_id": "openai-1", "case_id": "fixture",
                               "architecture": "react", "repetition": i, "round": i, "max_posts": 1}
                              for i in (1, 2)]}
        self.settings = {"version": "current"}
        live.claim_output(self.output, self.repo, self.revision, self.plan["campaign_id"], self.settings)
        campaign.atomic_json(self.output / "plan.json", self.plan)

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *args],
            cwd=self.repo, env=self.env, stderr=subprocess.DEVNULL, text=True)

    def upstream(self, method, url, headers, body, timeout):
        self.assertEqual(headers["Authorization"], "Bearer " + self.keys["OPENAI_API_KEY"])
        self.assertEqual(url, "https://api.openai.com/v1/chat/completions")
        self.assertEqual(method, "POST")
        self.calls.append(body)
        if self.response_status != 200:
            return self.response_status, b'{"error":"fixture rejected"}'
        return 200, json.dumps({"id": "synthetic-" + str(len(self.calls)), "model": "synthetic-model",
            "service_tier": "default", "choices": [{"message": {"role": "assistant", "content": "fixture"}}],
            "usage": {"prompt_tokens": 2, "completion_tokens": 1, "total_tokens": 3}}).encode()

    def run_jobs(self, ledger):
        factory = lambda *a, **kw: Gateway(*a, **kw, _transport=self.upstream)
        with contextlib.redirect_stdout(io.StringIO()):
            return live.execute_jobs(self.plan, self.output, self.repo, self.env,
                    self.worker, None, self.keys, ledger, factory)

    def ledger(self):
        auth = live.authorize(self.plan, self.output, sha256(self.plan))
        return Ledger(self.output / "budget.sqlite3", self.plan, auth)

    def test_completed_rehearsal_rejected_push_retry_and_owned_cleanup(self):
        ledger = self.ledger()
        records, summary = self.run_jobs(ledger)
        self.assertTrue(summary["complete"])
        self.assertEqual(summary["counts"], {"passed": 2})
        self.assertEqual(len(self.calls), 2)
        self.assertEqual(ledger.summary()["accounted_usd_micros"], 6)
        before = {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in (self.output / "receipts").iterdir()}
        self.run_jobs(ledger)
        self.assertEqual(len(self.calls), 2)
        self.assertEqual(before, {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in (self.output / "receipts").iterdir()})
        bundle = prepare_public_bundle(self.output, self.plan, records,
                    {"summary": ledger.summary(), "attempts": ledger.attempts()}, self.keys.values())
        # A non-repository destination refuses the first publication. It cannot
        # trigger an inference, and the same attested bundle remains available.
        self.git("remote", "set-url", "origin", str(self.root / "unavailable.git"))
        with self.assertRaises(PublicationError):
            publish_bundle(bundle, self.repo, branch="qa/rehearsal")
        self.git("remote", "set-url", "origin", str(self.remote))
        verified = publish_bundle(load_public_bundle(self.output), self.repo, branch="qa/rehearsal")
        for name in ("compiler-cache", "worker-bin"):
            (self.output / name).mkdir()
        cleanup_owned(self.output, ["scratch", "compiler-cache", "worker-bin"], verified)
        self.assertFalse((self.output / "scratch").exists())
        self.assertTrue((self.output / "budget.sqlite3").exists())
        for record in records:
            archive = self.output / "private-evidence" / (record["job_id"] + ".zip")
            self.assertEqual(campaign.file_hash(archive), record["private_evidence_sha256"])
            with zipfile.ZipFile(archive) as private:
                self.assertEqual(json.loads(private.read("private-capture.json")),
                                 {"synthetic_capture": "retained-for-audit"})
        public = json.loads((self.output / "publication/bundle/receipts.json").read_text())
        self.assertNotIn("retained-for-audit", json.dumps(public))
        self.assertEqual([row["private_evidence_sha256"] for row in public["receipts"]],
                         [row["private_evidence_sha256"] for row in records])
        self.assertEqual(self.git("rev-parse", "HEAD").strip(), self.revision)
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(len(self.calls), 2)
        for path in self.output.rglob("*"):
            if path.is_file() and path.suffix in {".json", ".log", ".md"}:
                self.assertNotIn(self.keys["OPENAI_API_KEY"].encode(), path.read_bytes())

    def test_auth_rejection_blocks_next_job_before_worker_launch(self):
        self.response_status = 401
        records, summary = self.run_jobs(self.ledger())
        self.assertEqual(len(self.calls), 1)
        self.assertEqual([r["status"] for r in records], ["blocked", "blocked"])
        self.assertEqual(records[0]["failure_class"], "auth")
        self.assertEqual(records[1]["failure_class"], "provider_credentials_rejected")
        self.assertFalse(summary["qualified"])

    def test_crash_after_complete_summary_resumes_publication_without_inference(self):
        ledger = self.ledger()
        self.run_jobs(ledger)
        key_file = self.root / "keys"
        key_file.write_text("NimAgentLibrary\nOPENAI_API_KEY=" + self.keys["OPENAI_API_KEY"] + "\n")
        key_file.chmod(0o600)
        for name in ("compiler-cache", "worker-bin"):
            (self.output / name).mkdir()
        live.finish_publication(self.output, self.repo, key_file)
        self.assertEqual(len(self.calls), 2)
        self.assertFalse((self.output / "scratch").exists())
        key_file.unlink()
        live.finish_publication(self.output, self.repo, key_file)
        self.assertEqual(len(self.calls), 2)

    def test_insufficient_provider_budget_blocks_without_contacting_upstream(self):
        self.plan["provider_budgets_usd_micros"]["openai"] = 1
        campaign.atomic_json(self.output / "plan.json", self.plan)
        records, summary = self.run_jobs(self.ledger())
        self.assertEqual(len(self.calls), 0)
        self.assertEqual(summary["counts"], {"blocked": 2})
        self.assertTrue(all(r["failure_class"] == "cost_limit_exhausted" for r in records))

    def test_auth_receipt_wins_over_malformed_worker_result(self):
        self.response_status = 401
        self.worker.write_text(self.worker.read_text().replace("Path(a.output).write_text(json.dumps(r))",
                                                             "Path(a.output).write_text('{}')"))
        records, _ = self.run_jobs(self.ledger())
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(records[0]["failure_class"], "auth")
        self.assertEqual(records[0]["status"], "blocked")
        self.assertEqual(records[1]["failure_class"], "provider_credentials_rejected")

    def test_unknown_physical_attempt_wins_over_later_local_budget_refusal(self):
        self.response_status = 503
        self.worker.write_text(self.worker.read_text().replace("except urllib.error.HTTPError:\n    pass",
            "except urllib.error.HTTPError:\n    try:\n        urllib.request.urlopen(request,timeout=3)\n    except urllib.error.HTTPError:\n        pass"))
        ledger = self.ledger()
        records, _ = self.run_jobs(ledger)
        self.assertEqual(len(self.calls), 2)  # one physical synthetic request per independent job
        self.assertTrue(all(r["status"] == "indeterminate" for r in records))
        self.assertTrue(all(r["failure_class"] == "transport" for r in records))
        self.assertEqual(len(ledger.attempts()), 2)
        before = len(self.calls)
        self.run_jobs(ledger)
        self.assertEqual(len(self.calls), before)


if __name__ == "__main__":
    unittest.main()
