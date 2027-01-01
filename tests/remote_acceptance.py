"""Local multi-process acceptance. Optional Chromium uses the same endpoints."""
from contextlib import contextmanager, ExitStack
from pathlib import Path
import json
import os
import secrets
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
SUFFIX = ".exe" if os.name == "nt" else ""
AGENT = ROOT / "tests/consumers/remote/station.nim"
CONTROL = "NIMAGENT_CONTROL_TOKEN"
TRACE = "NIMAGENT_TELEMETRY_TOKEN"


@contextmanager
def process(args, env):
    child = subprocess.Popen(args, env=env, stdout=subprocess.PIPE, text=True)
    try:
        yield child.stdout
    finally:
        child.terminate()
        child.wait(timeout=10)
        child.stdout.close()


def build(path, flags, expected):
    subprocess.run([sys.executable, ROOT / "scripts/build_agent.py", AGENT, "--out-dir", path,
                    *flags], cwd=ROOT, timeout=300, check=True)
    assert {p.name for p in path.iterdir()} == {"station" + n + SUFFIX for n in ["", *expected]}
    assert b"CONSOLE OP" not in (path / ("station" + SUFFIX)).read_bytes()


def api(url, token, action, endpoint="", payload=None):
    data = {"action": action}
    if endpoint:
        data.update(endpoint=endpoint, payload=payload or {})
    req = urllib.request.Request(url + "/api", json.dumps(data).encode(), headers={
        "Origin": url, "Authorization": "Bearer " + token, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=10) as response:
        return json.load(response)


def browser_check(url, token, chromium, profile):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        page = browser.new_page()
        page.set_default_timeout(10000)
        failures = []
        page.on("pageerror", lambda exc: failures.append(str(exc)))
        page.on("dialog", lambda dialog: dialog.accept())
        page.goto(url)
        assert page.input_value("#theme") == "dune"
        page.select_option("#theme", "indigo")
        assert page.locator("html").get_attribute("data-theme") == "indigo"
        page.fill("#token", token)
        page.click("#loginBtn")
        page.locator("#cards article:has-text('North') button.primary:enabled").click()
        north = page.locator('[data-agent="north"]')
        if profile == "mixed":
            north.locator("#controlTab").click()
            north.locator("#instruction").fill("Private north draft")
            original = north.locator("#instruction").evaluate("e => getComputedStyle(e).backgroundColor")
            page.select_option("#theme", "papier")
            assert original != north.locator("#instruction").evaluate("e => getComputedStyle(e).backgroundColor")
            assert north.locator("#instruction").input_value() == "Private north draft"
            north.locator("#overviewBtn").click()
            north.locator("#route-control").select_option("north-control-2")
            north.locator("#acquire").wait_for()
            north.locator("#controlTab").click()
            assert north.locator("#instruction").input_value() == "Private north draft"
            assert north.locator("#route-control").input_value() == "north-control-2"
            north.locator("#telemetry").wait_for()
            page.select_option("#endpoint", "south")
            south = page.locator('[data-agent="south"]')
            south.locator("#testTab").click()
            south.locator("#startTests").wait_for()
            assert south.locator("#telemetry").is_hidden()
            assert page.locator("#telemetryTab").is_hidden()
            assert page.locator("#agentTabs .tabGroup").count() == 2
            page.click("#agentTabs button:has-text('North')")
            assert page.locator("#telemetryTab").is_visible()
            assert north.locator("#instruction").input_value() == "Private north draft"
        elif profile == "control":
            for mode in ["#controlTab", "#testTab"]:
                north.locator(mode).click()
                assert page.locator("#telemetryTab").is_hidden()
                assert north.locator("#openTelemetry").is_hidden()
                assert north.locator("#telemetry").is_hidden()
                assert "split" not in (north.locator("#desk").get_attribute("class") or "")
            north.locator("#sample-temperature").fill("0.4")
            north.locator(".step textarea").fill("Independent calibration")
            north.locator("#startTests").click()
            north.locator("#results .result").wait_for()
        elif profile == "telemetry":
            assert north.locator("#controlTab").is_hidden()
            assert north.locator("#testTab").is_hidden()
            assert north.locator("#acquire").is_hidden()
            north.locator("#openTelemetry").click()
            north.locator("#eventList li").first.wait_for()
        else:
            north.locator("#openTelemetry").click()
            north.locator("#traceState:has-text('En direct')").wait_for()
            north.locator("#controlTab").click()
            north.locator("#value-level").select_option("expert")
            north.locator("#settings div:has(#value-level) button").click()
            north.locator("#value-recent").focus()
            with page.expect_response(lambda response: response.url == url + "/api" and
                                      response.request.post_data_json["action"] == "poll"):
                pass
            assert page.evaluate("document.activeElement.shadowRoot?.activeElement?.id") == "value-recent"
            north.locator("#instruction").fill("Hello")
            north.locator("#turn").click()
            north.locator("#conversation:has-text('Reply from north')").wait_for()
            page.click("#telemetryTab")
            north.locator("#eventList li").first.wait_for()
            north.locator("#view").select_option("summary")
            north.locator("#eventList meter").first.wait_for()
            north.locator("#filter").fill("ConfigUpdated")
            north.locator("#view").select_option("json")
            north.locator("#eventList pre").first.wait_for()
            with page.expect_download() as download:
                north.locator("#download").click()
            assert "jekConfigUpdated" in download.value.path().read_text()
            north.locator("#archiveFile").set_input_files(download.value.path())
            north.locator("#archiveNotice:has-text('lecture locale')").wait_for()
            assert north.locator("#scope").input_value() == "archive"
            north.locator("#eventList pre").first.wait_for()
            page.set_viewport_size({"width": 390, "height": 840})
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
            north.locator("#controlTab").click()
            north.locator("#instruction").fill("Draft from north")
            north.locator("#testTab").click()
            north.locator(".step textarea").fill("First")
            north.locator(".step input").fill("Calibration")
            north.locator("#addStep").click()
            north.locator(".step textarea").last.fill("Next")
            north.locator("#sample-temperature").fill("0.3")
            north.locator("#startTests").click()
            page.select_option("#endpoint", "south")
            south = page.locator('[data-agent="south"]')
            south.locator("#controlTab").click()
            south.locator("#instruction").fill("Draft from south")
            assert "Reply from north" not in south.locator("#conversation").inner_text()
            assert page.locator("#agentTabs .tabGroup").count() == 2
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
            page.click("#agentTabs button:has-text('North')")
            north.locator("#progress:has-text('2 tours terminés')").wait_for()
            with page.expect_download() as results:
                north.locator("#exportResults").click()
            report = json.loads(results.value.path().read_text(encoding="utf-8"))
            assert [r["text"] for r in report["results"]] == ["Calibration 1", "Calibration 2"]
            assert all(r["sampling"]["temperature"] == 0.3 for r in report["results"])
            assert report["results"][0]["matched"]
            north.locator("#controlTab").click()
            assert north.locator("#instruction").input_value() == "Draft from north"
            page.click("#agentTabs button[aria-label='Fermer North']")
            page.wait_for_selector('[data-agent="north"]', state="detached")
            page.click("#agentTabs button:has-text('South')")
            assert south.locator("#instruction").input_value() == "Draft from south"
        page.click("#disconnectBtn")
        page.wait_for_selector("#login")
        assert not failures, failures
        browser.close()


def main(root):
    merged, split = root / "merged", root / "split"
    build(merged, [], [".console"])
    build(split, ["--separate"], [".control", ".telemetry"])
    build(root / "solo", ["--agent-only"], [])
    build(root / "read", ["--define=noController"], [".console"])
    build(root / "write", ["--define=noTelemetry"], [".console"])
    build(root / "none", ["--define=noController", "--define=noTelemetry"], [])
    with ExitStack() as stack:
        agents = []
        env = dict(os.environ)
        for id, control, trace in [("north", "http", "socket"), ("south", "socket", "http")]:
            # Unique credentials for each of the four endpoints.
            a, b = secrets.token_hex(), secrets.token_hex()
            env[CONTROL + id], env[TRACE + id] = a, b
            proc = stack.enter_context(process([merged / ("station" + SUFFIX), id],
                                               {**os.environ, CONTROL: a, TRACE: b}))
            agents.append(dict(id=id, label=id.title(),
                               control=dict(direction="controller", transport=control, port=int(proc.readline()), tokenEnv=CONTROL + id),
                               telemetry=dict(direction="controller", transport=trace, port=int(proc.readline()), tokenEnv=TRACE + id)))
        fleet = root / "fleet.json"
        fleet.write_text(json.dumps({"agents": agents}), encoding="utf-8")
        for path, profile, expected in [(merged, "console", {"control", "trace"}),
                                        (split, "control", {"control"}), (split, "telemetry", {"trace"}),
                                        (root / "read", "console", {"trace"}),
                                        (root / "write", "console", {"control"})]:
            selected = env.copy()
            for id in ["north", "south"]:
                if "trace" not in expected:
                    del selected[TRACE + id]
                if "control" not in expected:
                    del selected[CONTROL + id]
            with process([path / ("station." + profile + SUFFIX), fleet], selected) as proc:
                url, token = proc.readline().strip(), proc.readline().strip()
                assert url.startswith("http://127.0.0.1:") and len(token) == 64
                rows = api(url, token, "catalog")["endpoints"]
                assert all(set(r) == {"id", "agent", "kind", "transport", "label"} for r in rows)
                assert {r["kind"] for r in rows} == expected
                assert len(rows) == 2 * len(expected)
                for id in ["north", "south"]:
                    if "control" in expected:
                        hello = api(url, token, "connect", id + "-control")
                        conn = hello["connection"]
                        frame = dict(version=1, session=hello["session"], connection=conn,
                                     request=hello["nextRequest"], kind="control", control="steps", text="4")
                        body = dict(connection=conn, frame=frame)
                        assert api(url, token, "submit", id + "-control", body)["kind"] == "ack"
                        assert api(url, token, "submit", id + "-control", body)["code"] == "request_sequence"
                        result = api(url, token, "poll", id + "-control", dict(connection=conn, after=0))
                        assert result["lastReceipt"]["status"] == "returned"
                        api(url, token, "disconnect", id + "-control", dict(connection=conn))
                    if "trace" in expected:
                        rows = api(url, token, "read", id + "-trace", {"after": 0})["records"]
                        assert rows[0]["event"]["kind"] == "jekConfigUpdated"
                        try:
                            api(url, token, "connect", id + "-trace")
                        except urllib.error.HTTPError as error:
                            assert error.code == 400
                        else:
                            raise AssertionError("Control request reached telemetry")
                if path in (merged, split) and os.getenv("NIMAGENT_TEST_CHROMIUM"):
                    browser_check(url, token, os.environ["NIMAGENT_TEST_CHROMIUM"], profile)
                    print("PASS Chromium", profile)
        if os.getenv("NIMAGENT_TEST_CHROMIUM"):
            # A combined bridge facing an actual control-only agent alongside a dual-route agent.
            env["NIMAGENT_ALT_TOKEN"] = secrets.token_hex()
            dual = stack.enter_context(process([merged / ("station" + SUFFIX), "north", "extra"],
                {**env, CONTROL: env[CONTROL + "north"], TRACE: env[TRACE + "north"]}))
            single = stack.enter_context(process([root / "write" / ("station" + SUFFIX), "south"],
                {**os.environ, CONTROL: env[CONTROL + "south"]}))
            agents[0]["control"]["port"] = int(dual.readline())
            agents[0]["telemetry"]["port"] = int(dual.readline())
            agents[0]["control"] = [agents[0]["control"], dict(direction="controller", transport="socket", port=int(dual.readline()),
                                                              tokenEnv="NIMAGENT_ALT_TOKEN")]
            agents[1]["control"]["port"] = int(single.readline())
            del agents[1]["telemetry"]
            fleet.write_text(json.dumps({"agents": agents}), encoding="utf-8")
            with process([merged / ("station.console" + SUFFIX), fleet], env) as proc:
                browser_check(proc.readline().strip(), proc.readline().strip(),
                              os.environ["NIMAGENT_TEST_CHROMIUM"], "mixed")
            print("PASS Chromium mixed fleet, route switch and per-agent telemetry")
    print("PASS companion selection, standalone controllers, 2 agents, HTTP/TCP, independent credentials")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="remote-sdk-") as directory:
        main(Path(directory))
