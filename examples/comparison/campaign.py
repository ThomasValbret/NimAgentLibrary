"""Prepare pinned Git fixtures and run one SDK consumer per A/B pair."""
import argparse
import copy
import hashlib
import json
import os
from pathlib import Path
import stat
import re
import signal
import subprocess
import time

ROOT = Path(__file__).resolve().parent
TASKS = ROOT / "holdout.json"
ARCHITECTURES = ("react", "review", "methods", "metacognition", "compute",
                 "finalization", "postures", "executive")


def select_tasks(config, tasks):
    if "caseIds" not in config:
        return tasks
    ids = config["caseIds"]
    available = {task["id"]: task for task in tasks}
    if (not isinstance(ids, list) or not ids or
            not all(isinstance(x, str) and x in available for x in ids) or
            len(ids) != len(set(ids))):
        raise ValueError("caseIds must be distinct IDs in the selected fixture bank")
    return [available[x] for x in ids]


def positive(config, key):
    value = config.get(key)
    if type(value) is not int or value <= 0:
        raise ValueError(f"{key} must be a positive integer")
    return value


def validate(c, pairs, *, authorize=True):
    reference = json.loads((ROOT / "config.example.json").read_text())
    if set(c) - {"reservationMode", "caseIds"} != set(reference):
        raise ValueError("Campaign configuration has missing or unknown fields")
    if (c.get("provider"), c.get("protocol"), c.get("baseUrl")) != (
            "openai", "chat_completions", "https://api.openai.com/v1"):
        raise ValueError("This protocol requires the OpenAI Chat Completions endpoint")
    for key in ("model", "secretFile", "evidenceDir"):
        if not isinstance(c.get(key), str) or not c[key].strip():
            raise ValueError("Missing " + key)
    if not all(Path(c[k]).is_absolute() for k in ("secretFile", "evidenceDir")):
        raise ValueError("Use absolute paths for secretFile and evidenceDir")
    directory, keyfile = Path(c["evidenceDir"]).resolve(), Path(c["secretFile"]).resolve()
    if keyfile == directory or directory in keyfile.parents:
        raise ValueError("Key must be outside the evidence directory")
    arms = c["variants"]
    if c["profile"] not in ("historical","integrated") or type(c["publishVerified"]) is not bool:
        raise ValueError("Invalid trial profile")
    if not isinstance(arms,list) or len(arms) != 2 or not all(
            isinstance(a,dict) and {"strategy","enriched"} <= set(a) <=
            {"strategy","enriched","behavior","architecture"} and
            a.get("behavior","pmFixed") in ("pmFixed","pmModel","pmModelTask","pmReactive") and
            a.get("architecture","react") in ARCHITECTURES and
            a["strategy"] in ("Patch","Hashline","Exact") and type(a["enriched"]) is bool for a in arms):
        raise ValueError("Two explicit editor variants required")
    architecture_trial = any("architecture" in a for a in arms)
    if architecture_trial:
        if not all("architecture" in a and a.get("behavior","pmFixed") == "pmFixed" for a in arms):
            raise ValueError("Architecture arms require explicit profiles and fixed editing policy")
        if c["profile"] != "integrated" or c["publishVerified"]:
            raise ValueError("Architecture trials require isolated unpublished candidates")
    defaults = {"behavior":"pmFixed", "architecture":"react"}
    if sum(arms[0].get(k,defaults.get(k)) != arms[1].get(k,defaults.get(k))
           for k in ("strategy","enriched","behavior","architecture")) != 1:
        raise ValueError("Change exactly one of strategy, feedback, behavior and architecture")
    if c["profile"] == "historical" and (c["publishVerified"] or any(a["enriched"] for a in arms)):
        raise ValueError("Historical profile requires minimal feedback without publication")
    if type(c["budgetUsdMicros"]) is not int or c["budgetUsdMicros"] < 0:
        raise ValueError("Invalid budget")
    for key in ("maxPostsPerTrial", "maxInferencesPerTrial", "maxSteps", "maxToolCalls",
                "maxCompletionTokens", "modelContextTokens", "inputUsdMicrosPerMillion",
                "outputUsdMicrosPerMillion", "campaignSeconds", "requestSeconds"):
        positive(c, key)
    if c["model"] != "gpt-5.4-mini-2026-03-17" or c["modelContextTokens"] != 400000:
        raise ValueError("Expected the qualified model snapshot and full context bound")
    if c["inputUsdMicrosPerMillion"] < 750000 or c["outputUsdMicrosPerMillion"] < 4500000:
        raise ValueError("Rate is lower than the reviewed standard text price")
    if c["maxCompletionTokens"] > 128000:
        raise ValueError("Completion limit exceeds this snapshot's maximum")
    if c["requestSeconds"] > c["campaignSeconds"] or c["maxCompletionTokens"] > c["modelContextTokens"]:
        raise ValueError("Inconsistent limits")
    # Reserve the owner's upper bound for every slot, including failed requests.
    # Pricing and context bounds must cover this exact model and billing tier.
    per_post = (c["modelContextTokens"] * c["inputUsdMicrosPerMillion"] +
                c["maxCompletionTokens"] * c["outputUsdMicrosPerMillion"] + 999999) // 1000000
    bound = per_post * c["maxPostsPerTrial"] * 2 * pairs
    mode = c.get("reservationMode","full")
    if mode not in ("full","rolling"):
        raise ValueError("Unknown reservation mode")
    if authorize and (per_post if mode == "rolling" else bound) > c["budgetUsdMicros"]:
        raise ValueError(f"Worst-case reservation requires {bound} USD millionths")
    return bound


def git(root, *args):
    env = dict(os.environ, GIT_AUTHOR_DATE="2026-01-01T00:00:00Z",
               GIT_COMMITTER_DATE="2026-01-01T00:00:00Z", GIT_CONFIG_NOSYSTEM="1",
               GIT_CONFIG_GLOBAL=os.devnull)
    return subprocess.check_output(["git", "-C", str(root), *args], env=env, text=True).strip()


def reconcile(directory, gateway):
    """Use only operation IDs in this campaign's host-side verifier receipts."""
    if not directory.is_dir():
        raise ValueError("Evidence directory unavailable")
    stores = [directory / "preflight", *directory.glob("*/verifier-[01]")]
    for store in stores:
        for intent in store.glob("*.intent.json"):
            operation = intent.name.split(".")[0]
            if not re.fullmatch("[a-f0-9]{32}",operation):
                raise ValueError("Invalid operation receipt name")
            if json.loads(intent.read_text()).get("operationId") != operation:
                raise ValueError("Operation receipt mismatch")
            result = store / (operation + ".result.json")
            if result.exists() and json.loads(result.read_text()).get("cleanupConfirmed") is True:
                continue
            subprocess.run([str(gateway),"--reconcile",operation], timeout=20, check=True)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("mode", choices=["prepare", "run", "validate", "validate-prepare","smoke","reconcile"])
    cli.add_argument("config", type=Path)
    cli.add_argument("worker", type=Path)
    cli.add_argument("--authorize-usd-micros", type=int)
    args = cli.parse_args()
    fixture_bytes = ((ROOT / "development.json") if args.mode == "smoke" else TASKS).read_bytes()
    tasks = json.loads(fixture_bytes)
    if args.mode == "smoke":
        regression = copy.deepcopy(tasks[0])
        regression["id"] = "development-stale-green"
        tasks.append(regression)
    cfg = json.loads(args.config.read_text())
    tasks = select_tasks(cfg, tasks)
    gateway = args.worker.resolve().with_name("nimagent-confine")
    if args.mode == "reconcile":
        reconcile(Path(cfg["evidenceDir"]),gateway)
        return
    bound = validate(cfg, len(tasks), authorize=args.mode not in ("prepare","validate-prepare","smoke"))
    if args.mode in ("validate","validate-prepare"):
        return
    live = args.mode == "run"
    if live and args.authorize_usd_micros != cfg["budgetUsdMicros"]:
        raise ValueError("Owner authorization for this budget is required")
    if live and cfg.get("reservationMode") == "rolling":
        probe = subprocess.check_output([str(args.worker.resolve()), "--budget-contract"], timeout=10)
        if probe.strip() != b"rolling-v1":
            raise ValueError("Worker does not support rolling reservations")
    deadline = time.monotonic() + cfg["campaignSeconds"]
    out = Path(cfg["evidenceDir"])
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    if live or args.mode == "smoke":
        command = ["python3", str(ROOT / "verify.py"), "--preflight", "--gateway",
                   str(args.worker.resolve().with_name("nimagent-confine")),
                   "--receipts", str(out / "preflight")]
        try:
            subprocess.run(command, check=True, timeout=min(310,cfg["campaignSeconds"]))
        except BaseException:
            reconcile(out,gateway)
            raise
    credential = ""
    if live:
        fd = os.open(cfg["secretFile"], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd) as key:
            info = os.fstat(key.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
                raise ValueError("Use an owner-private regular key file")
            credential = key.read(8193).strip()
            if not credential or len(credential) > 8192 or any(c.isspace() for c in credential):
                raise ValueError("Invalid credential file")
    manifest = {"fixtureSha256": hashlib.sha256(fixture_bytes).hexdigest(),
                "workerSha256": hashlib.sha256(args.worker.read_bytes()).hexdigest(),
                "caseIds": [t["id"] for t in tasks],
                "allSlotsUsdMicros": bound, "worstCaseUsdMicros": min(bound,cfg["budgetUsdMicros"]) if live else bound, "mode": args.mode,
                "settings": {k:v for k,v in cfg.items() if k != "secretFile"}}
    if live or args.mode == "smoke":
        manifest["oraclePreflight"] = "PASS"
        manifest["gatewaySha256"] = hashlib.sha256(args.worker.resolve().with_name("nimagent-confine").read_bytes()).hexdigest()
        manifest["oracleSha256"] = hashlib.sha256((ROOT / "verify.py").read_bytes()).hexdigest()
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2))
    # Workers receive the original approved settings even if the operator edits
    # their config file later. Only the controller opens the credential file.
    frozen = out / "settings.json"
    frozen.write_text(json.dumps(dict(cfg, secretFile="/provided-on-stdin")))
    for index, task in enumerate(tasks):
        pair = out / task["id"]
        seed = pair / "seed"
        seed.mkdir(parents=True)
        for name, content in task["files"].items():
            (seed / name).write_text(content)
        git(seed, "init", "-q")
        git(seed, "add", ".")
        git(seed, "-c", "user.name=Fixture", "-c", "user.email=fixture@invalid", "commit", "-qm", task["id"])
        if task["checks"] is not None:
            (pair / "checks.json").write_text(json.dumps(task["checks"]))
        job = {"regressionControl":args.mode == "smoke" and task["id"] == "development-stale-green",
               "base": git(seed, "rev-parse", "HEAD"), "objective":task["task"],
               "hashlineFirst":bool(index % 2), "files":task["editable"], "publicCheck":"test_public.nim" in task["files"]}
        (pair / "job.json").write_text(json.dumps(job))
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("Campaign deadline before next pair")
        worker = subprocess.Popen([str(args.worker.resolve()),args.mode,str(frozen.resolve()),
                                   str(pair),str(ROOT / "verify.py")],
                                  stdin=subprocess.PIPE, text=True, start_new_session=True)
        try:
            worker.communicate(credential + "\n" if live else "",timeout=remaining)
            if worker.returncode:
                raise subprocess.CalledProcessError(worker.returncode,worker.args)
        except BaseException:
            try:
                os.killpg(worker.pid,signal.SIGKILL)
            except ProcessLookupError:
                pass
            worker.wait()
            (pair / "stopped").write_text("Stopped. Inspect the durable journals before any new authorization.\n")
            reconcile(out,gateway)
            raise

if __name__ == "__main__":
    main()
