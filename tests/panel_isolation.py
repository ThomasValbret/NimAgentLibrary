"""Verify the linked surface of ordinary consumer programs on Linux (Nim + nm)."""
import os
from pathlib import Path
import subprocess
import tempfile

from consumer_isolation import assert_absent_entrypoints, linked_entrypoints
from harness_binary_acceptance import tui_session

ROOT = Path(__file__).resolve().parents[1]
PANELS = {
    "conversation()": {"conversation", "runResult"},
    "terminal()": {"chatLoop", "pumpTerminal"},
    "telemetry()": {"telemetryText", "trackPrices", "bundledPrices"},
    "context()": {"contextText"},
    "traces()": {"tracePage"},
    "providers()": {"modelAction"},
    "settings()": {"settingEditor"},
}
ALL = set.union(*PANELS.values())
WIDGET = 'tab("Mission", [text("Bonjour")])'


def check(directory, name, surface, components):
    # The full case is a positive control for every symbol used as evidence.
    expected = set().union(*(PANELS.get(item, set()) for item in components))
    expected.add("openWindow" if surface == "gui" else "runTabs")
    adapter = "gui" if surface == "gui" else "terminal"
    app = directory / "consumer.nim"
    standalone = name == "sevenTui"
    model = 'model = newScriptedProvider([assistantMsg("panel-accepted")])' if standalone else "offline = true"
    app.write_text(f'''import nimagent
import "nimagent/interface/{adapter}"
{"import nimagent/testing" if standalone else ""}
let surface = {surface}(theme = dune, tabs = [{", ".join(components)}])
let a = newAgent(modules = [surface], {model})
a.start()
''', encoding="utf-8")
    binary = directory / name
    subprocess.run(["nim", "c", "--hints:off", "--parallelBuild:3", "-d:release",
                    "--opt:size", "-d:nimagentProfile=offline", f"--path:{ROOT / 'src'}",
                    f"--nimcache:{directory / 'cache'}", f"-o:{binary}", str(app)],
                   cwd=ROOT, check=True)
    symbols = ALL | {"openWindow", "runTabs", "runWindow", "saveSessionCopy"}
    assert_absent_entrypoints(binary, sorted(symbols - expected))
    for symbol in sorted(expected):
        assert linked_entrypoints(binary, [symbol]), f"missing {symbol} in {name}"
    if surface == "tui":
        assert b"libgtk-3" not in binary.read_bytes()
    if standalone:
        output = tui_session(binary, [], ["hello", "/quit"], directory, os.environ)
        assert "panel-accepted" in output and "rsCompleted" in output, output
    print(f"{name}: {binary.stat().st_size} bytes, verified {len(expected)} entrypoints", flush=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="nimagent-panels-") as work:
        for case in [("miniGui", "gui", [WIDGET]), ("miniTui", "tui", [WIDGET]),
                     ("traceTui", "tui", ["traces()"]), ("statsGui", "gui", ["telemetry()"]),
                     ("chatGui", "gui", ["conversation()"]), ("sevenGui", "gui", list(PANELS)),
                     ("sevenTui", "tui", ["terminal()", *[p for p in PANELS if p != "terminal()"]])]:
            check(Path(work), *case)
