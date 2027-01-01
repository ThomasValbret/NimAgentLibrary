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


def browser_check(url, token, chromium):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        page = browser.new_page()
        page.set_default_timeout(10000)
        failures = []
        page.on("pageerror", lambda exc: failures.append(str(exc)))
        page.goto(url)
        page.fill("#token", token)
        page.click("#loginBtn")
        page.locator("#cards button:has-text('Observer')").first.click()
        page.wait_for_selector("text=En direct")
        page.click("#controlTab")
        page.select_option("#value-level", "expert")
        page.click("#settings div:has(#value-level) button")
        page.wait_for_selector("#value-recent")
        page.focus("#value-recent")
        with page.expect_response(lambda response: response.url == url + "/api" and
                                  response.request.post_data_json["action"] == "poll"):
            pass
        assert page.evaluate("document.activeElement.id") == "value-recent"
        page.fill("#instruction", "Hello")
        page.click("#turn")
        page.wait_for_selector("text=Reply from north")
        page.click("#telemetryTab")
        page.wait_for_selector("#eventList li")
        page.select_option("#view", "summary")
        page.wait_for_selector("#eventList meter")
        page.fill("#filter", "ConfigUpdated")
        page.select_option("#view", "json")
        page.wait_for_selector("#eventList pre")
        with page.expect_download() as download:
            page.click("#download")
        assert "jekConfigUpdated" in download.value.path().read_text()
        page.set_viewport_size({"width": 390, "height": 840})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        page.select_option("#endpoint", "south")
        page.wait_for_selector("#agentName:has-text('South')")
        assert "Reply from north" not in page.inner_text("#conversation")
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
                               control=dict(transport=control, port=int(proc.readline()), tokenEnv=CONTROL + id),
                               telemetry=dict(transport=trace, port=int(proc.readline()), tokenEnv=TRACE + id)))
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
                if path == merged and os.getenv("NIMAGENT_TEST_CHROMIUM"):
                    browser_check(url, token, os.environ["NIMAGENT_TEST_CHROMIUM"])
                    print("PASS Chromium, switching, settings and filtered telemetry export")
    print("PASS companion selection, standalone controllers, 2 agents, HTTP/TCP, independent credentials")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="remote-sdk-") as directory:
        main(Path(directory))
