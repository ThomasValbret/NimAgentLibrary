#!/usr/bin/env python3
"""Resume an already qualified current campaign using its original controller.

Run this file outside the frozen repository. It verifies existing evidence in
place, recovers the real Python executable identity, and passes only the chosen
project keys to the original controller. It never runs qualification tests or
rewrites their proofs. An explicit metadata adapter can correct the known cloud
digest format and records its separate provenance. The original controller
retains authorization, accounting, inference transport and publication.
"""
from __future__ import annotations

import sys

# Importing helpers from the old checkout must not create __pycache__ there.
sys.dont_write_bytecode = True

import argparse
from collections import deque
from contextlib import contextmanager
from dataclasses import dataclass, field
import importlib
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import runpy
import sqlite3
import stat
import subprocess
import tempfile
import time
from types import ModuleType, SimpleNamespace


OFFLINE_RECEIPTS = 148
PYTHON_NAME = re.compile(r"python(?:3(?:\.\d+)?[dt]?)?")
HEX256 = re.compile(r"[0-9a-f]{64}")
LEGACY_GATEWAY_SHA256 = "eb4dd3bd9adff608867feafbfcdfce1f42ee2b44fb7cddaa2575275a6688f5b9"
CLOUD_GATEWAY_SHA256 = "ecdacb427ce17da753823e763b1b078480b36ffcf4e2c1a61fbe5197bb785e0f"
CLOUD_ADAPTER_RECEIPT = "ollama-cloud-preflight-adapter-v1.json"


class ResumeError(Exception):
    """An actionable refusal containing no credential values."""


@dataclass
class ResumeInvocation:
    argv: list[str]
    environment: dict[str, str] = field(repr=False)
    receipts: int = OFFLINE_RECEIPTS
    stages: int = 0
    adapter: dict | None = None


def require(condition, message):
    if not condition:
        raise ResumeError(message)


def clean_revision(repo, env):
    """Read Git without hooks, optional index writes, logs or temporary files."""
    def git(*args):
        try:
            run = subprocess.run(
                ["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", *args],
                cwd=repo, env=dict(env, GIT_OPTIONAL_LOCKS="0"), stdin=subprocess.DEVNULL,
                capture_output=True, text=True, timeout=15, check=False)
        except (OSError, subprocess.SubprocessError):
            raise ResumeError("Cannot verify the original Git checkout.") from None
        require(run.returncode == 0, "Cannot verify the original Git checkout.")
        return run.stdout.strip()

    require(not git("status", "--porcelain", "--untracked-files=normal"),
            "The original checkout must be clean; keep this helper outside it.")
    revision = git("rev-parse", "HEAD")
    require(re.fullmatch(r"[0-9a-f]{40}", revision), "Invalid original Git revision.")
    return revision


@contextmanager
def original_modules(repo):
    names = ("campaign_credentials", "campaign", "campaign_plan", "campaign_live")
    previous = {name: sys.modules.pop(name) for name in names if name in sys.modules}
    old_path = sys.path[:]
    qa = repo / "scripts/qa"
    sys.path.insert(0, str(qa))
    try:
        modules = [importlib.import_module(name) for name in names]
        require(all(Path(module.__file__).resolve() == qa / (name + ".py")
                    for name, module in zip(names, modules)),
                "Campaign modules must come from the original checkout.")
        yield SimpleNamespace(credentials=modules[0], offline=modules[1],
                              plans=modules[2], live=modules[3])
    finally:
        for name in names:
            sys.modules.pop(name, None)
        sys.modules.update(previous)
        sys.path[:] = old_path


def existing_directory(path):
    require(not path.is_symlink() and path.is_dir(),
            "A required campaign directory is missing or is a symlink.")


@contextmanager
def existing_lock(output):
    """Use the already existing lock without creating or changing any file."""
    import fcntl
    existing_directory(output)
    require(not stat.S_IMODE(output.stat().st_mode) & 0o077,
            "The existing campaign output must retain its private permissions.")
    try:
        fd = os.open(output / ".lock", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        raise ResumeError("The existing campaign lock is missing or unsafe.") from None
    try:
        require(stat.S_ISREG(os.fstat(fd).st_mode), "The campaign lock is not a regular file.")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise ResumeError("The existing campaign is already in use.") from None
        yield
    finally:
        os.close(fd)


def shared_file_text(path, credentials):
    """Explicit override of uid/mode checks only; keep all read safety checks."""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(path, flags)
    except OSError:
        raise ResumeError("The specified key file cannot be opened safely.") from None
    try:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode), "The specified key file must be regular.")
        limit = credentials.MAX_KEY_FILE_BYTES
        require(info.st_size <= limit, "The specified key file exceeds the size limit.")
        with os.fdopen(fd, "rb", closefd=False) as stream:
            data = stream.read(limit + 1)
        require(len(data) <= limit, "The specified key file exceeds the size limit.")
        return data.decode("utf-8-sig")
    except (OSError, UnicodeError):
        raise ResumeError("The specified key file must be readable UTF-8 text.") from None
    finally:
        os.close(fd)


def selected_credentials(credentials, providers, key_file, allow_shared):
    names = [provider.upper() + "_API_KEY" for provider in providers]
    try:
        if not allow_shared:
            # The supplied file, not any inherited aliases, is the chosen source.
            return credentials.load_credentials(names, environ={}, key_file=key_file)
        values, section = credentials._parse_project(shared_file_text(key_file, credentials))
        require(all(name in values for name in names),
                "A required provider key is missing from the exact NimAgent section.")
        return credentials.ProjectCredentials(
            {name: credentials._validate_value(values[name], name, "NimAgent section") for name in names},
            {name: "file:" + section for name in names})
    except credentials.CredentialError as error:
        hint = " Use --allow-shared-key-file for the explicitly authorized shared source." if (
            not allow_shared and str(error) == "Credential file must be owner-only (0600 or 0400)") else ""
        raise ResumeError("Project credential selection failed: " + str(error) + hint) from None


def settings_arguments(settings, api):
    """Round-trip saved settings through the original settings constructor."""
    required = {"version", "providers", "models", "provider_budgets_usd_micros", "repetitions",
                "max_completion_tokens", "request_seconds", "job_seconds", "offline_timeout",
                "remote", "publish_branch"}
    require(set(settings) == required and settings["version"] == "current",
            "This helper supports the existing current campaign settings only.")
    providers = settings["providers"]
    require(isinstance(providers, list) and providers and len(set(providers)) == len(providers)
            and set(providers) <= {"openai", "ollama"}, "Invalid saved provider selection.")
    budgets = settings["provider_budgets_usd_micros"]
    require(isinstance(budgets, dict) and set(budgets) == set(providers)
            and all(type(value) is int and value > 0 for value in budgets.values()),
            "Invalid saved provider ceilings.")
    require(isinstance(settings["models"], list)
            and all(isinstance(value, str) for value in settings["models"]), "Invalid saved model panel.")
    require(all(type(settings[name]) is int and settings[name] > 0
                for name in ("repetitions", "max_completion_tokens", "request_seconds")),
            "Invalid saved integer settings.")
    require(all(type(settings[name]) in (int, float) and math.isfinite(settings[name])
                and settings[name] > 0 for name in ("offline_timeout", "job_seconds")),
            "Invalid saved deadlines.")
    require(all(isinstance(settings[name], str) and settings[name]
                for name in ("remote", "publish_branch")), "Invalid saved publication settings.")
    monetary = [f"{provider}:{budgets[provider] // 1000000}.{budgets[provider] % 1000000:06d}"
                for provider in providers]
    args = SimpleNamespace(**{key: value for key, value in settings.items()
                              if key not in {"provider_budgets_usd_micros", "offline_timeout"}},
                           provider_budget_usd=monetary, timeout=settings["offline_timeout"])
    require(api.plans.sha256(api.live.settings_from_args(args)) == api.plans.sha256(settings),
            "The original controller cannot reproduce the saved settings.")
    argv = ["--version", "current", "--providers", *providers]
    if settings["models"]:
        argv += ["--models", *settings["models"]]
    for spec in monetary:
        argv += ["--provider-budget-usd", spec]
    for setting, option in (("repetitions", "--repetitions"),
                            ("max_completion_tokens", "--max-completion-tokens"),
                            ("request_seconds", "--request-seconds"),
                            ("job_seconds", "--job-seconds"),
                            ("offline_timeout", "--timeout"), ("remote", "--remote"),
                            ("publish_branch", "--publish-branch")):
        # argparse leaves its integer defaults as integers, but an explicitly
        # supplied float option becomes 900.0/180.0. Their JSON hashes differ.
        if setting in {"job_seconds", "offline_timeout"} and type(settings[setting]) is int:
            require(settings[setting] == {"job_seconds": 900, "offline_timeout": 180}[setting],
                    "Saved integer deadlines cannot be reproduced by the original argument parser.")
            continue
        argv += [option, str(settings[setting])]
    # inventory_timeout was never frozen by this controller. Leave its original
    # default intact; it bounds inventory enumeration and changes no plan input.
    return argv


def passed_receipt(api, path, log, identity):
    # inspect_receipt deliberately repairs stale running receipts. Precheck
    # passed/code 0 so its mutating branch is unreachable in this helper.
    record = api.offline.read_json(path)
    require(record.get("status") == "passed" and type(record.get("returncode")) is int
            and record["returncode"] == 0, "Qualification contains a non-passed receipt.")
    return api.offline.inspect_receipt(path, log, identity)


def verify_offline(api, output, revision, settings, live_plan):
    root = output / "offline"
    for directory in (root, root / "receipts", root / "logs"):
        existing_directory(directory)
    require(api.offline.read_json(root / "owner.json") == {
        "protocol": api.offline.PROTOCOL, "repository": str(output / "sdk"), "sdk_sha": revision},
        "Offline ownership does not match the existing campaign.")
    plan = api.offline.read_json(root / "plan.json")
    commands = plan.get("commands")
    require(isinstance(commands, list) and len(commands) == OFFLINE_RECEIPTS,
            "The frozen offline plan must contain all 148 expected commands.")
    expected_plan = {"protocol": api.offline.PROTOCOL, "sdk_sha": revision,
            "toolchain": live_plan["toolchain"],
            "platform": {"system": platform.system(), "machine": platform.machine()},
            "timeout_seconds": settings["offline_timeout"], "commands": commands,
            "paid_requests": 0, "live_enabled": False}
    require(api.plans.sha256(plan) == api.plans.sha256(expected_plan), "Offline plan identity differs.")
    ids = [f"{index:04d}" for index in range(1, OFFLINE_RECEIPTS + 1)]
    require([job.get("id") for job in commands] == ids, "Offline command identities differ.")
    require({path.name for path in (root / "receipts").iterdir()} == {value + ".json" for value in ids},
            "An offline receipt is missing or unexpected.")
    rows = []
    for job in commands:
        require(isinstance(job.get("argv"), list) and job["argv"]
                and all(isinstance(value, str) for value in job["argv"]), "Invalid frozen command.")
        record = passed_receipt(api, root / "receipts" / (job["id"] + ".json"),
                                root / "logs" / (job["id"] + ".log"),
                                api.offline.receipt_identity(plan, job))
        if job.get("artifact"):
            require(isinstance(record.get("artifact_sha256"), str)
                    and HEX256.fullmatch(record["artifact_sha256"]), "Missing producer artifact hash.")
        rows.append({"id": job["id"], "status": "passed", "log_sha256": record["log_sha256"]})
    summary = api.offline.read_json(root / "summary.json")
    expected = {"protocol": api.offline.PROTOCOL, "plan_sha256": api.offline.digest(plan),
                "sdk_sha": revision, "expected": OFFLINE_RECEIPTS, "recorded": OFFLINE_RECEIPTS,
                "counts": {"passed": OFFLINE_RECEIPTS}, "complete": True, "source_clean": True,
                "qualified": True, "paid_requests": 0, "live_campaign_qualified": False, "receipts": rows}
    require(all(summary.get(key) == value for key, value in expected.items()),
            "Offline qualification summary is incomplete or inconsistent.")


def stage_commands(output, catalogue, python):
    sdk, worker = output / "sdk", output / "worker-bin/campaign-worker"
    commands = {
        "compile-worker": ["nim", "c", "-d:ssl", "--path:" + str(sdk / "src"),
            "--nimcache:" + str(output / "compiler-cache/worker"), "-o:" + str(worker),
            str(sdk / "tests/campaigns/self_service_worker.nim")],
        "worker-controls": [str(worker), "--self-test"],
        "worker-http-process-controls": [python, str(sdk / "tests/campaigns/test_self_service_worker.py"),
                                          "--worker", str(worker)],
    }
    require(catalogue.get("protocol") == "nimagent-self-service-worker/1",
            "This helper requires the original self-service HTTP controls.")
    if any(case["id"].startswith("code-") for case in catalogue["cases"]):
        gateway = output / "worker-bin/nimagent-confine"
        commands.update({
            "compile-confinement": ["nim", "c", "--path:" + str(sdk / "src"),
                "--nimcache:" + str(output / "compiler-cache/confinement"), "-o:" + str(gateway),
                str(sdk / "examples/comparison/confinement_cli.nim")],
            "oracle-controls": [python, str(sdk / "examples/comparison/verify.py"), "--preflight",
                "--gateway", str(gateway), "--receipts", str(output / "oracle-controls")],
        })
    return commands


def verify_evidence(api, repo, output, revision, settings, owner, env):
    sdk = output / "sdk"
    for directory in (sdk, output / "stages", output / "stage-logs", output / "worker-bin"):
        existing_directory(directory)
    require(clean_revision(sdk, env) == revision, "The existing SDK is not the frozen clean revision.")
    plan = api.offline.read_json(output / "plan.json")
    lanes = api.plans.lane_policies(settings["providers"], settings["models"],
                                  settings["provider_budgets_usd_micros"], settings["max_completion_tokens"])
    expected = api.plans.freeze_inputs(sdk_sha=revision, harness_sha=revision, version="current",
        catalogue=plan["catalogue"], lanes=lanes, repetitions=settings["repetitions"],
        budget_usd_micros=sum(settings["provider_budgets_usd_micros"].values()),
        request_seconds=settings["request_seconds"], job_seconds=settings["job_seconds"],
        toolchain=plan["toolchain"], binaries={"worker_sha256": api.offline.file_hash(output / "worker-bin/campaign-worker")},
        campaign_id=owner["campaign_id"], publication={"remote": settings["remote"], "branch": settings["publish_branch"]},
        provider_budgets=settings["provider_budgets_usd_micros"])
    expected["operator_sha"] = revision
    require(api.plans.sha256(plan) == api.plans.sha256(expected),
            "The original controller cannot reproduce the frozen live plan.")
    verify_offline(api, output, revision, settings, plan)
    commands = stage_commands(output, plan["catalogue"], "")
    require({path.name for path in (output / "stages").iterdir()} == {name + ".json" for name in commands},
            "A preflight stage receipt is missing or unexpected.")
    records = {}
    for name, argv in commands.items():
        record = api.offline.read_json(output / "stages" / (name + ".json"))
        command_hash = record.get("command_sha256") if argv[0] == "" else api.plans.sha256(argv)
        require(isinstance(command_hash, str) and HEX256.fullmatch(command_hash), "Invalid stage command identity.")
        records[name] = passed_receipt(api, output / "stages" / (name + ".json"),
            output / "stage-logs" / (name + ".log"),
            {"stage": name, "cwd": str(sdk), "command_sha256": command_hash})
    for name, binary in (("compile-worker", "campaign-worker"), ("compile-confinement", "nimagent-confine")):
        if name in records:
            require(records[name].get("artifact_sha256") == api.offline.file_hash(output / "worker-bin" / binary),
                    "A qualified preflight binary has changed.")
    preflight = api.offline.read_json(output / "preflight.json")
    require(preflight == {"plan_sha256": api.plans.sha256(plan),
        "offline_summary_sha256": api.offline.file_hash(output / "offline/summary.json"),
        "oracles_passed": True, "historical_offline_summary_sha256": None,
        "historical_rescore_sha256": api.offline.file_hash(output / "historical-rescore-v2.json"),
        "oracle_binary_sha256": api.offline.file_hash(output / "worker-bin/nimagent-confine") if "oracle-controls" in records else None,
        "paid_requests": 0}, "Preflight hash links do not match the qualified evidence.")
    ledger = output / "budget.sqlite3"
    active = (output / "summary.json").exists() or (
        (output / "receipts").is_dir() and any((output / "receipts").iterdir()))
    require(not ledger.is_symlink() and (ledger.is_file() or not active),
            "Existing live activity has no intact budget ledger; refusing a new budget.")
    if ledger.exists():
        verify_existing_budget(api, output, plan)
    return commands, records


def verify_existing_budget(api, output, plan):
    """Never let an empty/corrupt existing SQLite file become a fresh ledger."""
    path = output / "budget.sqlite3"
    require(not any(Path(str(path) + suffix).exists() for suffix in ("-journal", "-wal", "-shm")),
            "The existing budget has pending journal state; preserve it for separate recovery.")
    authorization = api.offline.read_json(output / "authorization.json")
    expected = {"protocol": api.plans.PROTOCOL, "plan_sha256": api.plans.sha256(plan),
                "provider_budgets_usd_micros": plan["provider_budgets_usd_micros"],
                "budget_usd_micros": plan["budget_usd_micros"], "max_posts": plan["max_posts"]}
    require(authorization == expected, "The existing budget authorization differs from the frozen plan.")
    try:
        db = sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True, timeout=1)
        try:
            record = db.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()
            db.execute("SELECT attempt_id FROM attempts LIMIT 1").fetchone()
            require(record is not None and json.loads(record[0]) == {
                "protocol": "nimagent-campaign-budget/1", "campaign_id": plan["campaign_id"],
                "plan_sha256": api.plans.sha256(plan), "authorization_sha256": api.plans.sha256(expected)},
                "The existing budget identity differs from this authorized campaign.")
        finally:
            db.close()
    except (sqlite3.Error, ValueError, TypeError):
        raise ResumeError("The existing budget is incomplete or unreadable; refusing a new budget.") from None


def python_candidates(repo, env, explicit=None, *, seconds=30, max_entries=1000000):
    """Bounded names-only discovery; preserve alias spellings before realpaths."""
    seen = set()

    def variants(path):
        for candidate in (os.path.abspath(path), os.path.realpath(path)):
            if candidate not in seen:
                seen.add(candidate)
                if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
                    yield candidate

    if explicit is not None:
        yield from variants(explicit)
        return
    yield from variants(sys.executable)
    home = Path(env.get("HOME", str(Path.home())))
    direct = [Path(path) for path in os.get_exec_path(env) if path]
    direct += [Path("/bin"), Path("/usr/bin"), Path("/usr/local/bin")]
    roots = [(path, 0) for path in direct]
    roots += [(path, 5) for path in (
        repo / ".venv", repo.parent / ".venv", home / ".venvs", home / ".virtualenvs",
        home / ".pyenv/versions", home / ".local/share/uv/python", home / ".cache/uv",
        home / ".venv", home / "venv", Path("/opt/venv"), Path("/opt/venvs"),
        Path("/opt/python"), Path("/usr/local/python"))]
    roots += [(Path(env[key]), 5) for key in ("VIRTUAL_ENV", "CONDA_PREFIX", "PYENV_ROOT", "UV_PYTHON_INSTALL_DIR")
              if env.get(key)]
    # Keep the earlier successful recovery's broad fallback: the original
    # interpreter may live below an arbitrary installation directory. Only
    # names/metadata are visited; only an exact digest match is ever executed.
    fallback = [(Path(path), 64) for path in
                ("/opt", "/root", "/home/work", "/tmp", "/usr/local", "/usr")]
    roots = deque(roots)
    deadline, entries = time.monotonic() + seconds, 0
    visited = set()
    broad = False
    while (roots or fallback) and entries < max_entries and time.monotonic() < deadline:
        if not roots:
            roots, fallback, broad = deque(fallback), [], True
            visited.clear()
        folder, depth = roots.popleft()
        if str(folder) in visited:
            continue
        visited.add(str(folder))
        try:
            with os.scandir(folder) as listing:
                for entry in listing:
                    entries += 1
                    if entries > max_entries or time.monotonic() >= deadline:
                        return
                    if PYTHON_NAME.fullmatch(entry.name):
                        yield from variants(entry.path)
                    if depth and entry.name not in (
                        {".git", "node_modules", "nimcache", "compiler-cache", "campaign-cache"} if broad else
                        {".git", "node_modules", "__pycache__", "site-packages", "share", "lib", "include"}):
                        if entry.is_dir(follow_symlinks=False):
                            roots.append((Path(entry.path), depth - 1))
        except OSError:
            continue


def recover_python(api, repo, output, commands, records, env, explicit=None):
    python_stages = {name: argv for name, argv in commands.items() if argv[0] == ""}

    def matches(path):
        return all(api.plans.sha256([path, *argv[1:]]) == records[name]["command_sha256"]
                   for name, argv in python_stages.items())

    for candidate in python_candidates(repo, env, explicit):
        if not matches(candidate):
            continue
        try:
            result = subprocess.run([candidate, "-B", "-I", "-S", "-c",
                "import json,sys; print(json.dumps(sys.executable))"], cwd=output,
                env=api.credentials.sanitized_environment(env), stdin=subprocess.DEVNULL,
                capture_output=True, text=True, timeout=5, check=False)
            actual = json.loads(result.stdout)
        except (OSError, subprocess.SubprocessError, ValueError):
            continue
        if result.returncode == 0 and isinstance(actual, str) and matches(actual):
            return candidate
    raise ResumeError("No available Python executable reproduces every saved Python stage identity; "
                      "provide the original alias with --python. No evidence was changed.")


def adapter_sources(repo):
    """Accept only the reviewed original/fixed pair, not arbitrary modules."""
    helper = Path(__file__).resolve()
    companion = helper.with_name("campaign_gateway.py")
    original = repo / "scripts/qa/campaign_gateway.py"
    require(helper != repo / "scripts/qa/campaign_resume.py"
            and not companion.is_symlink() and companion.is_file()
            and not original.is_symlink() and original.is_file(),
            "Extract the resume helper and its companion gateway outside the original checkout.")
    old_bytes, fixed_bytes = original.read_bytes(), companion.read_bytes()
    require(hashlib.sha256(old_bytes).hexdigest() == LEGACY_GATEWAY_SHA256,
            "This metadata adapter supports only the reviewed original gateway.")
    require(hashlib.sha256(fixed_bytes).hexdigest() == CLOUD_GATEWAY_SHA256,
            "The companion gateway does not match the reviewed cloud metadata correction.")
    return helper, companion, old_bytes, fixed_bytes


def adapter_provenance(repo, output, revision):
    helper, companion, old_bytes, fixed_bytes = adapter_sources(repo)
    plan = json.loads((output / "plan.json").read_text())
    digest = hashlib.sha256(json.dumps(plan, sort_keys=True, separators=(",", ":"),
                                       allow_nan=False).encode()).hexdigest()
    record = {"protocol": "nimagent-provider-preflight-adapter/1",
              "adapter": "ollama-cloud-digests/1", "plan_sha256": digest,
              "original_operator_sha": revision,
              "original_gateway_sha256": hashlib.sha256(old_bytes).hexdigest(),
              "adapter_gateway_sha256": hashlib.sha256(fixed_bytes).hexdigest(),
              "helper_sha256": hashlib.sha256(helper.read_bytes()).hexdigest(),
              "scope": "ollama_chat availability metadata at https://ollama.com/api",
              "inference_transport": "original", "qualification_receipts": "retained"}
    receipt = output / CLOUD_ADAPTER_RECEIPT
    require(not receipt.is_symlink(), "Metadata adapter provenance must not be a symlink.")
    if receipt.exists():
        require(json.loads(receipt.read_text()) == record,
                "Existing metadata adapter provenance differs; no evidence was changed.")
    return record


def record_adapter(output, record):
    """Create one atomic provenance record; never replace existing evidence."""
    target = output / CLOUD_ADAPTER_RECEIPT
    if target.exists():
        require(not target.is_symlink() and json.loads(target.read_text()) == record,
                "Existing metadata adapter provenance differs.")
        return
    fd, temporary = tempfile.mkstemp(prefix=".ollama-adapter-", dir=output)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(record, stream, sort_keys=True, indent=2, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.link(temporary, target, follow_symlinks=False)
        directory = os.open(output, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        os.unlink(temporary)


def install_cloud_preflight(original, fixed):
    """Replace metadata handling only; retain the exact original POST gateway."""
    original_preflight = original.preflight_availability
    def preflight(lane, api_key, timeout_seconds=30, _transport=None):
        selected = fixed.preflight_availability if (
            lane.get("protocol") == "ollama_chat"
            and lane.get("base_url") == "https://ollama.com/api") else original_preflight
        return selected(lane, api_key, timeout_seconds, _transport)
    original.preflight_availability = preflight


def run_adapter_controller(payload):
    """Fresh original Python process; no campaign/live import before runpy."""
    require(isinstance(payload, dict) and set(payload) == {"argv", "adapter"},
            "Invalid metadata adapter handoff.")
    argv = payload["argv"]
    require(isinstance(argv, list) and len(argv) > 5
            and all(isinstance(value, str) for value in argv)
            and argv[0] == sys.executable and argv[2] == "--live"
            and argv.count("--output") == 1 and "--new" not in argv
            and "--authorize-plan" not in argv,
            "Metadata adapter must retain the original Python and campaign invocation.")
    controller = Path(argv[1]).resolve()
    repo = controller.parents[2]
    require(controller == repo / "scripts/qa/campaign.py", "Invalid original controller path.")
    output = Path(argv[argv.index("--output") + 1])
    require(not output.is_symlink() and output.is_absolute(), "Invalid existing campaign output.")
    bootstrap_env = {name: os.environ[name] for name in ("PATH", "HOME", "LANG", "LC_ALL")
                     if name in os.environ}
    with existing_lock(output), existing_lock(output / "offline"):
        revision = clean_revision(repo, bootstrap_env)
        record = adapter_provenance(repo, output, revision)
        require(record == payload["adapter"], "Metadata adapter sources or plan changed during handoff.")
        owner = json.loads((output / "owner.json").read_text())
        require(owner.get("repository") == str(repo) and owner.get("operator_sha") == revision,
                "Metadata adapter ownership differs from the original campaign.")
        plan = json.loads((output / "plan.json").read_text())
        for name, command in stage_commands(output, plan["catalogue"], sys.executable).items():
            identity = hashlib.sha256(json.dumps(command, sort_keys=True, separators=(",", ":"),
                                                 allow_nan=False).encode()).hexdigest()
            saved = json.loads((output / "stages" / (name + ".json")).read_text())
            require(saved.get("command_sha256") == identity,
                    "Original Python stage identity changed during handoff.")
        helper, companion, old_bytes, fixed_bytes = adapter_sources(repo)
        record_adapter(output, record)
    names = ("campaign", "campaign_live", "campaign_gateway", "campaign_budget",
             "campaign_plan", "campaign_credentials")
    previous = {name: sys.modules.pop(name) for name in names if name in sys.modules}
    old_path, old_argv = sys.path[:], sys.argv[:]
    try:
        sys.path.insert(0, str(repo / "scripts/qa"))
        original = ModuleType("campaign_gateway")
        original.__file__ = str(repo / "scripts/qa/campaign_gateway.py")
        sys.modules["campaign_gateway"] = original
        exec(compile(old_bytes, original.__file__, "exec"), original.__dict__)
        fixed = ModuleType("_nimagent_cloud_metadata")
        fixed.__file__ = str(companion)
        exec(compile(fixed_bytes, str(companion), "exec"), fixed.__dict__)
        install_cloud_preflight(original, fixed)
        sys.argv = argv[1:]
        print("Applied the recorded Ollama cloud metadata adapter; original inference gateway retained.", flush=True)
        runpy.run_path(str(controller), run_name="__main__")
    finally:
        for name in names:
            sys.modules.pop(name, None)
        sys.modules.update(previous)
        sys.path[:], sys.argv[:] = old_path, old_argv
    return 0


def prepare_resume(repo, output, key_file, *, allow_shared=False, python=None, environ=None,
                   ollama_cloud_digests=False):
    require(os.name == "posix", "This recovery helper requires the original POSIX host.")
    source_env = dict(os.environ if environ is None else environ)
    bootstrap_env = {name: source_env[name] for name in ("PATH", "HOME", "LANG", "LC_ALL") if name in source_env}
    repo = Path(repo).resolve()
    require(not Path(output).is_symlink(), "The existing output must not be a symlink.")
    output = Path(output).resolve()
    key_file = Path(os.path.abspath(key_file))
    require(output != repo and repo not in output.parents, "Campaign evidence must stay outside the checkout.")
    revision = clean_revision(repo, bootstrap_env)
    try:
        with original_modules(repo) as api, existing_lock(output), existing_lock(output / "offline"):
            env = api.credentials.sanitized_environment(source_env)
            owner = api.offline.read_json(output / "owner.json")
            settings = api.offline.read_json(output / "settings.json")
            arguments = settings_arguments(settings, api)
            require(owner == {"protocol": api.plans.PROTOCOL, "repository": str(repo),
                "operator_sha": revision, "sdk_sha": revision, "campaign_id": owner.get("campaign_id"),
                "settings_sha256": api.plans.sha256(settings), "owned_paths": ["scratch", "compiler-cache", "worker-bin"]}
                and isinstance(owner.get("campaign_id"), str) and owner["campaign_id"],
                "Original repository, revision or settings differ from campaign ownership.")
            # Validate the chosen file before hashing large logs or searching interpreters.
            keys = selected_credentials(api.credentials, settings["providers"], key_file, allow_shared)
            commands, records = verify_evidence(api, repo, output, revision, settings, owner, env)
            interpreter = recover_python(api, repo, output, commands, records, source_env, python)
            require(clean_revision(repo, env) == revision, "The original source changed during validation.")
            env.update({"NIMAGENT_" + name: keys[name] for name in keys})
            adapter = adapter_provenance(repo, output, revision) if ollama_cloud_digests else None
            return ResumeInvocation([interpreter, str(repo / "scripts/qa/campaign.py"), "--live",
                "--output", str(output), "--key-file", str(key_file), *arguments], env,
                stages=len(records), adapter=adapter)
    except ResumeError:
        raise
    except Exception:
        # Do not let parsing/OS exceptions accidentally print values or raw data.
        raise ResumeError("Existing campaign data failed validation by its original controller; "
                          "no evidence was changed and no controller was started.") from None


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv and argv[0] == "--_ollama-cloud-bootstrap":
        try:
            require(len(argv) == 2, "Invalid metadata adapter handoff.")
            return run_adapter_controller(json.loads(argv[1]))
        except ResumeError as error:
            print("Resume refused: " + str(error), file=sys.stderr)
            return 2
        except (OSError, ValueError, KeyError, TypeError, IndexError):
            print("Resume refused: metadata adapter handoff failed validation.", file=sys.stderr)
            return 2
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--key-file", required=True, type=Path)
    parser.add_argument("--allow-shared-key-file", action="store_true",
                        help="Explicitly ignore only key-file uid/mode metadata; never change the file")
    parser.add_argument("--python", type=Path, help="Original Python executable/alias, if known")
    parser.add_argument("--ollama-cloud-digests", action="store_true",
                        help="Apply the reviewed cloud metadata correction from the companion gateway")
    parser.add_argument("--check-only", action="store_true", help="Verify without resuming or making provider requests")
    args = parser.parse_args(argv)
    try:
        invocation = prepare_resume(args.repo, args.output, args.key_file,
            allow_shared=args.allow_shared_key_file, python=args.python,
            ollama_cloud_digests=args.ollama_cloud_digests)
        print(f"Verified {invocation.receipts}/148 passed offline receipts and {invocation.stages} preflight stages. "
              "Helper launched zero tests and made zero provider requests.", flush=True)
        print("Original Python identity: " + invocation.argv[0], flush=True)
        if args.check_only:
            print("Check complete. Existing campaign evidence and budget are unchanged.", flush=True)
            return 0
        print("Resuming the original controller in the same output. Its 148 passed lines re-read receipts; "
              "valid tests are not relaunched. Saved plan approval and budget rules remain in force.", flush=True)
        command = invocation.argv
        if invocation.adapter is not None:
            command = [invocation.argv[0], str(Path(__file__).resolve()), "--_ollama-cloud-bootstrap",
                       json.dumps({"argv": invocation.argv, "adapter": invocation.adapter}, allow_nan=False)]
        os.execve(invocation.argv[0], command, invocation.environment)
    except ResumeError as error:
        print("Resume refused: " + str(error), file=sys.stderr)
        return 2
    except OSError:
        print("Resume refused: the original controller could not be started.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
