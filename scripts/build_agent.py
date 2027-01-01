"""Compile an SDK consumer and its companions without running the consumer."""
import argparse
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CONTROLLER = ROOT / "src/nimagent/remote/controller.nim"
KINDS = ("control", "telemetry")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--out-dir", type=Path, default=Path("build"))
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--agent-only", action="store_true")
    group.add_argument("--separate", action="store_true")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--define", action="append", default=[], help="Nim define for the agent")
    args = parser.parse_args()
    if args.source.suffix != ".nim" or not args.source.is_file():
        parser.error("Expected an existing .nim program")
    args.out_dir.mkdir(parents=True, exist_ok=True)
    suffix = ".exe" if os.name == "nt" else ""
    common = ["nim", "c", "--path:" + str(ROOT / "src")]
    if args.release:
        common.append("-d:release")

    def build(src, name, flags):
        target = (args.out_dir / (name + suffix)).absolute()
        subprocess.run([*common, *flags, "-o:" + str(target), str(src.absolute())], check=True)
        print(target, flush=True)
        return target

    flags = ["-d:" + value for value in args.define]
    if not args.agent_only:
        flags.append("-d:nimagentBundle")
    name = args.source.stem
    agent = build(args.source, name, flags)
    if args.agent_only:
        return
    # The markers are emitted by retained factories, including indirect imports.
    # No execution, source heuristics, debug symbols or shell expansion required.
    data = agent.read_bytes()
    kinds = [k for k in KINDS if ("nimagent:companion:v1:" + k).encode() in data]
    if not kinds:
        return
    profiles = kinds if args.separate else ["both" if len(kinds) == 2 else kinds[0]]
    for profile in profiles:
        label = profile if args.separate else "console"
        build(CONTROLLER, name + "." + label, ["-d:nimagentConsole=" + profile])


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
