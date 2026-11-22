"""Ten byte-checked editing tasks. One SDK worker, workspace and session per arm."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
import time

from campaign import git

HERE = Path(__file__).resolve().parent
MODELS = {
    "local": ("qwen2.5-coder:7b", 0, 0, 0),
    "qwen35": ("qwen3.5:4b", 0, 0, 0),
    "ministral": ("ministral-3:3b-instruct-2512-q4_K_M", 0, 0, 0),
    "gemma": ("gemma4:e2b", 0, 0, 0),
    "gpt41": ("gpt-4.1-2025-04-14", 1_050_000, 2_000_000, 8_000_000),
    "luna": ("gpt-5.6-luna", 220_000, 500_000, 1_800_000),
}


def fixtures():
    """The base and oracle are composed independently of either editor."""
    defaults = [f"channel.{i:02d}=keep" for i in range(1, 41)]
    tasks = []

    def case(name, original, expected, instruction):
        def encode(lines):
            return ("\n".join(lines) + "\n").encode()
        before, after = encode(original), encode(expected)
        assert before != after
        tasks.append((name, before, after, instruction))

    case("first-value", ["format=1", *defaults[:3]], ["format=2", *defaults[:3]],
         "Set the format version to 2.")
    case("last-value", defaults + ["flush=no"], defaults + ["flush=yes"],
         "Enable flush by setting its value to yes.")
    case("middle-insert", defaults[:10], defaults[:5]+["timeout=30","retries=2"]+defaults[5:10],
         "Immediately after channel.05 add timeout=30 then retries=2 on separate lines.")
    case("header-delete", ["# preview","# expiring","# obsolete"]+defaults[:8], defaults[:8],
         "Remove the three obsolete header comments.")
    case("footer-append", defaults[:16], defaults[:16]+["[audit]","mode=local","level=info","retain=7"],
         "Append an [audit] section with mode=local, level=info and retain=7 in that order.")
    body = ["[north]", "limit=4","enabled=no","[south]","limit=4","enabled=no","[west]","limit=4","enabled=no"]
    case("repeated-section",body,body[:4]+["limit=12","enabled=yes"]+body[6:],
         "In the south section only, set limit to 12 and enabled to yes.")
    case("unicode-middle", defaults[:9]+["label=café","note=été"]+defaults[9:18],
         defaults[:9]+["label=thé vert","note=prêt à servir"]+defaults[9:18],
         "Set label to thé vert and note to prêt à servir; preserve UTF-8 accents.")
    values=[f"route.{i:02d}=old" for i in range(1,13)]
    case("replace-twelve",defaults[:14]+values+defaults[14:30],
         defaults[:14]+[f"route.{i:02d}=new" for i in range(1,13)]+defaults[14:30],
         "Change the values of all twelve route entries from old to new. Preserve their names and order.")
    case("separated-ends",["owner=old"]+defaults+["archive=off"],
         ["owner=ops"]+defaults+["archive=on"],
         "Change owner to ops and archive to on.")
    case("move-block",defaults[:6]+["[cache]","size=64","ttl=30","scope=local"]+defaults[6:22],
         defaults[:22]+["[cache]","size=64","ttl=30","scope=local"],
         "Move the [cache] header and its three settings together to the end of the file.")
    return tasks


def cpu_quota(authorized_percent=25):
    group = Path("/sys/fs/cgroup/system.slice/ollama.service")
    maximum, period = (group / "cpu.max").read_text().split()
    if maximum == "max" or not 0 < 100 * int(maximum) <= authorized_percent * int(period):
        raise RuntimeError("Ollama CPU quota exceeds the configured allowance")
    mem = {line.split(":")[0]:int(line.split()[1])*1024 for line in
           Path("/proc/meminfo").read_text().splitlines() if line.startswith(("MemTotal:", "MemAvailable:"))}
    memory_max = (group / "memory.max").read_text().strip()
    if memory_max == "max" or int(memory_max) > mem["MemTotal"] * 4 // 5:
        raise RuntimeError("Ollama must have a test memory limit within 80% of host RAM")
    if mem["MemAvailable"] < mem["MemTotal"] // 5:
        raise RuntimeError("Host available RAM has fallen below 20%")
    return {"quota":int(maximum),"period":int(period),"usage":(group/"cpu.stat").read_text(),
            "monotonicNs":time.monotonic_ns(),"available":mem["MemAvailable"],"total":mem["MemTotal"],
            "memoryMax":int(memory_max),"serviceBytes":int((group/"memory.current").read_text())}


def run_local(command, receipt, authorized_percent):
    first = cpu_quota(authorized_percent)
    low, high = first["available"], first["serviceBytes"]
    with subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL) as process:
        try:
            while process.poll() is None:
                sample = cpu_quota(authorized_percent)
                low = min(low, sample["available"])
                high = max(high, sample["serviceBytes"])
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    pass
        except BaseException:
            process.terminate()
            process.wait()
            raise
    last = cpu_quota(authorized_percent)
    receipt.write_text(json.dumps(dict(first=first,last=last,minAvailable=min(low,last["available"]),
        maxServiceBytes=max(high,last["serviceBytes"]))))
    return process.returncode


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("variant",choices=MODELS)
    cli.add_argument("worker",type=Path)
    cli.add_argument("output",type=Path)
    cli.add_argument("--local-cpu-percent", type=int,choices=(25,600),default=25,
                     help="Percent of one CPU shared by all runner threads (600 = six CPUs)")
    cli.add_argument("--remaining-from",type=Path,help="Continue untouched trials in a separate envelope, retaining prior holds")
    cli.add_argument("--secret-file",type=Path)
    cli.add_argument("--authorize-usd-micros",type=int,default=0)
    args=cli.parse_args()
    model, budget, input_rate, output_rate = MODELS[args.variant]
    previous = set()
    if args.remaining_from:
        prior = args.remaining_from.resolve()
        settings = json.loads((prior/"settings.json").read_text())
        if settings["model"] != model or settings["budgetUsdMicros"] != budget:
            raise ValueError("Expected the original envelope for this model")
        previous_manifest = json.loads((prior/"manifest.json").read_text())
        attempts = set()
        balance = 0
        if budget:
            with sqlite3.connect(f"file:{prior}/budget.sqlite?mode=ro",uri=True) as db:
                balance = db.execute("select coalesce(sum(coalesce(charged,reserved)),0) from attempts").fetchone()[0]
                attempts = {row[0] for row in db.execute("select distinct trial from attempts")}
        budget -= balance
        for task in previous_manifest["tasks"]:
            for arm in ("Patch","Hashline"):
                identifier = task["name"] + "/es" + arm
                receipt = prior/task["name"]/(arm+".json")
                if identifier in attempts or (receipt.exists() and json.loads(receipt.read_text())["providerPosts"]):
                    previous.add((task["name"],arm))
    if args.authorize_usd_micros != budget or bool(args.secret_file) != bool(budget):
        cli.error("Supply the exact hosted envelope and a private key only for hosted trials")
    os.umask(0o077)
    root=args.output.resolve()
    root.mkdir(mode=0o700,parents=True,exist_ok=False)
    settings=root/"settings.json"
    # The worker rejects larger serialized text requests before they leave the process.
    cfg=dict(model=model,evidenceDir=str(root),budgetUsdMicros=budget,modelContextTokens=131072,
             localThreads=(args.local_cpu_percent+99)//100,
             maxCompletionTokens=768,inputUsdMicrosPerMillion=input_rate,outputUsdMicrosPerMillion=output_rate)
    settings.write_text(json.dumps(cfg))
    secret=""
    if budget:
        with os.fdopen(os.open(args.secret_file,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)) as f:
            info=os.fstat(f.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid!=os.geteuid() or info.st_mode & 0o077:
                raise ValueError("Private key permissions required")
            secret=f.read(8193).strip()
            if not secret or len(secret)>8192 or any(c.isspace() for c in secret):
                raise ValueError("Invalid secret file")
    index=[]
    for n,(name,before,after,instruction) in enumerate(fixtures()):
        d=root/name
        seed=d/"seed"
        seed.mkdir(parents=True)
        (seed/"settings.ini").write_bytes(before)
        git(seed,"init","-q")
        git(seed,"add","settings.ini")
        git(seed,"-c","user.name=Fixture","-c","user.email=fixture@invalid","commit","-qm",name)
        sha=lambda b:hashlib.sha256(b).hexdigest()
        job=dict(name=name,base=git(seed,"rev-parse","HEAD"),before=sha(before),after=sha(after),
                 objective="Edit settings.ini with workEdit. "+instruction+" Preserve every other byte, line order and final newline. Finish after the edit succeeds.")
        (d/"job.json").write_text(json.dumps(job))
        assert sha((seed/"settings.ini").read_bytes())!=job["after"] and sha(after)==job["after"]
        index.append(job)
    if args.remaining_from and index != previous_manifest["tasks"]:
        raise ValueError("Fixture changed since the original run")
    (root/"manifest.json").write_text(json.dumps(dict(tasks=index,workerHash=sha(args.worker.read_bytes()),
        runtimeLimits=dict(steps=6,sends=6,toolCalls=12,outputTokens=768)),indent=2))
    for n,job in enumerate(index):
        d=root/job["name"]
        order=["Patch","Hashline"] if n%2==0 else ["Hashline","Patch"]
        for strategy in order:
            if (job["name"],strategy) in previous:
                continue
            command = [str(args.worker.resolve()),str(settings),str(d),strategy,str(HERE/"rolling_budget.py")]
            start=time.monotonic()
            if budget:
                rc=subprocess.run(command,input=secret,text=True,stdout=subprocess.DEVNULL).returncode
            else:
                rc=run_local(command,d/(strategy+".resources.json"),args.local_cpu_percent)
            if rc:
                raise RuntimeError(f"{d.name} {strategy}: worker exit {rc}")
            row=json.loads((d/(strategy+".json")).read_text())
            print(d.name,strategy,row["verified"],row["providerPosts"],round(time.monotonic()-start,1),flush=True)
            if budget:
                with sqlite3.connect(root/"budget.sqlite") as db:
                    if db.execute("select count(*) from attempts where charged is null").fetchone()[0]:
                        raise RuntimeError("Unresolved provider usage; campaign stopped")
                    if row["providerPosts"] and row['reportedTokenDelta'] is None:
                        raise RuntimeError("Incomplete provider usage")
    print("Complete",len(index)*2-len(previous),flush=True)


if __name__=="__main__":
    main()
