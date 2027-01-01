"""Verify specialized imports and shared contracts from an installed package, offline."""
import os
from pathlib import Path
import shutil
import tempfile
from local_nimble import local_nimble

from sdk_acceptance import ROOT, run


def main():
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    with tempfile.TemporaryDirectory(prefix="nimagent-capabilities-") as directory:
        directory = Path(directory)
        packages = directory / "packages"
        run([*local_nimble(packages), "-y", "install"], ROOT, env)
        consumer = directory / "consumer"
        consumer.mkdir()
        shutil.copy2(ROOT / "tests/consumers/sdk_capabilities/main.nim", consumer)
        # Checking the guard in isolation catches accidental imports of the agent runtime.
        probe = consumer / "patch_consumer.nim"
        probe.write_text("import nimagent/workspace/patch_guard\n")
        log = run(["nim", "check", "--processing:filenames", "--listFullPaths:on",
                   f"--nimblePath:{packages / 'pkgs2'}", probe.name], consumer, env)
        assert str(packages) in log and "/nimagent/workspace/patch_guard.nim [Processing]" in log
        for domain in ("core/procedure", "core/execution", "memory/session", "providers/base"):
            assert f"/nimagent/{domain}.nim [Processing]" not in log, domain
        for profile, flag in {
            "standard": "-d:nimagentProfile=standard", "offline": "-d:nimagentProfile=offline",
            "openai": "-d:nimagentProfile=openai", "minimal": "-d:nimagentMinimal",
            "noRag": "-d:noRag", "noSkills": "-d:noSkills",
        }.items():
            output = run(["nim", "c", "-r", flag,
                          f"--nimblePath:{packages / 'pkgs2'}",
                          f"--nimcache:{directory / ('cache-' + profile)}",
                          f"-o:{consumer / profile}", "main.nim"], consumer, env)
            assert "PASS installed capabilities:" in output, output
            print(f"PASS installed capabilities ({profile})", flush=True)
        for example, expected in [("first_run", "Hello"), ("first_tool", "42"), ("checked_tool", "42")]:
            source = ROOT / "examples/start" / (example + ".nim")
            shutil.copy2(source, consumer)
            output = run(["nim", "c", "-r", "--hints:off", "-d:nimagentProfile=offline",
                          f"--nimblePath:{packages / 'pkgs2'}",
                          f"--nimcache:{directory / 'cache-offline'}",
                          f"-o:{consumer / example}", source.name], consumer, env)
            assert output.strip().splitlines()[-1] == expected, output
            print(f"PASS installed example ({example})", flush=True)


if __name__ == "__main__":
    main()
