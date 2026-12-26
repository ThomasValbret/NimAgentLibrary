"""Dependency-free Nimble commands in isolated package directories."""
from pathlib import Path
import subprocess
import sys
import tempfile


def local_nimble(packages: Path, executable="nimble"):
    packages.mkdir(parents=True, exist_ok=True)
    index = packages / "packages_official.json"
    if not index.exists():
        index.write_text("[]\n")
    return [executable, "--offline", "--useSystemNim", f"--nimbleDir:{packages}"]

def run_task(args):
    """Run a repository QA task with no registry or toolchain downloads."""
    if not args:
        raise ValueError("A Nimble task is required")
    with tempfile.TemporaryDirectory(prefix="nimagent-nimble-task-") as directory:
        return subprocess.run([*local_nimble(Path(directory)), *args]).returncode


if __name__ == "__main__":
    sys.exit(run_task(sys.argv[1:]))
