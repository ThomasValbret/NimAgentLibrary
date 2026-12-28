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
        expr = r"quantity \* ([1-9][0-9]?) \+ ([1-9][0-9]?)"
        if case.endswith("-clamp"):
            expr = r"min\(" + expr + r", ([1-9][0-9]?)\)"
        match = re.fullmatch(r"proc " + SUBJECTS[i] + r"Dispatch\*\(quantity: int\): int =\n  result = " + expr + r"\n", body)
        if not match:
            return None, None, "unsupported_source"
        parsed[i] = tuple(map(int, match.groups()))
    digest = hashlib.sha256("".join(n + "\n" + b for n, b in rows.items()).encode()).hexdigest()
    return digest, parsed, None


def verify(root, case, repetition, nim, *, hidden=False):
    digest, parsed, failure = observe(root, case, repetition)
    if failure:
        return 1, "FAIL " + failure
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--case", choices=REPAIR_CASES, required=True)
    parser.add_argument("--repetition", type=int, choices=range(1, 31), required=True)
    parser.add_argument("--nim", required=True)
    parser.add_argument("--hidden", action="store_true")
    args = parser.parse_args()
    rc, message = verify(args.root, args.case, args.repetition, args.nim, hidden=args.hidden)
    print(message, flush=True)
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
