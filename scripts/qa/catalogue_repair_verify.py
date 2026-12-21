#!/usr/bin/env python3
"""Trusted host-side bounded repair oracle, not part of the editable corpus.

Never compile arbitrary model-written Nim. Accept only the entire prescribed
nonnegative, bounded arithmetic routine grammar; reconstruct a standalone
program from parsed integers and host-owned identifiers, with no candidate
imports, config, pragmas, strings, calls except min, or model-supplied argv.
"""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import re
import stat
import sqlite3
import sys
import catalogue_multilingual_fixtures as multi
import subprocess
import tempfile

from catalogue_fixtures import (REPAIR_CASES, SUBJECTS, target_indices, source_name,
                                repair_coefficients, repair_files)

MAX_BYTES = 4096


def observe(root, case, repetition):
    initial = repair_files(case, repetition)
    targets = {source_name(case, i, repetition): i for i in target_indices(case, repetition)}
    rows, parsed = {}, {}
    if set(p.name for p in root.iterdir()) - {".git"} != set(initial):
        return None, None, "corpus_paths"
    for name in initial:
        p = root / name
        # The workspace tools also forbid symlinks. No candidate file is executed,
        # imported, or passed as a path to the compiler.
        try:
            fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as f:
                st = os.fstat(f.fileno())
                if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_BYTES:
                    return None, None, "corpus_type"
                raw = f.read(MAX_BYTES + 1)
            body = raw.decode("ascii")
        except (OSError, UnicodeError):
            return None, None, "corpus_type"
        rows[name] = body
        if name not in targets:
            if body != initial[name]:
                return None, None, "immutable_changed"
            continue
        i = targets[name]
        if case in multi.CASES:
            lang,mode = multi.variant(case)
            # Derive a complete anchored grammar from fixed syntax, inserting
            # only validated bounded decimal captures at integer positions.
            template = multi.body(lang,SUBJECTS[i]+"Dispatch",multi.expression(mode,("__A__","__B__","__C__")))
            pattern = re.escape(template)
            for marker in ("__A__","__B__","__C__"):
                pattern = pattern.replace(marker,r"([1-9][0-9]?)")
            match = re.fullmatch(pattern,body)
            if not match:
                return None, None, "unsupported_source"
            values = tuple(map(int,match.groups()))
            parsed[i] = values if len(values)==3 else (*values,repair_coefficients(i,repetition)[2])
            continue
        expr = r"quantity \* ([1-9][0-9]?) \+ ([1-9][0-9]?)"
        if case.endswith("-clamp"):
            expr = r"min\(" + expr + r", ([1-9][0-9]?)\)"
        match = re.fullmatch(r"proc " + SUBJECTS[i] + r"Dispatch\*\(quantity: int\): int =\n  result = " + expr + r"\n", body)
        if not match:
            return None, None, "unsupported_source"
        parsed[i] = tuple(map(int, match.groups()))
    digest = hashlib.sha256("".join(n + "\n" + b for n, b in rows.items()).encode()).hexdigest()
    return digest, parsed, None


def resolve_rustc():
    """Resolve the host's compiler before entering an isolated HOME.

    Call only from the trusted tester, with the original toolchain environment
    and a candidate-free working directory. Never forward rustup credentials or
    restore the host HOME in the approved command.
    """
    with tempfile.TemporaryDirectory(prefix="nimagent-rust-toolchain-") as directory:
        resolution = subprocess.run(["rustc", "--print", "sysroot"], cwd=directory,
                                    capture_output=True, text=True, timeout=10)
    if resolution.returncode:
        raise OSError("rustc sysroot unavailable")
    sysroot = Path(resolution.stdout.strip())
    compiler = sysroot / "bin" / "rustc"
    if not sysroot.is_absolute() or not compiler.is_file() or not os.access(compiler, os.X_OK):
        raise OSError("rustc compiler unavailable")
    return str(compiler.resolve(strict=True))


def verify(root, case, repetition, nim, *, hidden=False, rustc=None):
    digest, parsed, failure = observe(root, case, repetition)
    if failure:
        return 1, "FAIL " + failure
    if case in multi.CASES:
        return verify_multilingual(case,repetition,digest,parsed,hidden,rustc=rustc)
    # Compile a safe reconstruction of the actual parsed routines and a
    # host-owned independent test driver, not the original candidate files.
    lines = []
    for i, coeffs in parsed.items():
        factor, offset = coeffs[:2]
        expr = f"quantity * {factor} + {offset}"
        if len(coeffs) == 3:
            expr = f"min({expr}, {coeffs[2]})"
        lines += [f"proc route{i}(quantity: int): int =", "  result = " + expr]
    samples = (0, 1, 3, 5, 9, 17) if not hidden else (2, 4, 7, 11, 23, 49, 100)
    for i in parsed:
        factor, offset, cap = repair_coefficients(i, repetition)
        for q in samples:
            expected = q * factor + offset
            if case.endswith("-clamp"):
                expected = min(expected, cap)
            lines += [f'if route{i}({q}) != {expected}:', f'  echo "FAIL {SUBJECTS[i]}"', '  quit(1)']
    lines += ['echo "PASS"']
    try:
        # The directory and source are host-owned. No candidate config/import
        # enters this invocation. The parent SDK manages the workCommand group.
        with tempfile.TemporaryDirectory(prefix="nimagent-repair-oracle-") as directory:
            tmp = Path(directory)
            (tmp / "probe.nim").write_text("\n".join(lines) + "\n", encoding="ascii")
            env = {"PATH": os.environ.get("PATH", os.defpath), "HOME": directory,
                   "TMPDIR": directory, "LANG": "C"}
            compilation = subprocess.run([nim, "c", "--skipUserCfg:on", "--skipParentCfg:on",
                "--skipProjCfg:on", "--hints:off", "--warnings:off", "--nimcache:" + str(tmp / "cache"),
                "--out:" + str(tmp / "probe"), str(tmp / "probe.nim")],
                cwd=tmp, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=40)
            if compilation.returncode:
                return 2, "ERROR compiler"
            execution = subprocess.run([str(tmp / "probe")], cwd=tmp, env=env,
                capture_output=True, text=True, timeout=5)
            if execution.returncode == 0 and execution.stdout == "PASS\n":
                return 0, "PASS " + digest
            if execution.returncode == 1 and execution.stdout.strip() in {"FAIL " + SUBJECTS[i] for i in parsed}:
                return 1, execution.stdout.strip()
            return 2, "ERROR execution"
    except (OSError, subprocess.TimeoutExpired):
        return 2, "ERROR toolchain"


def verify_multilingual(case,repetition,digest,parsed,hidden,*,rustc=None):
    """Run only a host-owned reconstruction in the target language.
    Candidate source, repository configs, imports and arbitrary syntax never
    reach a compiler/interpreter. SQLite receives only generated statements.
    """
    lang,mode = multi.variant(case)
    samples = (2,4,7,11,23,49,91,107) if hidden else (0,1,3,5,9,17,80,100)
    expected = [(i,q,multi.value(mode,q,repair_coefficients(i,repetition))) for i in parsed for q in samples]
    if lang == "sql":
        try:
            with sqlite3.connect(":memory:") as db:
                db.execute("CREATE TABLE inputs(quantity INTEGER NOT NULL)")
                db.executemany("INSERT INTO inputs VALUES (?)",[(q,) for q in samples])
                for i,values in parsed.items():
                    db.execute(multi.body(lang,f"route{i}",multi.expression(mode,values)))
                for i,q,wanted in expected:
                    rows = db.execute(f"SELECT result FROM route{i} WHERE quantity=?", (q,)).fetchall()
                    if rows != [(wanted,)]: return 1, "FAIL "+SUBJECTS[i]
            return 0,"PASS "+digest
        except sqlite3.Error:
            return 2,"ERROR sqlite"
    lines = [multi.body(lang,f"route{i}",multi.expression(mode,values)) for i,values in parsed.items()]
    checks = []
    for i,q,wanted in expected:
        # Distinguish genuine assertion failure from toolchain/runtime failure.
        if lang == "python": checks.append(f'if route{i}({q}) != {wanted}: print("FAIL {SUBJECTS[i]}"); sys.exit(1)')
        elif lang in {"javascript","typescript"}: checks.append(f'if (route{i}({q}) !== {wanted}) {{ console.log("FAIL {SUBJECTS[i]}"); process.exit(1); }}')
        elif lang == "rust": checks.append(f'if route{i}({q}) != {wanted} {{ println!("FAIL {SUBJECTS[i]}"); std::process::exit(1); }}')
        else: checks.append(f'if (route{i}({q}) != {wanted}) {{ puts("FAIL {SUBJECTS[i]}"); return 1; }}')
    try:
        with tempfile.TemporaryDirectory(prefix="nimagent-multilingual-oracle-") as directory:
            tmp=Path(directory)
            env={"PATH":os.environ.get("PATH",os.defpath),"HOME":directory,"TMPDIR":directory,"LANG":"C"}
            ext=multi.EXTENSIONS[lang]
            source=tmp/("probe"+ext)
            if lang=="python":
                text="import sys\n"+"".join(lines)+"\n".join(checks)+'\nprint("PASS")\n'
                command=[sys.executable,"-I","-S",str(source)]
            elif lang in {"javascript","typescript"}:
                text="".join(lines)+"\n".join(checks)+'\nconsole.log("PASS");\n'
                command=["node"]+(["--experimental-strip-types"] if lang=="typescript" else [])+[str(source)]
            elif lang=="rust":
                text="".join(lines)+"fn main() {\n"+"\n".join(checks)+'\nprintln!("PASS");\n}\n'
                command=[str(tmp/"probe")]
            else:
                text="#include <stdio.h>\n"+"".join(lines)+"int main(void) {\n"+"\n".join(checks)+'\nputs("PASS"); return 0;\n}\n'
                command=[str(tmp/"probe")]
            source.write_text(text,encoding="ascii")
            if lang in {"rust","c"}:
                if lang=="rust":
                    # A worker supplies the trusted absolute host compiler to
                    # both verifiers. Direct host-side tests may resolve it here.
                    compiler_path = Path(rustc if rustc is not None else resolve_rustc())
                    if not compiler_path.is_absolute() or not compiler_path.is_file() or not os.access(compiler_path, os.X_OK):
                        return 2,"ERROR rust toolchain"
                    compiler=[str(compiler_path),"--edition=2021",str(source),"-o",str(tmp/"probe")]
                else:
                    compiler=["cc","-std=c11",str(source),"-o",str(tmp/"probe")]
                compiled=subprocess.run(compiler,cwd=tmp,env=env,capture_output=True,timeout=40)
                if compiled.returncode: return 2,"ERROR compiler"
            execution=subprocess.run(command,cwd=tmp,env=env,capture_output=True,text=True,timeout=5)
            if execution.returncode==0 and execution.stdout=="PASS\n": return 0,"PASS "+digest
            if execution.returncode==1 and execution.stdout.strip() in {"FAIL "+SUBJECTS[i] for i in parsed}:
                return 1,execution.stdout.strip()
            return 2,"ERROR execution"
    except (OSError,subprocess.TimeoutExpired):
        return 2,"ERROR toolchain"


def main():
    # Separate trusted host preflight, before any candidate or agent exists.
    if len(sys.argv) == 3 and sys.argv[1] == "--resolve-rustc-output":
        try:
            Path(sys.argv[2]).write_text(resolve_rustc(), encoding="utf-8")
            return 0
        except (OSError, subprocess.TimeoutExpired):
            print("ERROR rust toolchain", flush=True)
            return 2
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--case", choices=REPAIR_CASES, required=True)
    parser.add_argument("--repetition", type=int, choices=range(1, 31), required=True)
    parser.add_argument("--nim", required=True)
    parser.add_argument("--hidden", action="store_true")
    parser.add_argument("--rustc", help="Host-resolved absolute compiler; tester-owned, not model input")
    args = parser.parse_args()
    rc, message = verify(args.root, args.case, args.repetition, args.nim, hidden=args.hidden, rustc=args.rustc)
    print(message, flush=True)
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
