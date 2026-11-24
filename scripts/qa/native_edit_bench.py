"""Run the Linux workEdit comparison on seeded fixtures with a fresh process per sample."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def git(cwd, *args):
    return subprocess.check_output(["git", "-C", str(cwd), *args], text=True).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--repeats", type=int, default=3)
    args = parser.parse_args()
    if not 1 <= args.repeats <= 100:
        parser.error("repeats must be between 1 and 100")
    binary = args.binary.resolve(strict=True)
    binary_sha = hashlib.sha256(binary.read_bytes()).hexdigest()
    for size, line_bytes in [(4096, 16), (65536, 64), (65536, 1024), (262144, 64)]:
        with tempfile.TemporaryDirectory(prefix="native-bench-") as tmp:
            root = Path(tmp)
            seed = root / "seed"
            seed.mkdir()
            lines = [(b"x" * (line_bytes - 1) + b"\n")] * (size // line_bytes)
            lines[len(lines) // 2] = b"unique marker".ljust(line_bytes - 1) + b"\n"
            (seed / "source.txt").write_bytes(b"".join(lines))
            git(seed, "init", "-q")
            git(seed, "add", "source.txt")
            git(seed, "-c", "user.name=Fixture", "-c", "user.email=fixture@invalid",
                "commit", "-qm", "fixture")
            sha = git(seed, "rev-parse", "HEAD")
            for index in range(args.repeats):
                order = ("git", "native") if index % 2 == 0 else ("native", "git")
                for backend in order:
                    with tempfile.TemporaryDirectory(dir=root) as trial:
                        repo = Path(trial) / "trial"
                        git(root, "clone", "-q", "--no-hardlinks", str(seed), str(repo))
                        receipt = Path(trial) / "measurement.json"
                        subprocess.run(
                            [str(binary), str(repo), str(Path(trial) / "state"), backend, sha, str(receipt)],
                            text=True, timeout=120, stdout=subprocess.DEVNULL, check=True)
                        row = json.loads(receipt.read_text())
                        row.update(binarySha256=binary_sha, baseCommit=sha, repeat=index,
                                   fixtureLineBytes=line_bytes)
                        print(json.dumps(row, sort_keys=True), flush=True)


if __name__ == "__main__":
    main()
