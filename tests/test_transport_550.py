"""Offline checks for the real-recipe output produced by Omnitest prepare."""
from contextlib import contextmanager
import copy
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "scripts" / "qa"), str(ROOT / "tests" / "campaigns")]
from campaign import campaign_lock
from campaign_budget import BudgetError, cost
from campaign_plan import sha256
from transport_550 import approved, publish
from transport_550_episode import Episode, interactive
from transport_550_fixture import ARG_SENTINEL, KEY_SENTINEL, REASON_SENTINEL, available, profile, simulated
from transport_550_omnicard import make_card
from transport_550_plan import ALIASES, BUDGET, CONTEXT, OUTPUT, RESERVES, build_plan, recipe
from transport_550_runner import BlockLedger, execute


class Transport550(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.output = Path(os.environ["C08A2_PREPARED_OUTPUT"]).resolve()
        cls.approval = sha256(json.loads((cls.output / "plan.json").read_bytes()))
        cls.kit, cls.plan = approved(cls.output, cls.approval)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.temp = Path(tmp.name)
        (self.temp / "worker").symlink_to(self.output / "worker", target_is_directory=True)

    def subset(self, *, phase="B", count=1):
        p = copy.deepcopy(self.plan)
        p["blocks"] = [b for b in p["blocks"] if b["id"].startswith("d-" if phase == "D" else "b-")][:count]
        ids = {j for block in p["blocks"] for j in block["jobs"]}
        p["jobs"] = [j for j in p["jobs"] if j["id"] in ids]
        return p

    def execute(self, plan, *, transport=simulated, lease=None):
        options = {} if lease is None else {"lease": lease}
        with campaign_lock(self.temp):
            return execute(self.kit, plan, self.temp, "f" * 64, KEY_SENTINEL,
                           profile(), available(), transport=transport, **options)

    def test_exact_budget_model_counters_and_scope(self):
        self.assertEqual(self.plan["posts_by_phase"], {"B": 192, "C": 96, "D": 48})
        self.assertEqual(self.plan["theoretical_max_usd_micros"], 6_909_084)
        self.assertEqual(self.plan["budget_usd_micros"], BUDGET)
        self.assertEqual([cost(self.plan["lanes"][i * 2], CONTEXT, OUTPUT) for i in range(4)], list(RESERVES))
        for i, model in enumerate(ALIASES):
            lanes = self.plan["lanes"][i * 2:i * 2 + 2]
            self.assertTrue(all(lane["model"] == model for lane in lanes))
            self.assertEqual(sum(lane["max_posts"] for lane in lanes), 84)
        wrong = profile()
        wrong[ALIASES[0]]["context"] = 1048576
        with self.assertRaisesRegex(ValueError, "rates_or_limits_require_new_plan"):
            build_plan("a" * 40, {}, {}, wrong)

    def test_authorization_manifest_and_card_shape(self):
        evidence = json.loads((self.output / "qualification.json").read_bytes())
        self.assertEqual(evidence["reserved_simulated_posts"], 336)
        self.assertEqual(evidence["simulated_accounted_usd_micros"], 6_909_084)
        self.assertEqual(evidence["model_calls"], 0)
        example = json.loads((ROOT / "docs/qa/transport_550/omnicard.example.json").read_bytes())
        self.assertEqual(example["recipe"], recipe())
        key_path = self.temp / "synthetic-absent"
        card = make_card(self.output, 550, self.approval, key_path)
        self.assertEqual(card["version"], self.plan["sdk_sha"])
        self.assertEqual((card["test_dir"], card["environment"], card["providers"], card["redo"]),
                         (True, "system", ["ollama"], False))
        command, = card["commands"]
        self.assertEqual(command[:3], ["python3", recipe()["runner"], "--live"])
        self.assertEqual(dict(zip(command[3::2], command[4::2])),
                         {"--output": str(self.output), "--authorize-plan": self.approval, "--key-file": str(key_path),
                          "--budget-usd": "8", "--profile": "pilot"})
        with self.assertRaisesRegex(ValueError, "plan_changed"):
            make_card(self.output, 550, "0" * 64, key_path)
        with self.assertRaisesRegex(ValueError, "unexpected_card_number"):
            make_card(self.output, 549, self.approval, key_path)
        alternate = self.temp / "alternate"
        shutil.copytree(self.output, alternate)
        with (alternate / "qualification.json").open("a") as out:
            out.write(" ")
        with self.assertRaisesRegex(Exception, "sealed artifact identity differs"):
            make_card(alternate, 550, self.approval, key_path)
        shutil.copyfile(self.output / "qualification.json", alternate / "qualification.json")
        with self.assertRaisesRegex(ValueError, "plan_moved_to_other_output"):
            make_card(alternate, 550, self.approval, key_path)
        with (alternate / "omnitest-recipe-kit.py").open("a") as out:
            out.write(" ")
        with self.assertRaisesRegex(ValueError, "recipe_kit_hash_changed"):
            make_card(alternate, 550, self.approval, key_path)

    def test_block_cap_and_existing_atomic_post_fences(self):
        plan = self.subset()
        plan["budget_usd_micros"] = RESERVES[0]
        seen = []
        report = self.execute(plan, transport=lambda *a: seen.append(a))
        self.assertEqual(seen, [])
        self.assertTrue(all(r["reason"] == "block_budget_refused" for r in report["receipts"]))
        ledger = BlockLedger(self.temp / "state" / "other.sqlite", self.plan, "f" * 64)
        job = self.plan["jobs"][0]
        attempt = ledger.reserve(job["id"], 1, "a" * 64)
        self.assertEqual(attempt["reserved_usd_micros"], RESERVES[0])
        with self.assertRaisesRegex(BudgetError, "attempt_already_reserved"):
            ledger.reserve(job["id"], 1, "a" * 64)

    def test_resume_crash_between_reservation_and_receipt(self):
        plan = self.subset(count=2)
        state = self.temp / "state"
        state.mkdir(mode=0o700)
        ledger = BlockLedger(state / "budget.sqlite", plan, "f" * 64)
        block = plan["blocks"][0]
        jobs = [ledger.jobs[key] for key in block["jobs"]]
        self.assertEqual(ledger.hold_block(block, jobs), "admitted")
        ledger.reserve(jobs[0]["id"], 1, "a" * 64)
        calls = []
        def observed(*args):
            calls.append(1)
            return simulated(*args)
        report = self.execute(plan, transport=observed)
        self.assertEqual([r["status"] for r in report["receipts"][:3]], ["indeterminate", "not_run", "not_run"])
        self.assertEqual(report["receipts"][0]["attempts"][0]["status"], "unknown")
        self.assertEqual(len(calls), 3)
        self.assertEqual(report, self.execute(plan, transport=lambda *a: self.fail("duplicate POST")))
        file = state / (jobs[0]["id"] + ".json")
        data = json.loads(file.read_bytes())
        data["receipt"]["effects"] = 42
        file.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "invalid_resume_receipt"):
            self.execute(plan, transport=lambda *a: self.fail("tampered resume sent a POST"))

    def test_d_cross_over_same_memory_and_redacted_publication(self):
        plan = self.subset(phase="D", count=2)
        upstream = []
        def observed(*args):
            upstream.append(json.loads(args[3]))
            return simulated(*args)
        report = self.execute(plan, transport=observed)
        for group in (upstream[:3], upstream[3:]):
            self.assertEqual(len(group[0]["messages"]), 1)
            keep, drop = sorted(copy.deepcopy(group[1:]), key=lambda b: "thinking" not in b["messages"][1])
            self.assertEqual(keep["messages"][1].pop("thinking"), REASON_SENTINEL)
            self.assertEqual(keep, drop)
            self.assertNotIn("id", drop["messages"][1]["tool_calls"][0])
            self.assertNotIn("tool_call_id", drop["messages"][2])
        self.assertNotEqual("thinking" in upstream[1]["messages"][1], "thinking" in upstream[4]["messages"][1])
        public = self.temp / "public"
        public.mkdir()
        with patch.dict(os.environ, {"OMNITEST_PROOF_DIR": str(public), "OMNITEST_PROOF_DEPTH": "3"}):
            publish(self.kit, self.temp, report)
        manifest = json.loads((public / "2" / "transport-550-manifest.json").read_bytes())
        for filename, entry in manifest["artifacts"].items():
            data = (public / str(entry["depth"]) / filename).read_bytes()
            self.assertEqual(sha256(json.loads(data)), entry["sha256_canonical"])
            for sentinel in (KEY_SENTINEL.encode(), REASON_SENTINEL.encode(), b"After its result", b"fixture:"):
                self.assertNotIn(sentinel, data)
        for path in (self.temp / "state").glob("*"):
            self.assertNotIn(REASON_SENTINEL.encode(), path.read_bytes())

    def test_transport_timeout_http_invalid_usage_and_truncation(self):
        for style in ("timeout", "http", "usage", "truncation", "wrong"):
            with self.subTest(style=style), tempfile.TemporaryDirectory(dir=self.temp) as directory:
                plan = self.subset()
                job = next(j for j in plan["jobs"] if j["arm"] == "sdk")
                job["case"] = "single"
                job["max_posts"] = 2
                ledger = BlockLedger(Path(directory) / "budget.sqlite", plan, "f" * 64)
                def outcome(*args):
                    if style == "timeout":
                        raise TimeoutError("fixture timeout")
                    status, raw = simulated(*args)
                    data = json.loads(raw)
                    if style == "http":
                        return 400, b"{}"
                    if style == "usage":
                        data["eval_count"] = None
                    if style == "truncation":
                        data["done_reason"] = "length"
                    if style == "wrong":
                        data["message"]["tool_calls"][0]["function"]["arguments"]["key"] = ARG_SENTINEL
                    return status, json.dumps(data).encode()
                episode = Episode(ledger, ledger.lanes[job["lane_id"]], job, KEY_SENTINEL,
                                  self.output / "worker" / "transport-550", transport=outcome)
                result, effects = interactive(episode)
                receipt = episode.receipt(result, effects)
                self.assertEqual(effects, 0)
                self.assertEqual(receipt["status"], {
                    "timeout": "indeterminate", "http": "incompatible", "usage": "indeterminate",
                    "truncation": "failed", "wrong": "failed"}[style])
                self.assertEqual(receipt["turns"][0]["post_ordinals"], [1])
                self.assertNotIn(ARG_SENTINEL, json.dumps(receipt))
                self.assertEqual(receipt["attempts"][0]["accounted_usd_micros"], RESERVES[0])

    def test_before_post_and_inactive_observers(self):
        for active in (False, True):
            with tempfile.TemporaryDirectory(dir=self.temp) as directory:
                plan = self.subset()
                job = next(j for j in plan["jobs"] if j["arm"] == "sdk")
                ledger = BlockLedger(Path(directory) / "budget.sqlite", plan, "f" * 64)
                episode = Episode(ledger, ledger.lanes[job["lane_id"]], job, KEY_SENTINEL,
                                  self.output / "worker" / "transport-550", transport=simulated, observe=active)
                result, effects = interactive(episode)
                self.assertEqual(result[0], "passed")
                self.assertEqual(effects, 0)
                self.assertEqual(len(ledger.attempts()), 1)
                self.assertIs(episode.frames[0]["structural_parity"], True)
        @contextmanager
        def unavailable():
            raise self.kit.Refusal("fixture lease unavailable")
            yield
        report = self.execute(self.subset(), transport=lambda *a: self.fail("sent without lease"),
                              lease=unavailable)
        self.assertTrue(all(r["reason"] == "resource_lease_unavailable" for r in report["receipts"]))
        self.assertEqual(report["budget"]["reserved_posts"], 0)

    def test_fenced_hold_and_model_identity(self):
        plan = self.subset()
        availability = available()
        availability[ALIASES[0]]["model_digest"] = "a" * 64
        report = execute(self.kit, plan, self.temp, "f" * 64, KEY_SENTINEL, profile(), availability,
                         transport=lambda *a: self.fail("served model drift"))
        self.assertTrue(all(r["reason"] == "model_identity_changed" for r in report["receipts"]))

    def test_exact_wire_guard_before_reservation(self):
        from transport_550_episode import body_for, message_for, post_native
        plan = self.subset()
        job = next(j for j in plan["jobs"] if j["arm"] == "native")
        state = self.temp / "state"
        state.mkdir(mode=0o700)
        ledger = BlockLedger(state / "budget.sqlite", plan, "f" * 64)
        lane = ledger.lanes[job["lane_id"]]
        episode = Episode(ledger, lane, job, KEY_SENTINEL, self.output / "worker" / "transport-550",
                          transport=lambda *a: self.fail("changed wire crossed gateway"))
        body = body_for(lane, message_for("direct"), None)
        episode.expected = copy.deepcopy(body)
        body["options"]["num_ctx"] -= 1
        with episode.gateway:
            self.assertIsNone(post_native(episode.gateway.endpoint, episode.gateway.token, body))
        self.assertEqual(ledger.attempts(), [])
        self.assertIs(episode.equal, False)
        self.assertEqual(episode.events[0]["stage"], "not_sent")

    def test_missing_reasoning_and_incompatible_think_are_distinct(self):
        p = self.subset(phase="D")
        def no_thinking(*args):
            status, data = simulated(*args)
            answer = json.loads(data)
            answer["message"].pop("thinking")
            answer["message"]["reasoning_content"] = REASON_SENTINEL
            return status, json.dumps(answer).encode()
        report = self.execute(p, transport=no_thinking)
        self.assertEqual(report["budget"]["reserved_posts"], 1)
        self.assertEqual([r["status"] for r in report["receipts"]], ["passed", "incompatible", "incompatible"])
        self.assertTrue(all(r["reason"] == "thinking_absent_or_empty" for r in report["receipts"][1:]))

    def test_false_profile_can_be_excluded_without_losing_baseline(self):
        settings = profile()
        settings[ALIASES[0]]["false"] = False
        report = execute(self.kit, self.subset(), self.temp, "f" * 64, KEY_SENTINEL,
                         settings, available(), transport=simulated)
        self.assertEqual(report["outcomes"]["B"], {"passed": 2})
        self.assertEqual(report["outcomes"]["C"], {"incompatible": 1})
        self.assertEqual(report["budget"]["reserved_posts"], 2)

    def test_wrong_approval_and_unattested_plan_stop_before_credentials(self):
        import subprocess
        key = self.temp / "key-never-read"
        args = [sys.executable, recipe()["runner"], "--live", "--output", str(self.output),
                "--profile", "pilot", "--budget-usd", "8", "--key-file", str(key)]
        for approval in (self.approval, "5" * 64):
            proc = subprocess.run(args + ["--authorize-plan", approval], capture_output=True, check=False, cwd=ROOT)
            self.assertEqual(proc.returncode, 2)
            self.assertIn(b"transport_550_refused", proc.stderr)
            self.assertNotIn(os.fsencode(key), proc.stderr)
