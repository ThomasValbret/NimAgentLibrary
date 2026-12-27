"""Private, Linux-only Click fixtures. Candidate Python runs only in an isolated child."""
import argparse
import ctypes
import errno
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "tests/campaigns/click"
TIP = "fb0a8e1a6283e5267478120a6cc0a01909fff3b0"
CASES = {"catalogue-click-" + r["id"]: r for r in json.loads((DATA / "controls.json").read_text())}
MISSIONS = {r["id"]: r["mission"] for r in json.loads((DATA / "missions.json").read_text())}
WHEELS = json.loads((DATA / "wheels.json").read_text())
PUBLIC = ["tests/test_context.py", "tests/test_chain.py"]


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


def run_tests(cache, source, suite, tests, *, visible=False, negative=False):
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
            for kind, bound in [(resource.RLIMIT_AS,1024**3),(resource.RLIMIT_CPU,35),
                                (resource.RLIMIT_FSIZE,8388608),(resource.RLIMIT_NOFILE,256)]:
                resource.setrlimit(kind,(bound,bound))
        try:
            p = subprocess.run(argv,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,
                               timeout=55,pass_fds=(policy.fileno(),),preexec_fn=limits)
        except subprocess.TimeoutExpired:
            return 124
        log.seek(0)
        text = log.read(8388608).decode("utf-8","replace")
        if p.returncode and visible:
            print(text[-1300:],flush=True)
        if p.returncode == 0 and " passed" in text:
            return 0
        if negative and (p.returncode != 1 or " failed" not in text):
            print(text[-1300:],flush=True)
            return 2
        if text.startswith("bwrap:") or p.returncode not in (1,2):
            return 2
        return 1


def qualify(cache):
    for case in CASES.values():
        before, after = cache/case["start"], cache/case["reference"]
        for root, suite, tests, want in [(after,after,case["tests"],0),
                (before,after,case["tests"],1),(after,before,PUBLIC,0)]:
            observed = run_tests(cache,root,suite,tests,visible=want==0,negative=want==1)
            require(observed==want, f"Click {case['id']} preflight expected {want}, got {observed}")
        print(case["id"], "public and hidden controls passed", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action",choices=("qualify","verify","hidden"))
    parser.add_argument("cache",type=Path)
    parser.add_argument("case",nargs="?",choices=tuple(CASES))
    parser.add_argument("root",nargs="?",type=Path)
    args = parser.parse_args()
    if args.action == "qualify":
        qualify(args.cache)
        return 0
    case = CASES[args.case]
    public = args.action == "verify"
    suite = args.cache/case["start" if public else "reference"]
    code = run_tests(args.cache,args.root,suite,PUBLIC if public else case["tests"],visible=public)
    if public and code == 0:
        print("PASS",digest(args.root))
    return code


if __name__ == "__main__":
    sys.exit(main())
