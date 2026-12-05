#!/usr/bin/env python3
"""Publish reviewed navigation pages to the separate GitHub wiki, explicitly."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
REMOTE = "https://github.com/ThomasValbret/NimAgentLibrary.wiki.git"
MARKER = "<!-- nimagent-wiki-managed -->"
PAGES = ("Home.md", "Getting-started.md", "Agent-composition.md",
         "Tools-and-confinement.md", "Context-and-memory.md",
         "Durability-and-autonomy.md", "API-and-contracts.md",
         "Qualification-and-operations.md", "_Sidebar.md", "_Footer.md")


def git(*args, cwd=ROOT, capture=False):
    return subprocess.run(["git", *args], cwd=cwd, check=True,
                          text=True, capture_output=capture).stdout


def stage_pages(source, target, adopt=False):
    # Preflight every page before changing any; refuse symlinks/nonfiles.
    for name in PAGES:
        src, dst = source / name, target / name
        if src.is_symlink() or not src.is_file() or MARKER not in src.read_text(encoding="utf-8"):
            raise ValueError(f"Invalid managed source: {name}")
        if dst.is_symlink() or (dst.exists() and not dst.is_file()):
            raise ValueError(f"Invalid wiki destination: {name}")
        if dst.exists() and MARKER not in dst.read_text(encoding="utf-8") and not adopt:
            raise ValueError(f"Unmanaged wiki page {name}; review before --adopt-existing")
    changed = []
    for name in PAGES:
        src, dst = source / name, target / name
        if not dst.exists() or src.read_bytes() != dst.read_bytes():
            shutil.copyfile(src, dst)
            changed.append(name)
    return changed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Commit and push managed pages")
    parser.add_argument("--adopt-existing", action="store_true",
                        help="After reviewing, adopt existing unmarked pages; their history is retained")
    args = parser.parse_args()
    if git("status", "--porcelain", "--", "docs/wiki", capture=True).strip():
        raise SystemExit("Wiki source must be committed and clean")
    revision = git("rev-parse", "HEAD", capture=True).strip()
    with tempfile.TemporaryDirectory(prefix="nimagent-wiki-") as directory:
        target = Path(directory) / "wiki"
        try:
            git("clone", "--", REMOTE, str(target))
        except subprocess.CalledProcessError:
            raise SystemExit("Wiki clone failed: initialize Home and verify wiki write access")
        changed = stage_pages(ROOT / "docs/wiki", target, args.adopt_existing)
        if not changed:
            print("Wiki already synchronized")
            return
        print("Managed pages to change:", ", ".join(changed))
        if not args.apply:
            print("Dry run: remote unchanged. Use --apply to publish.")
            return
        git("add", "--", *changed, cwd=target)
        git("-c", "user.name=NimAgent documentation", "-c",
            "user.email=41898282+github-actions[bot]@users.noreply.github.com",
            "commit", "-m", "Sync navigation from " + revision, cwd=target)
        git("push", "origin", "HEAD", cwd=target)
        print("Wiki push completed; verify the published pages on GitHub.")


if __name__ == "__main__":
    main()
