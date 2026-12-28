"""Read-only reuse of an offline SDK qualification for a context campaign.

This is deliberately not a replacement 148-command execution receipt. Only
campaign infrastructure, documentation and the isolated code oracle may differ;
the SDK and its native tests must be identical. The current campaign Python
controls are executed separately. The caller still owes the current context
worker/oracle controls before authorizing any model request.
"""
from __future__ import annotations

from contextlib import contextmanager
import math
import os
from pathlib import Path
import platform
import re
import shutil

import campaign as offline
from campaign_credentials import sanitized_environment


PROTOCOL = "nimagent-context-offline-reuse/1"
OFFLINE_COMMANDS = 148
PYTHON_CONTROLS = ["python3", "-m", "unittest", "discover", "-s", "tests",
                   "-p", "test_campaign*.py"]
HEX256 = re.compile(r"[0-9a-f]{64}\Z")
HEX_REVISION = re.compile(r"[0-9a-f]{40}\Z")
SCOPE = ("context comparison: historical SDK qualification and refreshed campaign "
         "Python controls; current context worker controls remain required; "
         "this does not qualify the code oracle")


def require(condition, message):
    if not condition:
        raise offline.CampaignError("Offline reuse refused: " + message)


def existing_directory(path):
    path = Path(path).expanduser().absolute()
    require(not any(item.is_symlink() for item in (path, *path.parents)),
            "source and checkout directories must not traverse symlinks")
    require(path.is_dir(), "a required evidence or SDK directory is missing")
    return path.resolve()


def source_directory(path):
    source = existing_directory(path)
    # Accept either an offline campaign or a live campaign's offline child.
    if not (source / "plan.json").exists() or offline.read_json(source / "plan.json").get("protocol") != offline.PROTOCOL:
        source = existing_directory(source / "offline")
    return source


@contextmanager
def readonly_source_lock(source):
    """Share an already-existing lock, without creating or changing any file."""
    import fcntl
    path = source / ".lock"
    require(path.is_file() and not path.is_symlink(), "the source campaign lock is missing or unsafe")
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError:
            raise offline.CampaignError("Offline reuse refused: the source qualification is still active") from None
        yield
    finally:
        os.close(descriptor)


def clean_revision(checkout, env):
    # Git's status refresh must not rewrite the historical worktree's index.
    readonly_env = dict(env, GIT_OPTIONAL_LOCKS="0")
    return offline.clean_revision(checkout, readonly_env)


def normalized_inventory(commands, evidence):
    """Only the harness-owned, per-command compiler cache may be relocated."""
    require(isinstance(commands, list) and len(commands) == OFFLINE_COMMANDS,
            "the inventory must contain exactly 148 commands")
    result = []
    for index, command in enumerate(commands, 1):
        require(isinstance(command, dict) and set(command) == {"id", "argv", "dependencies", "artifact"},
                "the frozen command schema differs")
        job_id = f"{index:04d}"
        argv = command["argv"]
        require(command["id"] == job_id and isinstance(argv, list) and argv
                and all(isinstance(value, str) and value for value in argv),
                "a frozen command identity or argv is invalid")
        require(isinstance(command["dependencies"], list)
                and all(isinstance(value, str) and value in [item["id"] for item in result]
                        for value in command["dependencies"]),
                "a command dependency is invalid")
        artifact = command["artifact"]
        require(artifact is None or isinstance(artifact, str) and artifact
                and not Path(artifact).is_absolute() and ".." not in Path(artifact).parts,
                "a command artifact is invalid")
        normalized = list(argv)
        caches = [arg for arg in argv if arg.startswith("--nimcache")]
        if argv[:2] == ["nim", "c"]:
            expected_cache = "--nimcache:" + str(evidence / "compiler-cache" / job_id)
            require(caches == [expected_cache] and len(argv) > 2 and argv[2] == expected_cache,
                    "a compiler cache is not the exact campaign-owned path")
            normalized[2] = "--nimcache:<campaign>/compiler-cache/" + job_id
        else:
            require(not caches, "an unexpected compiler cache option is present")
        result.append(dict(command, argv=normalized))
    require(commands[-1] == {"id": "0148", "argv": PYTHON_CONTROLS,
                             "dependencies": [], "artifact": None},
            "the final command is not the campaign-only Python controls")
    require(all(command["argv"][0] == "nim" or command["argv"][0].startswith("build/")
                for command in commands[:-1]), "a non-native command precedes the Python controls")
    return result


def passed_receipt(path, log, identity):
    # Do not call inspect_receipt: its stale-running recovery branch writes.
    record = offline.read_json(path)
    require(all(record.get(key) == value for key, value in identity.items()),
            "a historical receipt identity differs: " + path.name)
    require(record.get("status") == "passed" and type(record.get("returncode")) is int
            and record["returncode"] == 0, "a historical command did not pass: " + path.name)
    elapsed = record.get("elapsed_seconds")
    require(elapsed is None or type(elapsed) in (int, float) and math.isfinite(elapsed) and elapsed >= 0,
            "a historical elapsed time is invalid")
    require(record.get("log_sha256") == offline.file_hash(log),
            "a historical test log is missing or modified: " + log.name)
    return record


def verify_source(source, env, versions, timeout):
    for child in ("receipts", "logs"):
        existing_directory(source / child)
    owner = offline.read_json(source / "owner.json")
    plan = offline.read_json(source / "plan.json")
    revision = plan.get("sdk_sha")
    require(isinstance(revision, str) and HEX_REVISION.fullmatch(revision), "the source SDK SHA is invalid")
    require(set(owner) == {"protocol", "repository", "sdk_sha"}
            and owner["protocol"] == offline.PROTOCOL and owner["sdk_sha"] == revision
            and isinstance(owner["repository"], str), "source ownership differs from its plan")
    require(isinstance(versions, dict) and set(versions) == {"nim", "nimble"}
            and all(isinstance(value, str) and value for value in versions.values()),
            "the current Nim/Nimble toolchain identity is incomplete")
    expected_plan = {"protocol": offline.PROTOCOL, "sdk_sha": revision, "toolchain": versions,
                     "platform": {"system": platform.system(), "machine": platform.machine()},
                     "timeout_seconds": timeout, "commands": plan.get("commands"),
                     "paid_requests": 0, "live_enabled": False}
    require(offline.digest(plan) == offline.digest(expected_plan),
            "the source plan, toolchain, platform or timeout differs")
    normalized = normalized_inventory(plan["commands"], source)
    ids = [job["id"] for job in plan["commands"]]
    for child, suffix in (("receipts", ".json"), ("logs", ".log")):
        require({item.name for item in (source / child).iterdir()} == {value + suffix for value in ids},
                "historical receipts or logs are missing or unexpected")
    rows, chain = [], []
    for job in plan["commands"]:
        receipt = source / "receipts" / (job["id"] + ".json")
        log = source / "logs" / (job["id"] + ".log")
        record = passed_receipt(receipt, log, offline.receipt_identity(plan, job))
        if job["artifact"]:
            require(isinstance(record.get("artifact_sha256"), str)
                    and HEX256.fullmatch(record["artifact_sha256"]), "a historical producer hash is absent")
        rows.append({"id": job["id"], "status": "passed", "log_sha256": record["log_sha256"]})
        chain.append({"id": job["id"], "receipt_sha256": offline.file_hash(receipt),
                      "log_sha256": record["log_sha256"]})
    summary = offline.read_json(source / "summary.json")
    expected = {"protocol": offline.PROTOCOL, "plan_sha256": offline.digest(plan), "sdk_sha": revision,
                "expected": OFFLINE_COMMANDS, "recorded": OFFLINE_COMMANDS, "counts": {"passed": OFFLINE_COMMANDS},
                "complete": True, "source_clean": True, "qualified": True, "paid_requests": 0,
                "live_campaign_qualified": False, "receipts": rows}
    require(all(key in summary and offline.digest(summary[key]) == offline.digest(value)
                for key, value in expected.items()), "the source qualification summary is incomplete or inconsistent")
    # Standalone offline campaigns have their own sdk child. A live/offline
    # owner points to the live SDK checkout instead.
    sdk = existing_directory(source / "sdk" if (source / "sdk").exists() else owner["repository"])
    require(clean_revision(sdk, env) == revision, "the historical SDK checkout changed revision")
    return {"source_path": str(source), "source_sdk_path": str(sdk), "source_sdk_sha": revision,
            "source_plan_sha256": offline.digest(plan), "source_plan_file_sha256": offline.file_hash(source / "plan.json"),
            "source_qualification_sha256": offline.file_hash(source / "summary.json"),
            "source_owner_sha256": offline.file_hash(source / "owner.json"),
            "source_receipt_chain_sha256": offline.digest(chain),
            "normalized_inventory_sha256": offline.digest(normalized)}


def without_campaign_task(source):
    """Conservatively remove one top-level campaign task, not adjacent Nim code."""
    lines = source.splitlines(keepends=True)
    starts = [index for index, line in enumerate(lines) if re.match(r"^task[ \t]+campaign[ \t]*,", line)]
    require(len(starts) == 1, "nimagent.nimble has no unique top-level campaign task")
    start = starts[0]
    end = start + 1
    while end < len(lines) and (not lines[end].strip() or lines[end][0].isspace()):
        end += 1
    return "".join(lines[:start]) + "<campaign-task>\n" + "".join(lines[end:])


def changed_sources(checkout, source_revision, revision, env):
    readonly_env = dict(env, GIT_OPTIONAL_LOCKS="0")
    for sha in (source_revision, revision):
        require(offline.git(checkout, "rev-parse", "--verify", sha + "^{commit}", env=readonly_env) == sha,
                "a required source commit is unavailable locally")
    raw = offline.git(checkout, "diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--name-only", "-z",
                      source_revision, revision, "--", env=readonly_env)
    paths = sorted(value for value in raw.split("\0") if value)
    for path in paths:
        allowed = (re.fullmatch(r"scripts/qa/campaign[^/]*\.py", path)
                   or re.fullmatch(r"tests/test_campaign[^/]*\.py", path)
                   or path.startswith(("tests/campaigns/", "docs/", ".github/")))
        if path == "nimagent.nimble":
            versions = [offline.capture(["git", "-c", "core.hooksPath=/dev/null", "show", sha + ":nimagent.nimble"],
                                        cwd=checkout, env=readonly_env) for sha in (source_revision, revision)]
            require(without_campaign_task(versions[0]) == without_campaign_task(versions[1]),
                    "nimagent.nimble changed outside task campaign")
            allowed = True
        elif path == "examples/comparison/verify.py":
            # Context-only scope: no code case is qualified through this helper.
            allowed = True
        require(allowed, "SDK, native tests, configuration or dependencies changed: " + path)
    return paths


def reuse_offline(checkout, output, env, revision, versions, source_path, timeout, inventory_timeout):
    """Verify historical 148 receipts, refresh Python controls, return derived hash.

    Refusal is explicit: this function never starts a replacement native suite.
    All source evidence is read only, including on failure or repeated calls.
    """
    require(type(timeout) in (int, float) and math.isfinite(timeout) and timeout > 0
            and type(inventory_timeout) in (int, float) and math.isfinite(inventory_timeout) and inventory_timeout > 0,
            "qualification deadlines must be finite and positive")
    checkout, output = existing_directory(checkout), existing_directory(output)
    source = source_directory(source_path)
    reuse = output / "offline-reuse"
    require(source != reuse and source not in reuse.parents and reuse not in source.parents,
            "new evidence would overlap the historical campaign")
    require(checkout != reuse and checkout not in reuse.parents, "new evidence must stay outside the checkout")
    clean_env = sanitized_environment(env)
    owner = {"protocol": PROTOCOL, "scope": "context-only", "checkout": str(checkout),
             "target_sdk_sha": revision, "source_path": str(source)}
    with offline.campaign_lock(reuse), readonly_source_lock(source):
        marker = reuse / "owner.json"
        if marker.exists():
            require(offline.read_json(marker) == owner, "the reuse directory belongs to another request")
        else:
            require(all(item.name == ".lock" for item in reuse.iterdir()), "the reuse directory has no matching owner")
            offline.atomic_json(marker, owner)
        pending = {"protocol": PROTOCOL, "scope": SCOPE, "target_sdk_sha": revision,
                   "source_path": str(source), "qualified": False, "paid_requests": 0,
                   "native_commands_executed": 0, "current_context_controls_required": True}
        offline.atomic_json(reuse / "summary.json", pending)
        require(clean_revision(checkout, clean_env) == revision, "the target SDK checkout changed revision")
        evidence = verify_source(source, clean_env, versions, timeout)
        changed = changed_sources(checkout, evidence["source_sdk_sha"], revision, clean_env)
        inventory = offline.test_inventory(checkout, reuse, clean_env, inventory_timeout)
        require(offline.digest(normalized_inventory(inventory, reuse)) == evidence["normalized_inventory_sha256"],
                "the native/Python command inventory changed")
        require(clean_revision(checkout, clean_env) == revision, "inventory enumeration changed the target SDK")
        interpreter = shutil.which(PYTHON_CONTROLS[0], path=clean_env.get("PATH", os.defpath))
        require(interpreter is not None, "python3 is unavailable")
        interpreter = Path(interpreter).resolve()
        python_identity = {"executable": str(interpreter), "sha256": offline.file_hash(interpreter),
                           "version": offline.capture([str(interpreter), "--version"], cwd=checkout, env=clean_env).strip()}
        plan = dict(evidence, protocol=PROTOCOL, scope=SCOPE, target_sdk_sha=revision,
                    toolchain=versions, platform={"system": platform.system(), "machine": platform.machine()},
                    timeout_seconds=timeout, changed_paths=changed, python=python_identity,
                    test_commands_to_run=[PYTHON_CONTROLS], paid_requests=0,
                    current_context_controls_required=True)
        offline.freeze_plan(reuse / "plan.json", plan)
        refreshed = offline.private_subdirectory(reuse / "python-controls")
        python_plan = {"protocol": offline.PROTOCOL, "sdk_sha": revision,
                       "purpose": "refresh campaign Python controls after context-only qualification reuse",
                       "reuse_plan_sha256": offline.digest(plan), "timeout_seconds": timeout,
                       "commands": [{"id": "0001", "argv": PYTHON_CONTROLS, "dependencies": [], "artifact": None}],
                       "paid_requests": 0, "live_enabled": False}
        offline.freeze_plan(refreshed / "plan.json", python_plan)
        code = offline.run_tests(python_plan, checkout, refreshed, clean_env,
                                source_check=lambda: clean_revision(checkout, clean_env) == revision)
        require(code == 0, "the refreshed campaign Python controls failed; inspect " + str(refreshed / "logs/0001.log"))
        require(verify_source(source, clean_env, versions, timeout) == evidence,
                "historical evidence changed during verification")
        summary = dict(pending, **evidence, qualified=True, source_clean=True, target_source_clean=True,
                       qualification_kind="verified-historical-SDK-plus-current-campaign-Python",
                       source_receipts_verified=OFFLINE_COMMANDS, native_commands_reused=OFFLINE_COMMANDS - 1,
                       native_commands_executed=0, changed_paths=changed, toolchain=versions,
                       platform=plan["platform"], plan_sha256=offline.digest(plan),
                       test_commands_run=[PYTHON_CONTROLS], python_controls_count=1,
                       python_controls_summary_sha256=offline.file_hash(refreshed / "summary.json"),
                       live_campaign_qualified=False)
        offline.atomic_json(reuse / "summary.json", summary)
        return offline.file_hash(reuse / "summary.json")
