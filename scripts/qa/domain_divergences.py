"""Fail when a watched contract domain changes without a covering divergence entry.

Usage:
  python3 scripts/qa/domain_divergences.py <before_sha> <after_sha>

Reads docs/contracts/divergences.json at <after_sha>. For each domain whose
watched paths intersect the changed file set, requires at least one registry
entry with matching domain whose coversPaths intersect those changes.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path


REGISTRY = Path("docs/contracts/divergences.json")


def git_show(sha: str, path: str) -> str | None:
    try:
        return subprocess.check_output(
            ["git", "show", f"{sha}:{path}"], stderr=subprocess.DEVNULL, text=True
        )
    except subprocess.CalledProcessError:
        return None


def changed_paths(before: str, after: str) -> list[str]:
    if not before.strip("0"):
        out = subprocess.check_output(
            ["git", "ls-tree", "-r", "--name-only", after], text=True
        )
        return [line for line in out.splitlines() if line]
    out = subprocess.check_output(
        ["git", "diff", "--name-only", "--no-renames", before, after], text=True
    )
    return [line for line in out.splitlines() if line]


def path_matches(watched: str, changed: str) -> bool:
    if watched.endswith("/"):
        return changed.startswith(watched) or changed == watched.rstrip("/")
    return changed == watched


def domain_hits(domains: dict, changed: list[str]) -> dict[str, list[str]]:
    hits: dict[str, list[str]] = {}
    for name, meta in domains.items():
        watched = meta.get("watchedPaths", [])
        matched = [p for p in changed if any(path_matches(w, p) for w in watched)]
        # Changing only the registry file must not require a new entry by itself.
        matched = [p for p in matched if p != str(REGISTRY)]
        if matched:
            hits[name] = matched
    return hits


def entry_covers(entry: dict, domain: str, matched: list[str]) -> bool:
    if entry.get("domain") != domain:
        return False
    covers = entry.get("coversPaths") or []
    if not covers:
        return False
    return any(any(path_matches(c, p) for c in covers) for p in matched)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    args = parser.parse_args()

    raw = git_show(args.after, str(REGISTRY))
    if raw is None:
        print(f"FAIL: missing {REGISTRY} at {args.after}", file=sys.stderr)
        return 1
    try:
        registry = json.loads(raw)
    except json.JSONDecodeError as exc:
        print(f"FAIL: invalid JSON in {REGISTRY}: {exc}", file=sys.stderr)
        return 1

    domains = registry.get("domains") or {}
    entries = registry.get("entries") or []
    if not isinstance(domains, dict) or not isinstance(entries, list):
        print(f"FAIL: {REGISTRY} requires domains object and entries array", file=sys.stderr)
        return 1

    changed = changed_paths(args.before, args.after)
    hits = domain_hits(domains, changed)
    if not hits:
        print("OK: no watched contract domain changed")
        return 0

    failures = []
    for domain, matched in sorted(hits.items()):
        if not any(entry_covers(e, domain, matched) for e in entries):
            failures.append(
                f"domain {domain} changed ({', '.join(matched)}) without covering "
                f"entry in {REGISTRY}"
            )
    if failures:
        for line in failures:
            print(f"FAIL: {line}", file=sys.stderr)
        return 1

    for domain, matched in sorted(hits.items()):
        print(f"OK: domain {domain} covered for {len(matched)} path(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
