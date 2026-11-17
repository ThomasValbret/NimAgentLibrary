"""Verify specialized imports and shared contracts from an installed package, offline."""
import os
from pathlib import Path
import shutil
import tempfile
from sdk_acceptance import ROOT, run


def main():
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    with tempfile.TemporaryDirectory(prefix="nimagent-capabilities-") as directory:
        directory = Path(directory)
        packages = directory / "packages"
        run(["nimble", f"--nimbleDir:{packages}", "-y", "install"], ROOT, env)
        consumer = directory / "consumer"
        consumer.mkdir()
        shutil.copy2(ROOT / "tests/consumers/sdk_capabilities/main.nim", consumer)
        for profile in ["standard", "offline", "openai"]:
            output = run(["nim", "c", "-r", f"-d:nimagentProfile={profile}",
                          f"--nimblePath:{packages / 'pkgs2'}",
                          f"--nimcache:{directory / ('cache-' + profile)}",
                          f"-o:{consumer / profile}", "main.nim"], consumer, env)
            assert "PASS installed capabilities:" in output, output
            print(f"PASS installed capabilities ({profile})", flush=True)


if __name__ == "__main__":
    main()
