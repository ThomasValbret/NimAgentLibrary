"""Verify the union of actual Nimble shard commands is exactly the local suite."""
from collections import Counter
import os
from pathlib import Path
import shlex
import subprocess
import sys


LOCAL_NIMBLE = Path(__file__).resolve().parents[2] / "tests/local_nimble.py"


def inventory(task, index, count):
    env = dict(os.environ, NIMAGENT_QA_LIST="1",
               NIMAGENT_QA_SHARD_INDEX=str(index),
               NIMAGENT_QA_SHARD_COUNT=str(count))
    result = subprocess.run([sys.executable, str(LOCAL_NIMBLE), task],
                            env=env, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    if result.returncode:
        # Keep the actual diagnostic in CI; CalledProcessError alone hides it.
        print(f"Nimble inventory failed: {task}, shard {index}/{count}", file=sys.stderr)
        print(result.stdout, file=sys.stderr, end="")
        result.check_returncode()
    commands = [line.removeprefix("QA_COMMAND ") for line in result.stdout.splitlines()
                if line.startswith("QA_COMMAND ")]
    assert commands, (task, index, count, result.stdout)
    return Counter(commands)


def main():
    for task, count in (("test", 4), ("examples", 2)):
        full = inventory(task, 0, 1)
        assert all(n == 1 for n in full.values()), (task, full)
        if task == "test":
            # A missing suite would also be missing from every shard.
            tests = LOCAL_NIMBLE.parent
            standalone = {p.name for p in tests.glob("test_*.nim")}
            # This one needs the composition examples copied beside it in a2_ci.sh.
            standalone.discard("test_installed_composition.nim")
            selected = {Path(arg).name for cmd in full for arg in shlex.split(cmd)
                        if Path(arg).parent == Path("tests") and arg.endswith(".nim")}
            assert not standalone - selected, ("missing Nimble suites", sorted(standalone - selected))
        combined = Counter()
        for index in range(count):
            shard = inventory(task, index, count)
            assert not (combined & shard), (task, index, combined & shard)
            combined.update(shard)
            print(task, index, len(shard), "commands")
        assert full == combined, (task, full - combined, combined - full)
        print("PASS", task, len(full), "unique commands covered exactly once")


if __name__ == "__main__":
    main()
