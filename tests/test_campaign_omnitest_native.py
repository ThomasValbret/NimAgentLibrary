"""Native-format bridge regressions; temporary Git/SQLite, no provider calls."""
import copy
import fcntl
import hashlib
import json
import os
from pathlib import Path
import signal
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
from campaign_budget import Ledger
from campaign_lineage import budget_snapshot
import campaign_live as live
from campaign_plan import freeze_inputs, lane_policies, sha256
import campaign_processes as processes
import omnitest_native as bridge
from test_campaign_context import catalogue

QA = str(Path(__file__).resolve().parents[1] / "scripts/qa")
WORKER = r'''
import argparse,json,urllib.request
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--job');p.add_argument('--output');a=p.parse_args()
j=json.loads(Path(a.job).read_text());Path(j['workspace']).mkdir(parents=True,exist_ok=True)
body={'model':j['model'],'messages':[{'role':'user','content':'local fixture'}],'stream':False}
if j['provider']=='openai':
    body['max_completion_tokens' if j['use_max_completion_tokens'] else 'max_tokens']=10
    body['service_tier']='default'
    if j['reasoning_effort']:body['reasoning_effort']=j['reasoning_effort']
    route='/chat/completions'
else:
    body['options']={'num_predict':10};route='/chat'
request=urllib.request.Request(j['base_url']+route,data=json.dumps(body).encode(),
    headers={'Authorization':'Bearer '+j['api_key'],'Content-Type':'application/json'})
with urllib.request.urlopen(request,timeout=3) as response: json.loads(response.read())
result={key:j[key] for key in ('job_id','case_id','architecture')}
result.update(protocol='nimagent-self-service-worker/1',status='passed',content_pass=True,format_pass=True,
    completion_pass=True,authority_pass=True,configured_before=[{'model':'react'}],configured_after=[{'model':'react'}],
    checks={'composition_policy':j['composition_policy'],'initial_corpus_sha256':j['corpus_sha256'],
        'updated_corpus_sha256':j['updated_corpus_sha256'],'context_limit_tokens':98304,
        'corpus_target_tokens':j['corpus_target_tokens'],'question_count':3,'completed_questions':3,
        'composer_document_limit':32,'quality_success':True,'citations_pass':True},
    metrics={'provider_posts':1,'inferences':1,'tool_calls':0,'usage_complete':True})
Path(a.output).write_text(json.dumps(result))
'''


def native_fixture_script():
    # This operator fixture invokes the real native ledger/gateway/executor.
    # The only injected boundary is upstream transport: no external socket is
    # opened. The worker itself uses genuine loopback HTTP in a separate PID.
    return f'''import argparse,json,sys
from pathlib import Path
sys.path.insert(0,{QA!r})
import campaign,campaign_live
from campaign_budget import Ledger
from campaign_gateway import Gateway
from campaign_plan import sha256
p=argparse.ArgumentParser();p.add_argument('--output');p.add_argument('--no-publish',action='store_true')
a,_=p.parse_known_args();output=Path(a.output)
if not (output/'fixture-loopback').exists(): raise SystemExit(130)
plan=json.loads((output/'plan.json').read_text());owner=json.loads((output/'owner.json').read_text())
worker=output/'fixture-worker';worker.write_text('#!'+sys.executable+'\\n'+{WORKER!r});worker.chmod(0o700)
keys={{'OPENAI_API_KEY':'synthetic-native-fixture-openai','OLLAMA_API_KEY':'synthetic-native-fixture-ollama'}}
def transport(method,url,headers,body,timeout):
    assert method=='POST'; payload=json.loads(body)
    with (output/'fixture-calls.jsonl').open('a') as stream:stream.write(json.dumps({{'model':payload['model']}})+'\\n')
    if 'openai.com' in url:
        reply={{'id':'fixture-'+str(sum(1 for _ in (output/'fixture-calls.jsonl').open())),
            'model':payload['model'],'service_tier':'default','choices':[{{'message':{{'role':'assistant','content':'fixture'}}}}],
            'usage':{{'prompt_tokens':2,'completion_tokens':1,'total_tokens':3}}}}
    else:reply={{'model':payload['model'],'done':True,'done_reason':'stop','message':{{'role':'assistant','content':'fixture'}},
        'prompt_eval_count':2,'eval_count':1}}
    return 200,json.dumps(reply).encode()
ledger=Ledger(output/'budget.sqlite3',plan,sha256(json.loads((output/'authorization.json').read_text())))
factory=lambda *args,**kw:Gateway(*args,**kw,_transport=transport)
records,summary=campaign_live.execute_jobs(plan,output,Path(owner['repository']),campaign.sanitized_environment(),
    worker,None,keys,ledger,factory)
raise SystemExit(0 if summary['qualified'] else 1)
'''


def write(path, value):
    path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    campaign.atomic_json(path, value)


def snapshot(root):
    return {str(path.relative_to(root)): (path.read_bytes(), path.stat().st_mtime_ns)
            for path in root.rglob("*") if path.is_file() and ".git" not in path.parts}


@unittest.skipUnless(sys.platform == "linux", "Linux identity and POSIX ownership protocol")
class NativeBridge(unittest.TestCase):
    def setUp(self):
        if hasattr(self, "persistent_root"):
            self.root = self.persistent_root
            self.root.mkdir(mode=0o700)
        else:
            self.temp = tempfile.TemporaryDirectory(prefix="omnitest-native-")
            self.addCleanup(self.temp.cleanup)
            self.root = Path(self.temp.name)
        self.old_umask = os.umask(0o077)
        self.addCleanup(os.umask, self.old_umask)
        self.repo = self.root / "operator"
        self.repo.mkdir()
        (self.repo / "scripts/qa").mkdir(parents=True)
        (self.repo / "scripts/qa/campaign.py").write_text(native_fixture_script())
        for args in (("init", "-q"), ("config", "user.name", "Fixture"), ("config", "user.email", "fixture@invalid"),
                     ("add", "."), ("commit", "-qm", "fixture")):
            subprocess.run(["git", *args], cwd=self.repo, check=True, capture_output=True)
        self.revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=self.repo, text=True).strip()
        self.parent = self.root / "campaigns/parent"
        self.parent.mkdir(parents=True, mode=0o700)
        (self.parent / ".lock").touch(mode=0o600)
        self.parent_plan = self.plan("parent", {"openai": 4000000, "ollama": 8000000})
        write(self.parent / "plan.json", self.parent_plan)
        write(self.parent / "owner.json", {"campaign_id": "parent", "sdk_sha": self.revision})
        auth = bridge.expected_authorization(self.parent_plan)
        write(self.parent / "authorization.json", auth)
        ledger = Ledger(self.parent / "budget.sqlite3", self.parent_plan, sha256(auth))
        write(self.parent / "summary.json", {"complete": True, "source_clean": True,
            "plan_sha256": sha256(self.parent_plan), "expected": 32, "recorded": 32,
            "budget": ledger.summary()})
        lineage = budget_snapshot(self.parent, {"openai": 4000000, "ollama": 8000000},
                                  allowance_id="openai-eur5-2026-12-13", inherit_providers={"openai", "ollama"})
        self.output = self.root / "campaigns/child"
        self.output.mkdir(mode=0o700)
        (self.output / ".lock").touch(mode=0o600)
        self.settings = {"version": "context", "providers": ["openai", "ollama"], "models": [],
            "provider_budgets_usd_micros": lineage["provider_budgets_usd_micros"], "repetitions": 2,
            "max_completion_tokens": 2048, "request_seconds": 120, "job_seconds": 900.0,
            "offline_timeout": 180.0, "remote": "origin", "publish_branch": "qa/live-campaigns", "budget_lineage": lineage}
        self.plan_value = self.plan("child", self.settings["provider_budgets_usd_micros"])
        self.plan_value.update(budget_lineage=lineage,
                              provider_budget_carryover_usd_micros=lineage["provider_budget_carryover_usd_micros"])
        self.owner = {"protocol": "nimagent-live-campaign/1", "repository": str(self.repo),
            "operator_sha": self.revision, "sdk_sha": self.revision, "campaign_id": "child",
            "settings_sha256": sha256(self.settings), "owned_paths": ["scratch", "compiler-cache", "worker-bin"]}
        write(self.output / "owner.json", self.owner)
        write(self.output / "settings.json", self.settings)
        write(self.output / "plan.json", self.plan_value)
        self.request = {"protocol": bridge.PROTOCOL, "operation": "plan", "request_id": "transport-1", "run_id": "run-1",
            "campaign_request_id": "nimagent-context-2026-12-13", "source_sha": self.revision,
            "plan_sha256": sha256(self.plan_value), "native_campaign_id": "child", "generation": 1,
            "idempotency_key": "run-1-plan-1", "parameters": dict(bridge.PARAMETERS), "publication_enabled": False,
            "execution": {"repository": str(self.repo), "python": sys.executable, "output": str(self.output)},
            "bindings": {
                "financial_parent": {"kind": "path", "path": str(self.parent)},
                "offline_evidence": {"kind": "path", "path": str(self.parent)},
                "credentials": {"kind": "credentials", "key_file": str(self.root / "absent-keys"),
                                "section": "nimagent", "allow_shared_key_file": True},
                "authorization": {"kind": "authorization", "path": str(self.root / "approval.json")},
                "budget_allowance": {"kind": "budget_allowance", "id": "openai-eur5-2026-12-13"}}}
        self.execution = {"protocol": "nimagent-invocation/1", "repository": str(self.repo),
            "operator_sha": self.revision, "python": sys.executable,
            "argv": bridge.native_arguments(self.request, self.repo, self.output, sys.executable, self.settings),
            "output": str(self.output)}
        write(self.output / "invocation.json", self.execution)

    def plan(self, identifier, budgets):
        value = freeze_inputs(sdk_sha=self.revision, harness_sha=self.revision, version="context",
            catalogue=catalogue(), lanes=lane_policies(["openai", "ollama"], [], budgets, 2048), repetitions=2,
            budget_usd_micros=sum(budgets.values()), request_seconds=120, job_seconds=900.0, toolchain={}, binaries={},
            publication={"remote": "origin", "branch": "qa/live-campaigns"}, campaign_id=identifier, provider_budgets=budgets)
        value["operator_sha"] = self.revision
        return value

    def call(self, operation, **extra):
        request = copy.deepcopy(self.request)
        request.update(operation=operation, request_id="transport-" + operation,
                       idempotency_key="run-1-" + operation + "-1")
        request.update(extra)
        return bridge.dispatch(request)

    def ownership(self, *, allowed=True):
        own = self.root / "ownership"
        own.mkdir(mode=0o700, exist_ok=True)
        paths = {key: str(own / key) for key in ("lock_path", "gate_path", "permit_path", "receipt_path")}
        for key in ("lock_path", "gate_path"):
            Path(paths[key]).touch(mode=0o600)
        write(Path(paths["permit_path"]), {key: self.request[key] for key in (*bridge.IDS, "generation")} | {"allowed": allowed})
        return paths

    def authorize(self):
        value = bridge.expected_authorization(self.plan_value)
        write(self.output / "authorization.json", value)
        return Ledger(self.output / "budget.sqlite3", self.plan_value, sha256(value))

    def complete(self, *, failed=1):
        ledger = self.authorize()
        rows = []
        for index, job in enumerate(self.plan_value["jobs"]):
            log = self.output / "logs" / (job["id"] + ".log")
            log.parent.mkdir(mode=0o700, exist_ok=True)
            log.write_text("synthetic offline outcome\n")
            row = {"protocol": "nimagent-live-campaign/1", "job_id": job["id"], "id": job["id"],
                "lane_id": job["lane_id"], "case_id": job["case_id"], "architecture": job["architecture"],
                "composition_policy": job["composition_policy"], "pair_id": job["pair_id"], "pair_position": job["pair_position"],
                "repetition": job["repetition"], "round": job["round"], "corpus_target_tokens": job["corpus_target_tokens"],
                "plan_sha256": sha256(self.plan_value), "status": "failed" if index < failed else "passed",
                "log_sha256": campaign.file_hash(log)}
            write(self.output / "receipts" / (job["id"] + ".json"), row)
            rows.append(row)
        live.write_summary(self.plan_value, self.output, rows, ledger.summary())

    def test_describe_is_keyless_and_does_not_inspect_native_output(self):
        before = snapshot(self.root)
        result = bridge.dispatch({"protocol": bridge.PROTOCOL, "operation": "describe", "request_id": "describe"})
        self.assertTrue(result["data"]["capabilities"]["no_publish"])
        self.assertEqual(snapshot(self.root), before)

    def test_completed_plan_status_reconcile_are_read_only_and_quality_failures_stay_qualified(self):
        self.complete()
        before = snapshot(self.root)
        with patch.object(live, "finish_publication", side_effect=AssertionError("publication")), \
             patch.object(live, "load_credentials", side_effect=AssertionError("keys")), \
             patch.object(Ledger, "__init__", side_effect=AssertionError("ledger migration")), \
             patch.object(live, "inspect_live_receipt", side_effect=AssertionError("receipt mutation")):
            for operation in ("plan", "status", "reconcile"):
                data = self.call(operation)["data"]
                self.assertEqual(data["status"]["execution"]["state"], "completed")
                self.assertTrue(data["status"]["harness"]["qualified"])
                self.assertEqual(data["status"]["results"]["counts"], {"failed": 1, "passed": 31})
                self.assertEqual(data["status"]["publication"]["state"], "disabled")
        self.assertEqual(snapshot(self.root), before)

    def test_local_scope_binds_exact_context_source_parent_allowance_and_publication(self):
        scope = {"schema_version": 1, "request_id": self.request["campaign_request_id"], "adapter": "nimagent",
            "parameters": bridge.PARAMETERS, "allowed_source_shas": [self.revision], "financial_parent": str(self.parent),
            "budget_allowance": "openai-eur5-2026-12-13", "max_posts": 384, "publication": False}
        write(self.root / "approval.json", scope)
        self.assertEqual(self.call("plan")["data"]["authorization"]["kind"], "local_scope")
        with self.assertRaisesRegex(bridge.ProtocolError, "authorization"):
            self.call("plan", publication_enabled=True)
        for key, value in (("max_posts", 385), ("allowed_source_shas", ["b" * 40]),
                           ("financial_parent", str(self.root)), ("request_id", "other-request")):
            invalid = dict(scope, **{key: value})
            write(self.root / "approval.json", invalid)
            with self.subTest(key=key), self.assertRaises(bridge.ProtocolError):
                self.call("plan")

    def test_existing_receipt_adopts_claimed_successor_without_a_new_budget_or_checkout(self):
        self.authorize()
        write(self.parent / "budget-successor.json", {"protocol": "nimagent-budget-continuation/1",
            "campaign_id": "child", "plan_sha256": sha256(self.plan_value)})
        execution = dict(self.request["execution"], output=str(self.root / "campaigns/would-be-new"))
        before = snapshot(self.root)
        data = self.call("plan", execution=execution)["data"]
        self.assertEqual(data["execution"]["repository"], str(self.repo))
        self.assertEqual(data["execution"]["output"], str(self.output))
        self.assertEqual(data["authorization"]["kind"], "existing_receipt")
        self.assertEqual(snapshot(self.root), before)

    def test_historical_python_path_is_proved_from_stage_hashes_or_refused(self):
        (self.output / "invocation.json").unlink()
        argv = [sys.executable, str(self.output / "sdk/tests/campaigns/test_self_service_context_http.py"),
                "--worker", str(self.output / "worker-bin/campaign-worker")]
        write(self.output / "stages/context-http-controls.json", {"command_sha256": sha256(argv),
            "cwd": str(self.output / "sdk"), "status": "passed"})
        self.assertEqual(self.call("plan")["data"]["execution"]["python"], sys.executable)
        argv[0] = "/missing/original-python"
        write(self.output / "stages/context-http-controls.json", {"command_sha256": sha256(argv),
            "cwd": str(self.output / "sdk"), "status": "passed"})
        with self.assertRaises(bridge.ProtocolError) as raised:
            self.call("plan")
        self.assertEqual(raised.exception.code, "original_interpreter_missing")

    def test_status_preserves_unknown_reservations_and_never_reconciles_running_receipt(self):
        ledger = self.authorize()
        job = self.plan_value["jobs"][0]
        reservation = ledger.reserve(job["id"], 1, "a" * 64)
        write(self.output / "receipts" / (job["id"] + ".json"), {"plan_sha256": sha256(self.plan_value),
            "job_id": job["id"], "status": "running", "pid": 99999999})
        before = snapshot(self.root)
        data = self.call("reconcile")["data"]
        self.assertEqual(data["status"]["execution"]["state"], "interrupted")
        self.assertTrue(data["recovery"]["allowed"])
        self.assertEqual(data["status"]["budget"]["reserved_posts"], 1)
        self.assertTrue(data["status"]["budget"]["unresolved_attempt_ids"])
        self.assertEqual(snapshot(self.root), before)

    def sleeper(self):
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(20)"],
                                   start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        def cleanup():
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)
        self.addCleanup(cleanup)
        return process

    def test_stop_stops_controller_and_independent_worker_and_preserves_ledger(self):
        ledger = self.authorize()
        job = self.plan_value["jobs"][0]
        ledger.reserve(job["id"], 1, "a" * 64)
        controller, worker = self.sleeper(), self.sleeper()
        state = bridge.bridge_dir(self.output, create=True)
        write(state / "controller.json", {"plan_sha256": sha256(self.plan_value), "process": processes.identity(controller.pid)})
        write(self.output / "receipts" / (job["id"] + ".json"), {"plan_sha256": sha256(self.plan_value),
            "job_id": job["id"], "status": "running", "pid": worker.pid, "process_identity": processes.identity(worker.pid)})
        budget_before = (self.output / "budget.sqlite3").read_bytes()
        data = self.call("stop")["data"]
        self.assertEqual(data["status"]["execution"]["state"], "paused")
        self.assertFalse(data["recovery"]["allowed"])
        self.assertEqual(data["status"]["execution"]["live_processes"], [])
        self.assertEqual((self.output / "budget.sqlite3").read_bytes(), budget_before)
        self.assertTrue(self.call("reconcile", resume_requested=True)["data"]["recovery"]["allowed"])

    def test_pid_reuse_identity_never_signals_an_unowned_process(self):
        worker = self.sleeper()
        record = processes.identity(worker.pid)
        record["start_ticks"] += 1
        self.assertFalse(processes.signal_owned(record, signal.SIGKILL))
        self.assertIsNone(worker.poll())
        job = self.plan_value["jobs"][0]
        receipt = self.output / "receipts" / (job["id"] + ".json")
        (self.output / "logs").mkdir(mode=0o700)
        write(receipt, {"plan_sha256": sha256(self.plan_value), "job_id": job["id"],
                        "status": "running", "pid": worker.pid, "process_identity": record})
        reconciled = live.inspect_live_receipt(receipt, job, self.plan_value, self.output)
        self.assertEqual(reconciled["status"], "indeterminate")
        self.assertIsNone(worker.poll())

    def test_legacy_active_worker_without_identity_cannot_be_stopped(self):
        self.authorize()
        worker = self.sleeper()
        job = self.plan_value["jobs"][0]
        write(self.output / "receipts" / (job["id"] + ".json"), {"plan_sha256": sha256(self.plan_value),
            "job_id": job["id"], "status": "running", "pid": worker.pid})
        with self.assertRaises(bridge.ProtocolError) as raised:
            self.call("stop")
        self.assertEqual(raised.exception.code, "stop_unproven")
        self.assertIsNone(worker.poll())

    def test_revoked_generation_fails_before_native_launcher(self):
        self.authorize()
        paths = self.ownership(allowed=False)
        with patch.object(bridge, "run_native", side_effect=AssertionError("launcher")), self.assertRaises(bridge.ProtocolError) as raised:
            self.call("start", ownership=paths)
        self.assertEqual(raised.exception.code, "ownership_revoked")

    def test_real_bridge_native_executor_loopback_resume_and_publication_are_idempotent(self):
        self.authorize()
        (self.output / "fixture-loopback").touch()
        data = self.call("start", ownership=self.ownership())["data"]
        self.assertEqual(data["status"]["results"]["counts"], {"passed": 32})
        self.assertTrue(data["status"]["harness"]["qualified"])
        calls = (self.output / "fixture-calls.jsonl").read_bytes()
        self.assertEqual(len(calls.splitlines()), 32)
        self.call("start", ownership=self.ownership())
        self.call("resume", ownership=self.ownership())
        self.assertEqual((self.output / "fixture-calls.jsonl").read_bytes(), calls)
        key_file = self.root / "absent-keys"
        key_file.write_text('NimAgentLibrary\nOPENAI_API_KEY=synthetic-native-fixture-openai\nOLLAMA_API_KEY=synthetic-native-fixture-ollama\n')
        exported = self.call("export")["data"]["export"]
        self.assertEqual(set(exported["files"]), {"plan.json", "receipts.json", "budget.json", "report.json", "manifest.json", "context-comparison.json"})
        frozen = {name: (self.output / "publication/bundle" / name).read_bytes() for name in exported["files"]}
        key_file.unlink()
        remote = self.root / "remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        subprocess.run(["git", "remote", "add", "origin", str(self.root / "unavailable.git")], cwd=self.repo, check=True)
        pending = self.call("publish", publication_enabled=True)["data"]["publication"]
        self.assertEqual(pending["state"], "pending")
        self.assertEqual((self.output / "fixture-calls.jsonl").read_bytes(), calls)
        subprocess.run(["git", "remote", "set-url", "origin", str(remote)], cwd=self.repo, check=True)
        result = self.call("publish", publication_enabled=True)["data"]["publication"]
        self.assertEqual(result["state"], "published")
        self.call("publish", publication_enabled=True)
        self.assertEqual((self.output / "fixture-calls.jsonl").read_bytes(), calls)
        self.assertEqual(frozen, {name: (self.output / "publication/bundle" / name).read_bytes() for name in exported["files"]})
        self.assertEqual(bridge.git_revision(self.repo), self.revision)
        (self.output / "publication/bundle/report.json").write_text('{"changed":true}\n')
        with self.assertRaises(bridge.ProtocolError):
            self.call("export")

    def test_worker_inherits_lifetime_lock_after_native_controller_crash(self):
        lock_path = self.root / "lifetime.lock"
        descriptor = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        pid_file = self.root / "worker.json"
        code = ("import sys,json;from pathlib import Path;sys.path.insert(0," + repr(QA) + ");import campaign;"
                "campaign.run_process([sys.executable,'-c','import time;time.sleep(20)'],cwd=" + repr(str(self.root)) +
                ",env=campaign.sanitized_environment(),log=Path(" + repr(str(self.root / "fd.log")) + "),timeout=20,"
                "started=lambda pid:Path(" + repr(str(pid_file)) + ").write_text(json.dumps({'pid':pid})))")
        controller = subprocess.Popen([sys.executable, "-B", "-c", code], pass_fds=(descriptor,), start_new_session=True,
            env=dict(os.environ, NIMAGENT_CAMPAIGN_LOCK_FD=str(descriptor)), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.close(descriptor)
        worker = None
        try:
            deadline = time.monotonic() + 5
            while not pid_file.exists() and time.monotonic() < deadline:
                time.sleep(0.02)
            self.assertTrue(pid_file.exists())
            worker = json.loads(pid_file.read_text())["pid"]
            os.killpg(controller.pid, signal.SIGKILL)
            controller.wait(timeout=5)
            probe = os.open(lock_path, os.O_RDWR)
            try:
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
            finally:
                os.close(probe)
        finally:
            if controller.poll() is None:
                os.killpg(controller.pid, signal.SIGKILL)
                controller.wait(timeout=5)
            if worker:
                try:
                    os.killpg(worker, signal.SIGKILL)
                except ProcessLookupError:
                    pass

    def test_native_completed_no_publish_never_finishes_publication_or_loads_keys(self):
        self.complete()
        with patch.object(live.offline, "ROOT", self.repo), \
             patch.object(live, "finish_publication", side_effect=AssertionError("push")), \
             patch.object(live, "load_credentials", side_effect=AssertionError("keys")):
            self.assertEqual(campaign.main(self.execution["argv"][2:] + ["--live", "--no-publish"]), 0)

    def test_protocol_errors_do_not_echo_secret_shaped_invalid_input(self):
        request = copy.deepcopy(self.request)
        request["parameters"]["secret"] = "fixture-secret-never-return"
        source, target = self.root / "request.json", self.root / "response.json"
        write(source, request)
        self.assertEqual(bridge.main(["--request", str(source), "--response", str(target)]), 2)
        self.assertNotIn("fixture-secret-never-return", target.read_text())
        self.assertEqual(json.loads(target.read_text())["error"]["code"], "invalid_request")


def create_inspection_fixture(destination):
    """Explicit developer fixture, all evidence synthetic, no native live call."""
    fixture = NativeBridge()
    fixture.persistent_root = Path(destination).absolute()
    fixture.setUp()
    fixture.complete()
    write(fixture.parent / "budget-successor.json", {"protocol": "nimagent-budget-continuation/1",
        "campaign_id": "child", "plan_sha256": sha256(fixture.plan_value)})
    key_file = fixture.root / "absent-keys"
    key_file.write_text('NimAgentLibrary\nOPENAI_API_KEY=synthetic-native-fixture-openai\nOLLAMA_API_KEY=synthetic-native-fixture-ollama\n')
    fixture.call("export")
    key_file.unlink()
    remote = fixture.root / "remote.git"
    subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
    subprocess.run(["git", "remote", "add", "origin", str(remote)], cwd=fixture.repo, check=True)
    write(fixture.root / "request.json", fixture.request)
    print(json.dumps({"request": str(fixture.root / "request.json"), "repository": str(fixture.repo),
        "output": str(fixture.output), "bridge": str(Path(bridge.__file__).resolve()),
        "source_sha": fixture.revision, "plan_sha256": sha256(fixture.plan_value), "native_campaign_id": "child"}))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--create-fixture":
        create_inspection_fixture(sys.argv[2])
    else:
        unittest.main()
