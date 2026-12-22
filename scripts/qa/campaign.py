#!/usr/bin/env python3
"""Prepare, qualify and run bounded SDK campaigns with durable receipts.

No arguments retains the complete offline qualification. --live adds the frozen
comparison, exact project keys, per-POST accounting and sanitized publication.
"""
from __future__ import annotations

import argparse
from collections import Counter
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shlex
import signal
import subprocess
import sys
import tempfile
import time
import uuid

from campaign_credentials import load_credentials, sanitized_environment

ROOT = Path(__file__).resolve().parents[2]
PROTOCOL = "nimagent-offline-campaign/1"
TERMINAL = {"passed", "failed", "invalid_output", "timeout", "interrupted", "indeterminate", "blocked", "launch_error"}
START_GATE = ("import os,sys; fd=int(sys.argv[1]); allowed=os.read(fd,1); os.close(fd); "
              "sys.exit(125) if allowed != b'1' else os.execvpe(sys.argv[2],sys.argv[2:],os.environ)")


class CampaignError(Exception):
    """An invalid prerequisite, plan or checkpoint; never a model failure."""


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def file_hash(path):
    if path.is_symlink() or not path.is_file():
        raise CampaignError("Missing or unsafe evidence file")
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def atomic_json(path, value):
    """Replace one private JSON record, fsyncing both the data and its directory."""
    if path.is_symlink():
        raise CampaignError("Refusing a symlink checkpoint")
    fd, temporary = tempfile.mkstemp(prefix=".checkpoint-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(value, stream, indent=2, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def read_json(path):
    if path.is_symlink():
        raise CampaignError("Refusing a symlink checkpoint")
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raise CampaignError("Unreadable or malformed checkpoint: " + path.name) from None
    if not isinstance(value, dict):
        raise CampaignError("Checkpoint must be an object: " + path.name)
    return value


def private_subdirectory(path):
    if path.is_symlink():
        raise CampaignError("Refusing a symlink campaign subdirectory")
    path.mkdir(mode=0o700, exist_ok=True)
    return path


@contextmanager
def campaign_lock(output):
    if os.name != "posix":
        raise CampaignError("This prequalification launcher currently requires Linux/POSIX")
    import fcntl
    if output.is_symlink():
        raise CampaignError("Campaign directory must not be a symlink")
    output.mkdir(parents=True, mode=0o700, exist_ok=True)
    if output.stat().st_mode & 0o077:
        raise CampaignError("Campaign directory must be private (mode 0700)")
    fd = os.open(output / ".lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise CampaignError("Another process owns this campaign") from None
        yield
    finally:
        os.close(fd)


def stop_group(process):
    """Stop only the process group created for this invocation, including children."""
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(process.pid, sig)
        except ProcessLookupError:
            break
        if sig == signal.SIGTERM:
            try:
                process.wait(timeout=0.5)
            except subprocess.TimeoutExpired:
                pass
    process.wait()


def run_process(argv, *, cwd, env, log, timeout, started=None, cancel_event=None):
    before = time.monotonic()
    code = None
    state = "launch_error"
    process = None
    gate_read = gate_write = None
    try:
        # Exclusive creation preserves the original log on accidental replay.
        with log.open("xb") as stream:
            if cancel_event is not None and cancel_event.is_set():
                stream.flush()
                os.fsync(stream.fileno())
                return {"status": "interrupted", "returncode": None, "elapsed_seconds": 0,
                        "log_sha256": file_hash(log)}
            if started:
                gate_read, gate_write = os.pipe()
                launch = [sys.executable, "-c", START_GATE, str(gate_read), *argv]
            else:
                launch = argv
            from campaign_processes import inherited_lock_fd, inherited_capacity_fds
            lifetime_fd = inherited_lock_fd()
            inherited = tuple(sorted(set(fd for fd in (gate_read, lifetime_fd, *inherited_capacity_fds())
                                         if fd is not None)))
            process = subprocess.Popen(launch, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                       stdout=stream, stderr=subprocess.STDOUT,
                                       start_new_session=True,
                                       pass_fds=inherited)
            try:
                if started:
                    os.close(gate_read)
                    gate_read = None
                    # The child cannot execute the test until its PID record is
                    # durable. If the launcher dies first, pipe EOF aborts it.
                    started(process.pid)
                    os.write(gate_write, b"1")
                    os.close(gate_write)
                    gate_write = None
                if cancel_event is None:
                    code = process.wait(timeout=timeout)
                    state = "passed" if code == 0 else "failed"
                else:
                    deadline = time.monotonic() + timeout
                    while not cancel_event.is_set():
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            raise subprocess.TimeoutExpired(argv, timeout)
                        try:
                            code = process.wait(timeout=min(.2, remaining))
                            state = "passed" if code == 0 else "failed"
                            break
                        except subprocess.TimeoutExpired:
                            continue
                    else:
                        state = "interrupted"
            except subprocess.TimeoutExpired:
                state = "timeout"
            except KeyboardInterrupt:
                state = "interrupted"
            finally:
                stop_group(process)
                stream.flush()
                os.fsync(stream.fileno())
    except FileExistsError:
        raise CampaignError("Existing log without a matching receipt; refusing replay") from None
    except OSError:
        # No raw exception/argv/environment; caller supplied commands contain no keys.
        state = "launch_error"
    finally:
        for descriptor in (gate_read, gate_write):
            if descriptor is not None:
                os.close(descriptor)
    return {"status": state, "returncode": code,
            "elapsed_seconds": round(time.monotonic() - before, 6),
            "log_sha256": file_hash(log) if log.is_file() else None}


def capture(argv, *, cwd, env, timeout=60):
    with tempfile.TemporaryDirectory(prefix="nimagent-preflight-") as temporary:
        log = Path(temporary) / "output.log"
        result = run_process(argv, cwd=cwd, env=env, log=log, timeout=timeout)
        if result["status"] != "passed":
            raise CampaignError("Prerequisite command failed (" + result["status"] + "): " + argv[0])
        return log.read_text(encoding="utf-8", errors="replace")


def git(repo, *args, env):
    return capture(["git", "-c", "core.hooksPath=/dev/null", *args], cwd=repo, env=env).strip()


def clean_revision(repo, env):
    if git(repo, "status", "--porcelain", "--untracked-files=normal", env=env):
        raise CampaignError("Commit or isolate source changes before freezing the campaign")
    return git(repo, "rev-parse", "HEAD", env=env)


def own_output(output, repo, revision):
    marker = output / "owner.json"
    identity = {"protocol": PROTOCOL, "repository": str(repo), "sdk_sha": revision}
    if marker.exists():
        if read_json(marker) != identity:
            raise CampaignError("Campaign directory belongs to another source or protocol")
    else:
        if any(path.name != ".lock" for path in output.iterdir()):
            raise CampaignError("Refusing a nonempty directory without a campaign ownership record")
        atomic_json(marker, identity)


def prepare_checkout(repo, revision, output, env):
    checkout = output / "sdk"
    if not checkout.exists():
        git(repo, "worktree", "add", "--detach", str(checkout), revision, env=env)
    elif checkout.is_symlink() or clean_revision(checkout, env) != revision:
        raise CampaignError("Campaign SDK checkout is not the frozen clean revision")
    return checkout


def test_inventory(checkout, output, env, timeout):
    """Use Nimble's actual full test list with an isolated, local-only package index."""
    cache_root = private_subdirectory(output / "compiler-cache").resolve()
    nimble_dir = output / "nimble"
    private_subdirectory(nimble_dir)
    packages = nimble_dir / "packages_official.json"
    if packages.is_symlink():
        raise CampaignError("Refusing a symlink package inventory")
    if not packages.exists():
        packages.write_text("[]\n", encoding="utf-8")
    inventory_env = dict(env, NIMAGENT_QA_LIST="1", NIMAGENT_QA_SHARD_COUNT="1",
                         NIMAGENT_QA_SHARD_INDEX="0")
    raw = capture(["nimble", "--nimbleDir:" + str(nimble_dir), "--offline",
                   "--useSystemNim", "--reject", "test"], cwd=checkout,
                  env=inventory_env, timeout=timeout)
    commands = []
    produced = {}
    source_commands = set()
    for line in raw.splitlines():
        if not line.startswith("QA_COMMAND "):
            continue
        try:
            argv = shlex.split(line[len("QA_COMMAND "):])
        except ValueError:
            raise CampaignError("Malformed command in the Nimble test inventory") from None
        if not argv or any(arg in {";", "&&", "||", "|", ">", "<"} for arg in argv):
            raise CampaignError("Test inventory requires explicit argv, not shell expressions")
        if tuple(argv) in source_commands:
            raise CampaignError("Duplicate Nimble test command")
        source_commands.add(tuple(argv))
        dependencies = []
        if argv[0].startswith("build/"):
            if argv[0] not in produced:
                raise CampaignError("Test binary has no preceding producer in this catalogue")
            dependencies = [produced[argv[0]]]
        artifact = next((arg[3:] for arg in argv if arg.startswith("-o:")), None)
        if artifact and (Path(artifact).is_absolute() or ".." in Path(artifact).parts):
            raise CampaignError("Test output must stay in the campaign checkout")
        job_id = f"{len(commands) + 1:04d}"
        if argv[:2] == ["nim", "c"]:
            # Keep each compiler cache private AND outside the SDK: discovery
            # tests traverse the checkout and count generated files in budgets.
            job_cache = private_subdirectory(cache_root / job_id)
            argv.insert(2, "--nimcache:" + str(job_cache))
        job = {"id": job_id, "argv": argv,
               "dependencies": dependencies, "artifact": artifact}
        commands.append(job)
        if artifact:
            produced[artifact] = job["id"]
    if not commands or len({tuple(job["argv"]) for job in commands}) != len(commands):
        raise CampaignError("Empty or duplicate Nimble test inventory")
    return commands


def freeze_plan(plan_file, plan):
    if plan_file.exists():
        if read_json(plan_file) != plan:
            raise CampaignError("Existing plan differs; choose --new or another output directory")
    else:
        atomic_json(plan_file, plan)


def process_group_alive(pid):
    if type(pid) is not int or pid <= 1:
        return False
    try:
        os.killpg(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def receipt_identity(plan, job):
    return {"protocol": PROTOCOL, "plan_sha256": digest(plan), "job_id": job["id"],
            "command_sha256": digest(job["argv"])}


def inspect_receipt(path, log, identity):
    receipt = read_json(path)
    if any(receipt.get(key) != value for key, value in identity.items()):
        raise CampaignError("Receipt identity mismatch: " + path.name)
    state = receipt.get("status")
    if state == "running":
        from campaign_processes import alive as owned_process_alive
        present = (owned_process_alive(receipt["process_identity"]) if isinstance(receipt.get("process_identity"), dict)
                   else process_group_alive(receipt.get("pid")))
        if present:
            raise CampaignError("An interrupted test process is still present; no automatic replay")
        # A crash is not a pass and never silently replays the uncertain command.
        if not log.exists():
            with log.open("x", encoding="utf-8") as stream:
                stream.write("The process was reserved but no log survived. Outcome indeterminate; not replayed.\n")
        receipt.update(status="indeterminate", returncode=None, log_sha256=file_hash(log))
        atomic_json(path, receipt)
    elif state not in TERMINAL:
        raise CampaignError("Unrecognized receipt status")
    state = receipt["status"]
    code = receipt.get("returncode")
    if (state in {"passed", "invalid_output"} and (type(code) is not int or code != 0) or
            state == "failed" and (type(code) is not int or code == 0) or
            state not in {"passed", "failed", "invalid_output"} and code is not None):
        raise CampaignError("Receipt status contradicts its process exit code")
    elapsed = receipt.get("elapsed_seconds")
    if elapsed is not None and (type(elapsed) not in (int, float) or not math.isfinite(elapsed) or elapsed < 0):
        raise CampaignError("Invalid elapsed time in receipt")
    expected_hash = receipt.get("log_sha256")
    if expected_hash is None or expected_hash != file_hash(log):
        raise CampaignError("Missing or modified test log: " + log.name)
    return receipt


def run_tests(plan, checkout, output, env, source_check=None):
    receipts_dir = output / "receipts"
    logs_dir = output / "logs"
    private_subdirectory(receipts_dir)
    private_subdirectory(logs_dir)
    expected = {job["id"] + ".json" for job in plan["commands"]}
    if any(path.name not in expected for path in receipts_dir.iterdir()):
        raise CampaignError("Unexpected receipt outside the frozen catalogue")
    records = {}
    # A previous successful summary is not a successful revalidation of its
    # receipts. Keep the current qualification false until every log is checked.
    write_summary(plan, output, records)
    interrupted = False
    for job in plan["commands"]:
        path, log = receipts_dir / (job["id"] + ".json"), logs_dir / (job["id"] + ".log")
        identity = receipt_identity(plan, job)
        interrupted_now = False
        if path.exists():
            record = inspect_receipt(path, log, identity)
            if job["artifact"] and record["status"] == "passed":
                artifact_hash = record.get("artifact_sha256")
                if (not isinstance(artifact_hash, str) or len(artifact_hash) != 64 or
                        any(char not in "0123456789abcdef" for char in artifact_hash)):
                    raise CampaignError("Missing or invalid producer artifact hash")
        else:
            failed_dependencies = [dep for dep in job["dependencies"] if records[dep]["status"] != "passed"]
            for dep in job["dependencies"]:
                if dep in failed_dependencies:
                    continue
                dependency = next(item for item in plan["commands"] if item["id"] == dep)
                artifact = checkout / dependency["artifact"]
                if not artifact.is_file() or file_hash(artifact) != records[dep].get("artifact_sha256"):
                    failed_dependencies.append(dep)
            if failed_dependencies:
                with log.open("x", encoding="utf-8") as stream:
                    stream.write("Blocked by an unsuccessful or missing producer: " + ", ".join(failed_dependencies) + "\n")
                record = dict(identity, status="blocked", returncode=None,
                              elapsed_seconds=0, log_sha256=file_hash(log))
            else:
                record = dict(identity, status="running", started_at=time.time(), pid=None)
                atomic_json(path, record)

                def started(pid):
                    record["pid"] = pid
                    from campaign_processes import identity as process_identity
                    record["process_identity"] = process_identity(pid)
                    atomic_json(path, record)

                record.update(run_process(job["argv"], cwd=checkout, env=env, log=log,
                                          timeout=plan["timeout_seconds"], started=started))
                interrupted_now = record["status"] == "interrupted"
                artifact = checkout / job["artifact"] if job["artifact"] else None
                if record["status"] == "passed" and artifact is not None:
                    if not artifact.is_file():
                        record["status"] = "invalid_output"
                        record["reason"] = "declared_output_missing"
                    else:
                        record["artifact_sha256"] = file_hash(artifact)
            atomic_json(path, record)
        records[job["id"]] = record
        print(f"[{len(records)}/{len(plan['commands'])}] {job['id']} {record['status']}: "
              + shlex.join(job["argv"]), flush=True)
        write_summary(plan, output, records)
        if interrupted_now:
            interrupted = True
            break
    source_clean = source_check() if source_check else True
    summary = write_summary(plan, output, records, source_clean=source_clean)
    return 130 if interrupted else (0 if summary["qualified"] else 1)


def write_summary(plan, output, records, source_clean=None):
    counts = dict(sorted(Counter(record["status"] for record in records.values()).items()))
    total = len(plan["commands"])
    summary = {"protocol": PROTOCOL, "plan_sha256": digest(plan), "sdk_sha": plan["sdk_sha"],
               "scope": "offline SDK test commands; individual native skips remain in logs",
               "expected": total, "recorded": len(records), "counts": counts,
               "complete": len(records) == total,
               "source_clean": source_clean,
               "qualified": source_clean is True and len(records) == total and counts.get("passed", 0) == total,
               "paid_requests": 0, "live_campaign_qualified": False,
               "receipts": [{"id": key, "status": record["status"],
                             "log_sha256": record.get("log_sha256")} for key, record in records.items()]}
    atomic_json(output / "summary.json", summary)
    return summary


def normalize_arguments(argv):
    # Nimble reconstructs custom-task flags as --name:value without a separator.
    return [arg.replace(":", "=", 1) if arg.startswith("--") and ":" in arg.split("=", 1)[0] else arg
            for arg in argv if arg != "--"]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--campaign-help", action="help", help="Show this help through Nimble")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--plan", action="store_true", help="Freeze and list all required offline commands")
    mode.add_argument("--offline", action="store_true", help="Run all offline commands (default)")
    mode.add_argument("--check-credentials", action="store_true", help="Check project key selection locally, without network")
    mode.add_argument("--close-incomplete", action="store_true",
                      help="Close a context campaign without replay or refunds, preserving its transferable remainder")
    parser.add_argument("--output", type=Path, help="Private durable campaign directory (outside the checkout)")
    parser.add_argument("--new", action="store_true", help="Use a new campaign directory; preserve previous evidence")
    parser.add_argument("--timeout", type=float, default=180, help="Deadline in seconds per test command")
    parser.add_argument("--inventory-timeout", type=float, default=60)
    parser.add_argument("--providers", nargs="+", choices=("openai", "ollama"))
    parser.add_argument("--key-file", type=Path, default=Path("/home/work/.sec/.yek"))
    parser.add_argument("--allow-shared-key-file", action="store_true",
                        help="Compatibility option; readable key files are accepted without changing their metadata")
    parser.add_argument("--live", action="store_true", help="Prepare and run the frozen real-provider comparison")
    parser.add_argument("--prepare", action="store_true", help="Prepare all live prerequisites with zero model calls")
    parser.add_argument("--publish-only", action="store_true", help="Retry a prepared sanitized publication with zero model calls")
    parser.add_argument("--no-publish", action="store_true", help="Retain private evidence without publishing, including an already complete campaign")
    parser.add_argument("--version", "--campaign-version", dest="version",
                        choices=("current", "v3", "context"), default="current",
                        help="Campaign revision; use --campaign-version:v3 through Nimble")
    parser.add_argument("--carry-budget-from", type=Path,
                        help="Continue the shared financial envelope of a completed live campaign")
    parser.add_argument("--budget-allowance",
                        help="Apply a named operator-approved available allowance once to this context lineage")
    parser.add_argument("--reuse-offline-from", type=Path,
                        help="Verify and reuse an unchanged SDK's completed offline evidence")
    parser.add_argument("--models", nargs="+", help="Frozen provider:model entries from the verified catalogue")
    parser.add_argument("--provider-budget-usd", action="append",
                        help="Set a cumulative ceiling within the preset or the predecessor's recorded authorization")
    parser.add_argument("--repetitions", type=int, default=2, help="Matched rounds using the same panel and shared ceilings")
    parser.add_argument("--max-completion-tokens", type=int, default=2048)
    parser.add_argument("--request-seconds", type=int, default=60)
    parser.add_argument("--job-seconds", type=float, default=900)
    parser.add_argument("--remote", default="origin")
    parser.add_argument("--publish-branch", default="qa/live-campaigns")
    parser.add_argument("--authorize-plan", help="Authorize exactly this printed SHA-256 without an interactive prompt")
    args = parser.parse_args(normalize_arguments(sys.argv[1:] if argv is None else argv))
    if args.publish_only and args.no_publish:
        parser.error("--publish-only and --no-publish cannot be combined")
    if any(not math.isfinite(value) or value <= 0 for value in (args.timeout, args.inventory_timeout)):
        parser.error("Timeouts must be finite and positive")
    os.umask(0o077)
    if args.close_incomplete:
        if args.output is None or args.live or args.prepare or args.new or args.publish_only:
            parser.error("--close-incomplete needs --output and cannot be combined with launch, prepare, new or publish modes")
        from campaign_close import close_incomplete
        summary = close_incomplete(args.output, sanitized_environment())
        print(json.dumps({key: summary[key] for key in ("campaign_id", "complete", "qualified", "counts", "closed_without_replay")}, indent=2))
        print("Closed without model calls, replay or refunds. Continue this completed ledger with --carry-budget-from.")
        return 0
    if args.check_credentials:
        keys = load_credentials([provider.upper() + "_API_KEY" for provider in (args.providers or ["openai"])],
                                key_file=args.key_file, allow_shared_file=args.allow_shared_key_file)
        print(json.dumps({"project": "nimagent", "available": sorted(keys),
                          "sources": dict(keys.sources), "network_requests": 0}, indent=2))
        return 0
    if args.live or args.prepare or args.publish_only or args.version != "current" or args.budget_allowance:
        from campaign_live import main as live_main
        return live_main(args)
    # No credential file is opened on either --plan or --offline.
    env = sanitized_environment()
    repo = ROOT.resolve()
    revision = clean_revision(repo, env)
    state_root = Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state")))
    output = args.output or state_root / "nimagent/campaigns" / ("offline-" + revision[:12])
    if args.new:
        output = output.with_name(output.name + "-" + uuid.uuid4().hex[:12])
    if output.is_symlink():
        raise CampaignError("Campaign directory must not be a symlink")
    output = output.resolve()
    if output == repo or repo in output.parents:
        raise CampaignError("Keep campaign evidence outside the source checkout")
    with campaign_lock(output):
        own_output(output, repo, revision)
        checkout = prepare_checkout(repo, revision, output, env)
        versions = {name: capture([name, "--version"], cwd=checkout, env=env).strip()
                    for name in ("nim", "nimble")}
        commands = test_inventory(checkout, output, env, args.inventory_timeout)
        if clean_revision(checkout, env) != revision:
            raise CampaignError("Inventory modified frozen source files")
        plan = {"protocol": PROTOCOL, "sdk_sha": revision, "toolchain": versions,
                "platform": {"system": platform.system(), "machine": platform.machine()},
                "timeout_seconds": args.timeout, "commands": commands,
                "paid_requests": 0, "live_enabled": False}
        freeze_plan(output / "plan.json", plan)
        print(f"Frozen offline plan: {len(commands)} commands; zero model calls. Evidence: {output}", flush=True)
        if args.plan:
            for job in commands:
                print(job["id"], shlex.join(job["argv"]))
            return 0
        return run_tests(plan, checkout, output, env,
                         source_check=lambda: clean_revision(checkout, env) == revision)


if __name__ == "__main__":
    # Live helpers import campaign; keep one module and one CampaignError when
    # this file is executed directly rather than imported by a test or Nimble.
    sys.modules["campaign"] = sys.modules[__name__]
    try:
        sys.exit(main())
    except (CampaignError, ValueError) as error:
        print("Campaign refused: " + str(error), file=sys.stderr)
        sys.exit(2)
    except KeyboardInterrupt:
        print("Campaign interrupted; retained evidence will be inspected on resume", file=sys.stderr)
        sys.exit(130)

