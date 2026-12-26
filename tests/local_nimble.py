"""Dependency-free local SDK install in an isolated acceptance directory."""
from pathlib import Path


def local_nimble(packages: Path, executable="nimble"):
    packages.mkdir(parents=True, exist_ok=True)
    index = packages / "packages_official.json"
    if not index.exists():
        index.write_text("[]\n")
    return [executable, "--offline", "--useSystemNim", f"--nimbleDir:{packages}"]
