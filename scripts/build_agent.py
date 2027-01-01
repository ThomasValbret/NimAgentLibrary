"""Compile an SDK consumer and its companions without running the consumer."""
import argparse
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CONTROLLER = ROOT / "src/nimagent/remote/controller.nim"
DESKTOP = ROOT / "packages/desktop/src/nimagent_desktop.nim"
KINDS = ("control", "telemetry")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--out-dir", type=Path, default=Path("build"))
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--agent-only", action="store_true")
    group.add_argument("--separate", action="store_true")
    parser.add_argument("--direction", choices=["agent", "controller", "both"], default="both",
                        help="Connection initiator allowed in both binaries (both defaults to agent)")
    parser.add_argument("--relay", action="store_true", help="Include the opt-in inference relay in the control companion")
    ui = parser.add_mutually_exclusive_group()
    ui.add_argument("--desktop", action="store_true", help="Build a native desktop companion for the declared services")
    ui.add_argument("--gui-only", action="store_true", help="Omit the native remote terminal from the companion")
    parser.add_argument("--setup", action="store_true", help="Ask for connection settings before serving")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--define", action="append", default=[], help="Nim define for the agent")
    args = parser.parse_args()
    if args.desktop and args.agent_only:
        parser.error("--desktop requires a companion")
    if args.source.suffix != ".nim" or not args.source.is_file():
        parser.error("Expected an existing .nim program")
    args.out_dir.mkdir(parents=True, exist_ok=True)
    suffix = ".exe" if os.name == "nt" else ""
    common = ["nim", "c", "--path:" + str(ROOT / "src")]
    common.append("-d:nimagentDirection=" + args.direction)
    if args.release:
        common.append("-d:release")

    def build(src, name, flags):
        target = (args.out_dir / (name + suffix)).absolute()
        subprocess.run([*common, *flags, "-o:" + str(target), str(src.absolute())], check=True)
        print(target, flush=True)
        return target

    flags = ["-d:" + value for value in args.define]
    if any(value.split("=", 1)[0].split(":", 1)[0].lower() == "nimagentdirection" for value in args.define):
        parser.error("Use --direction so both binaries agree")
    if args.setup:
        flags.append("-d:nimagentSetup")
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
    families = ("openai", "allmodels", "anthropic", "gemini", "ollama", "lmstudio", "llamacpp")
    providers = [family for family in families
                 if ("nimagent:companion:v1:provider:" + family + ";").encode() in data]
    if args.relay and not providers:
        providers = list(families)
    if providers and "control" not in kinds:
        parser.error("--relay requires a control module")
    if not kinds:
        return
    profiles = kinds if args.separate else ["both" if len(kinds) == 2 else kinds[0]]
    for profile in profiles:
        label = profile if args.separate else "console"
        options = ["-d:nimagentConsole=" + profile]
        if args.gui_only:
            options.append("-d:nimagentGuiOnly")
        if providers and profile != "telemetry":
            options.extend(["-d:nimagentRelay", "-d:ssl", "-d:nimagentRelayProviders=" + ",".join(providers)])
        if args.desktop:
            options.append("-d:nimagentBundle")
        build(DESKTOP if args.desktop else CONTROLLER, name + "." + label, options)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
