#!/usr/bin/env python3
"""Offline gate: repository is Apache-2.0 (lot L1)."""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FORBIDDEN = (
    "NOT AN OPEN-SOURCE RELEASE",
    "PRIVATE / PROPRIETARY",
    "no general public license",
)
SCOPED = (
    ROOT / "LICENSE",
    ROOT / "README.md",
    ROOT / "nimagent.nimble",
)


def fail(message: str) -> None:
    print(f"FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def license_body(text: str) -> str:
    """Strip the optional leading copyright line required by lot L1."""
    lines = text.splitlines()
    i = 0
    if lines and lines[0].startswith("Copyright "):
        i = 1
    while i < len(lines) and lines[i].strip() == "":
        i += 1
    return "\n".join(lines[i:])


def main() -> None:
    license_path = ROOT / "LICENSE"
    notice_path = ROOT / "NOTICE"
    nimble_path = ROOT / "nimagent.nimble"

    if not license_path.is_file():
        fail("LICENSE missing")
    license_text = license_path.read_text(encoding="utf-8")
    body = license_body(license_text)
    if not body.lstrip().startswith("Apache License"):
        fail('LICENSE must begin with "Apache License" (after optional Copyright line)')
    if "Version 2.0, January 2004" not in license_text:
        fail('LICENSE must contain "Version 2.0, January 2004"')

    if not notice_path.is_file():
        fail("NOTICE missing")

    nimble = nimble_path.read_text(encoding="utf-8")
    if not re.search(r'(?m)^license\s*=\s*"Apache-2\.0"\s*$', nimble):
        fail('nimagent.nimble must contain license = "Apache-2.0"')

    scoped_paths = list(SCOPED)
    legal_dir = ROOT / "docs" / "legal"
    if legal_dir.is_dir():
        scoped_paths.extend(sorted(p for p in legal_dir.rglob("*") if p.is_file()))

    for path in scoped_paths:
        text = path.read_text(encoding="utf-8")
        for needle in FORBIDDEN:
            if needle in text:
                fail(f"{path.relative_to(ROOT)} still contains {needle!r}")

    print("PASS: Apache-2.0 license gate")


if __name__ == "__main__":
    main()
