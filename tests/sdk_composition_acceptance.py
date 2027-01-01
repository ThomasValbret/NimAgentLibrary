"""Install the SDK, inspect four linked binaries and operate a real TUI over a PTY."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from consumer_isolation import assert_absent_entrypoints
from harness_binary_acceptance import tui_session
from local_nimble import local_nimble
from sdk_acceptance import ROOT, run


def main():
    env = {k: v for k, v in os.environ.items()
           if not k.endswith("API_KEY") and not k.startswith("NIMAGENT_COSTS_")}
    with tempfile.TemporaryDirectory(prefix="nimagent-composition-") as work:
        root = Path(work)
        packages = root / "packages"
        run([*local_nimble(packages), "-y", "install"], ROOT, env)
        assert not list(packages.rglob("workbench.nim")), "example installed as SDK"
        for name, entries in [("embedded", ""), ("terminal", ", tui(stream = false)"),
                              ("arguments", ", cli()"), ("mixed", ", tui(stream = false), cli()")]:
            source = root / "main.nim"
            entry = "quit(a.start())" if entries else "doAssert a.config.maxSteps == 5"
            source.write_text(f"""import nimagent
import nimagent/testing
let a = newAgent(modules = [memory(), lifecycle(5), planning(){entries}],
  model = newScriptedProvider([assistantMsg("accepted-turn")]))
{entry}
""")
            binary = root / name
            flags = ["-d:withCli"] if entries else []
            run(["nim", "c", "--hints:off", "-d:release", "--opt:size", "--parallelBuild:2",
                 "-d:nimagentProfile=offline", "-d:nimagentMinimal", *flags,
                 f"--nimblePath:{packages / 'pkgs2'}", f"--nimcache:{root / 'cache'}",
                 f"-o:{binary}", source.name], root, env)
            absent = ["newOllamaProvider", "newOpenAIProvider", "startDelegation",
                      "attachDocumentary", "newWorkTools", "deepResearchModule"]
            if name in ("embedded", "terminal"):
                absent.extend(["parseCliOptions", "runCliMain", "runCliEntry"])
            if name in ("embedded", "arguments"):
                absent.extend(["chatLoop", "editSettings"])
            assert_absent_entrypoints(binary, absent)
            if shutil.which("strip"):
                subprocess.run(["strip", "-o", str(root / "stripped"), str(binary)], check=True)
                print(name, (root / "stripped").stat().st_size, "bytes stripped", flush=True)
            if name == "embedded":
                run([str(binary)], root, env)
            if name in ("arguments", "mixed"):
                output = run([str(binary), "--level", "expert", "--steps", "2",
                              "--strategy", "direct", "--settings"], root, env)
                assert "Étapes par exécution = 2" in output and "Méthode de travail = direct" in output, output
                assert "--recent" in output and "--tool-" not in output, output
                assert "accepted-turn" in run([str(binary), "--strategy", "direct",
                                               "--prompt", "Hello"], root, env)
                for args in [["--steps", "6"], ["--tool-add", "true"]] + (
                        [["--interactive"]] if name == "arguments" else []):
                    result = subprocess.run([str(binary), *args], env=env, cwd=root,
                                            capture_output=True, timeout=10)
                    assert result.returncode == 64, (args, result)
            if name in ("terminal", "mixed"):
                args = ["--ignored"] if name == "terminal" else []
                observed = tui_session(binary, args, ["/settings", "/menu\n1\n2\n0", "/settings",
                    "/steps 3", "/strategy direct", "Hello", "/activity", "/settings", "/quit"], root, env)
                for expected in ["Réglages · simple", "Choix >", "Réglages · detailed",
                                 "/recent", "Étapes par exécution = 3", "accepted-turn",
                                 "RunCompleted", "Journal ·", "scripted  ·  direct"]:
                    assert expected in observed, (expected, observed)
                assert "/recent" not in observed.split("Choix >", 1)[0], observed
            print(f"PASS installed composition ({name})", flush=True)


if __name__ == "__main__":
    main()
