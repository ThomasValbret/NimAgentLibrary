"""Private, Linux-only Click fixtures. Candidate Python runs only in an isolated child."""
import argparse
import ctypes
import errno
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from typing import NamedTuple
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "tests/campaigns/click"
TIP = "fb0a8e1a6283e5267478120a6cc0a01909fff3b0"
CASES = {"catalogue-click-" + r["id"]: r for r in json.loads((DATA / "controls.json").read_text())}
MISSIONS = {r["id"]: r["mission"] for r in json.loads((DATA / "missions.json").read_text())}
WHEELS = json.loads((DATA / "wheels.json").read_text())
PUBLIC = ["tests/test_context.py", "tests/test_chain.py"]
CPU_SECONDS = 34


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(root):
    h = hashlib.sha256()
    for path in sorted(root.rglob("*"), key=lambda p:p.as_posix()):
        name = path.relative_to(root).as_posix()
        if name.split("/")[0] == ".git":
            continue
        require(not path.is_symlink(), "Unexpected link in Click tree")
        if path.is_dir():
            continue
        require(path.is_file() and path.stat().st_size <= 1048576, "Invalid Click source file")
        h.update(name.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return h.hexdigest()


def acquire(cache):
    """Only during preparation. No package installation into the host environment."""
    cache.mkdir(mode=0o700, exist_ok=True)
    repo = cache / "upstream.git"
    if not repo.exists():
        subprocess.run(["git","init","-q","--bare",str(repo)],check=True)
    if subprocess.run(["git","-C",str(repo),"cat-file","-e",TIP+"^{commit}"],
                      stderr=subprocess.DEVNULL).returncode:
        subprocess.run(["git","-C",str(repo),"fetch","--no-tags","--quiet",
                        "https://github.com/pallets/click.git",TIP],check=True,timeout=180)
    for url, expected in WHEELS.items():
        path = cache / Path(url).name
        if not path.exists():
            with urllib.request.urlopen(url,timeout=45) as stream:
                raw = stream.read(8*1024*1024)
            require(hashlib.sha256(raw).hexdigest() == expected, "Unexpected pytest wheel")
            path.write_bytes(raw)


def prepare(cache, *, acquire_assets=True):
    require(sys.platform.startswith("linux") and Path("/usr/bin/python3").is_file(),
            "Click requires Linux and /usr/bin/python3")
    require(len(CASES) == len(MISSIONS) == 24 and {r["id"] for r in CASES.values()} == set(MISSIONS),
            "Missing Click missions")
    if acquire_assets:
        acquire(cache)
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        deps = Path(tmp) / "deps"
        for url, expected in WHEELS.items():
            raw = (cache / Path(url).name).read_bytes()
            require(hashlib.sha256(raw).hexdigest() == expected, "Modified pytest wheel")
            with zipfile.ZipFile(io.BytesIO(raw)) as z:
                z.extractall(deps)
        dest = cache / "deps"
        if dest.exists():
            require(digest(dest) == digest(deps), "Modified Click test environment")
        else:
            deps.rename(dest)
    for case in CASES.values():
        for key, label in (("start","initial"),("reference","target")):
            dest = cache / case[key]
            if not dest.exists():
                raw = subprocess.check_output(["git","-C",str(cache/"upstream.git"),"archive",
                    case[key],"--","src","tests","pyproject.toml"],timeout=30)
                with tempfile.TemporaryDirectory(dir=cache) as tmp:
                    tree = Path(tmp)/"tree"
                    with tarfile.open(fileobj=io.BytesIO(raw)) as tf:
                        for member in tf:
                            require(not member.name.startswith("/") and ".." not in Path(member.name).parts
                                    and (member.isfile() or member.isdir()), "Invalid Click archive")
                            if member.isfile():
                                path = tree/member.name
                                path.parent.mkdir(parents=True,exist_ok=True)
                                path.write_bytes(tf.extractfile(member).read())
                    require(digest(tree)==case[label], "Unexpected Click version")
                    tree.rename(dest)
            require(digest(dest)==case[label], "Modified Click fixture")
    return {"click_tip":TIP, "pytest_tree":digest(cache/"deps"),
            "click_missions":hashlib.sha256((DATA / "missions.json").read_bytes()).hexdigest(),
            "python":subprocess.check_output(["/usr/bin/python3","-V"],text=True).strip(),
            "bubblewrap":subprocess.check_output(["bwrap","--version"],text=True).strip()}


def network_filter(stream):
    """Export a native seccomp policy to bubblewrap. Never fall back to host execution."""
    lib = ctypes.CDLL("libseccomp.so.2")
    ptr, integer, uint = ctypes.c_void_p, ctypes.c_int, ctypes.c_uint
    lib.seccomp_init.argtypes, lib.seccomp_init.restype = [uint], ptr
    lib.seccomp_rule_add.argtypes = [ptr,uint,integer,uint]
    lib.seccomp_syscall_resolve_name.argtypes = [ctypes.c_char_p]
    lib.seccomp_export_bpf.argtypes = [ptr,integer]
    lib.seccomp_release.argtypes = [ptr]
    ctx = lib.seccomp_init(0x7fff0000)
    require(ctx, "Cannot initialize seccomp")
    try:
        for name in ("socket","socketpair","connect","ptrace","process_vm_readv","process_vm_writev",
                     "unshare","setns","mount","bpf","io_uring_setup","pidfd_getfd"):
            nr = lib.seccomp_syscall_resolve_name(name.encode())
            require(nr >= 0 and lib.seccomp_rule_add(ctx,0x50000|errno.EPERM,nr,0)==0,
                    "Unavailable seccomp rule")
        require(lib.seccomp_export_bpf(ctx,stream.fileno())==0, "Cannot install seccomp")
        stream.seek(0)
    finally:
        lib.seccomp_release(ctx)


class Verdict(NamedTuple):
    exit_code: int
    kind: str
    process_exit: int
    reference_exit: int | None = None
    process_wall_ms: int | None = None


def source_delta(before, after):
    """Zero-context source hunks only. Never copy a patch into a receipt."""
    proc = subprocess.run(["git", "diff", "--no-index", "--no-ext-diff", "--no-textconv",
                           "--text", "--no-color", "--no-renames", "--unified=0", "--",
                           str(before.resolve()/"src"), str(after.resolve()/"src")],
                          cwd=before, stdout=subprocess.PIPE, timeout=10)
    require(proc.returncode in (0, 1), "Cannot measure Click source changes")
    hunks = re.findall(rb"^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@", proc.stdout, re.M)
    require(bool(hunks) == bool(proc.returncode), "Unmeasured Click source change")
    removed = [int(a or 1) for a, _ in hunks]
    added = [int(b or 1) for _, b in hunks]
    return dict(removed=sum(removed), added=sum(added), largest_removed=max(removed, default=0),
                largest_added=max(added, default=0))


def classify(code, text, reference_check=None, *, wall_ms=None, cpu_seconds=CPU_SECONDS):
    """Recheck ambiguous child statuses independently on the clean reference."""
    if text.startswith("bwrap:"):
        return Verdict(2, "isolation", code)
    if code == 0 and " passed" in text:
        return Verdict(0, "passed", code)
    if code in (1, 2):
        return Verdict(1, "tests_failed" if code == 1 else "collection_failed", code)
    import_error = (code == 4 and "ImportError while loading conftest" in text
                    and "src/click/" in text)
    # 137 and 152 are child statuses propagated by bwrap. A signal to bwrap itself
    # (-9), host timeout or failed isolation must never take this branch.
    if reference_check is not None and (import_error or code in (137, 152)):
        control = reference_check()
        if control.exit_code == 0:
            if import_error:
                return Verdict(1, "candidate_import", code, control.process_exit)
            if code == 152 and wall_ms is not None and wall_ms >= cpu_seconds * 1000 - 100:
                return Verdict(1, "candidate_cpu_limit", code, control.process_exit, wall_ms)
            # A bare SIGKILL is insufficient evidence of an agent failure.
            return Verdict(3, "unconfirmed_kill", code, control.process_exit, wall_ms)
        return Verdict(124 if control.exit_code == 124 else 2, "reference_failed", code,
                       control.process_exit, wall_ms)
    return Verdict(2, "unexpected_exit", code)


def run_tests(cache, source, suite, tests, *, visible=False, negative=False, reference=None,
              cpu_seconds=CPU_SECONDS):
    import resource
    # No credential directory, history, agent state, reference source, host temp
    # or inherited handles in this view. The SDK's parent retains all authority.
    with tempfile.TemporaryFile() as policy, tempfile.TemporaryFile() as log:
        network_filter(policy)
        argv = ["bwrap","--die-with-parent","--new-session","--unshare-pid","--unshare-ipc",
                "--cap-drop","ALL","--clearenv","--ro-bind","/usr/bin","/usr/bin",
                "--ro-bind","/usr/lib","/usr/lib","--symlink","usr/bin","/bin",
                "--symlink","usr/lib","/lib","--proc","/proc","--dev","/dev",
                "--size","134217728","--tmpfs","/tmp"]
        if Path("/usr/lib64").exists():
            argv += ["--ro-bind","/usr/lib64","/usr/lib64","--symlink","usr/lib64","/lib64"]
        for src, dst in [(source/"src","/project/src"),(suite/"tests","/project/tests"),
                         (suite/"pyproject.toml","/project/pyproject.toml"),(cache/"deps","/deps")]:
            argv += ["--ro-bind",str(src),dst]
        for k,v in dict(PATH="/usr/bin:/bin",PYTHONPATH="/project/src:/deps",HOME="/tmp",
                        TMPDIR="/tmp",PYTEST_DISABLE_PLUGIN_AUTOLOAD="1",
                        PYTHONDONTWRITEBYTECODE="1",LC_ALL="C.UTF-8",TERM="dumb").items():
            argv += ["--setenv",k,v]
        argv += ["--chdir","/project","--seccomp",str(policy.fileno()),"--","/usr/bin/python3",
                 "-B","-S","-m","pytest","-p","no:cacheprovider","-q","--tb=short",*tests]
        def limits():
            for kind, bound in [(resource.RLIMIT_AS,1024**3),(resource.RLIMIT_CPU,cpu_seconds),
                                (resource.RLIMIT_FSIZE,8388608),(resource.RLIMIT_NOFILE,256)]:
                resource.setrlimit(kind,(bound, bound + 1 if kind == resource.RLIMIT_CPU else bound))
        # Bubblewrap's own CPU accounting can exclude the test process.
        # Measure wall time independently and retain the child's status.
        start = time.monotonic()
        try:
            p = subprocess.run(argv,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,
                               timeout=55,pass_fds=(policy.fileno(),),preexec_fn=limits)
        except subprocess.TimeoutExpired:
            return Verdict(124, "timeout", 124)
        wall_ms = round(1000 * (time.monotonic() - start))
        log.seek(0)
        text = log.read(8388608).decode("utf-8","replace")
        if p.returncode and visible:
            print(text[-1300:],flush=True)
        if negative and (p.returncode != 1 or " failed" not in text):
            print(text[-1300:],flush=True)
            return Verdict(2, "negative_control_failed", p.returncode)
        # A fresh namespace, the same tests and only the pinned reference source.
        # No recursion on a broken reference and no second candidate execution.
        def check():
            return run_tests(cache, reference, suite, tests)
        verdict = classify(p.returncode, text, check if reference is not None else None,
                           wall_ms=wall_ms, cpu_seconds=cpu_seconds)
        if visible and verdict.kind == "candidate_cpu_limit":
            print("CPU limit reached during verification. Check termination of the edited code.")
        return verdict._replace(process_wall_ms=wall_ms)


def qualify(cache, cases):
    for key in cases:
        case = CASES[key]
        before, after = cache/case["start"], cache/case["reference"]
        largest = source_delta(before, after)["largest_removed"]
        band = "0-2" if largest < 3 else "3-9" if largest < 10 else "10+"
        require(band == case["stratum"], f"Click {case['id']} size band differs")
        for root, suite, tests, want in [(after,after,case["tests"],0),
                (before,after,case["tests"],1),(after,before,PUBLIC,0)]:
            observed = run_tests(cache,root,suite,tests,visible=want==0,negative=want==1)
            require(observed.exit_code==want, f"Click {case['id']} preflight expected {want}, got {observed}")
        if case["id"] == "C07B86A":
            with tempfile.TemporaryDirectory(dir=cache) as tmp:
                root = Path(tmp)
                shutil.copytree(before/"src", root/"src")
                path = root/"src/click/formatting.py"
                original = path.read_bytes()
                for fault, suite, tests in [(b"def broken(:", after, case["tests"]),
                                            (b"import missing_click_control_module", before, PUBLIC)]:
                    path.write_bytes(original + b"\n" + fault + b"\n")
                    broken = run_tests(cache, root, suite, tests, reference=after)
                    require(broken[:4] == (1, "candidate_import", 4, 0),
                            f"Click import control failed: {broken}")
                path.write_bytes(original + b"\nwhile True:\n    pass\n")
                loop = run_tests(cache, root, after, case["tests"], reference=after, cpu_seconds=1)
                require(loop[:4] == (1, "candidate_cpu_limit", 152, 0),
                        f"Click candidate CPU control failed: {loop}")
                path.write_bytes(original + b"\nimport os\nos._exit(137)\n")
                unknown = run_tests(cache, root, after, case["tests"], reference=after)
                require(unknown[:4] == (3, "unconfirmed_kill", 137, 0),
                        f"Click unexplained exit control failed: {unknown}")
            print(case["id"], "broken import and CPU controls passed", flush=True)
        print(case["id"], "public and hidden controls passed", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action",choices=("qualify","verify","hidden"))
    parser.add_argument("cache",type=Path)
    parser.add_argument("case",nargs="?",choices=tuple(CASES))
    parser.add_argument("root",nargs="?",type=Path)
    parser.add_argument("--cases", nargs="+", choices=tuple(CASES), default=tuple(CASES))
    args = parser.parse_args()
    if args.action == "qualify":
        qualify(args.cache, args.cases)
        return 0
    case = CASES[args.case]
    public = args.action == "verify"
    suite = args.cache/case["start" if public else "reference"]
    before = args.cache/case["start"]
    reference = args.cache/case["reference"] if digest(args.root) != case["initial"] else None
    verdict = run_tests(args.cache,args.root,suite,PUBLIC if public else case["tests"],
                        visible=public,reference=reference)
    if not public:
        # Outside the candidate mount. No source, test output or paths in the receipt.
        receipt = verdict._asdict()
        try:
            receipt["source_delta"] = source_delta(before, args.root)
            receipt["reference_delta"] = source_delta(before, args.cache/case["reference"])
        except (OSError, ValueError, subprocess.SubprocessError):
            # Missing descriptive data must not overturn a test result.
            pass
        with (args.root.parent/"private"/"click-verdict.json").open("x") as stream:
            json.dump(receipt, stream)
    elif verdict.exit_code == 0:
        print("PASS",digest(args.root))
    return verdict.exit_code


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        # Uncaught Python exceptions normally exit 1, which means an evaluated loss.
        print("Click host error", type(error).__name__, file=sys.stderr)
        sys.exit(2)
