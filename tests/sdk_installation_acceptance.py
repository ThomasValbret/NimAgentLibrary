"""Exercise the documented local installation, ZIP receipt and checkout relocation.

No model calls. Reuses sdk_acceptance.Fixture and the existing SDK consumer.
Remote acquisition is opt-in; default acquisition uses only this Git repository.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import http.server

sys.dont_write_bytecode = True
from local_nimble import local_nimble

from sdk_acceptance import ROOT, OBSERVED, run
from sdk_convergence_acceptance import ProtocolFixture as Fixture


def marked_block(document, marker, language):
    match = re.search(r"<!-- " + re.escape(marker) + r" -->\s*```" + language + r"\n(.*?)\n```", document, re.S)
    assert match, marker
    return match.group(1) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-repo", default=str(ROOT), help="Git source; defaults to local acquisition")
    parser.add_argument("--archive", type=Path, help="Identified ZIP already obtained with authorized access")
    parser.add_argument("--revision", default="HEAD", help="Commit in the local repository to qualify; defaults to the current checkout")
    parser.add_argument("--report", type=Path, default=ROOT / "build/installation-evidence.json")
    args = parser.parse_args()
    guide = (ROOT / "docs/getting_started.md").read_text()
    readme = (ROOT / "README.md").read_text()
    revision = run(["git", "rev-parse", "--verify", args.revision + "^{commit}"], ROOT, os.environ.copy()).strip()
    assert re.fullmatch(r"[0-9a-f]{40}", revision), revision
    selection = marked_block(guide, "sdk-revision-select", "bash")
    assert selection == marked_block(readme, "sdk-revision-select", "bash")
    # Exercise the exact documented Bash guard, including the negative cases.
    selection_env = os.environ.copy()
    selection_env.pop("SDK_REV", None)
    for invalid in [None, "", "main", "59807e0", "g" * 40, "a" * 41]:
        candidate_env = selection_env.copy()
        if invalid is not None:
            candidate_env["SDK_REV"] = invalid
        rejected = subprocess.run(["bash", "-eu", "-c", selection], cwd=ROOT, env=candidate_env,
                                  text=True, capture_output=True, timeout=10)
        assert rejected.returncode != 0, (invalid, rejected.stdout, rejected.stderr)
    selection_env["SDK_REV"] = revision
    assert run(["bash", "-eu", "-c", selection + 'printf "%s\\n" "$SDK_REV"\n'], ROOT, selection_env).strip() == revision
    program = marked_block(guide, "sdk-consumer-program", "nim")
    manifest = marked_block(guide, "sdk-consumer-manifest", "nim")
    assert program.strip() in readme
    assert manifest.strip() in readme
    package_version = re.search(r'^version\s*=\s*"([^"]+)"', (ROOT / "nimagent.nimble").read_text(), re.M).group(1)
    assert f'requires "nimagent == {package_version}"' in manifest
    assert f"**{package_version}**" in readme and f"**{package_version}**" in guide
    assert "import nimagent" in program and "newAgent(tools = [addTool()])" in program
    assert "runSync" in program and "case reply.status" in program
    nimble = shutil.which("nimble")
    nim = shutil.which("nim")
    assert nimble and nim, "Nim 2.4.0 and its Nimble must be on PATH"
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    env["SDK_REV"] = revision
    OBSERVED.clear()
    evidence = {"revision": revision, "package_version": package_version, "model_execution": "not performed",
                "acquisition": args.source_repo, "archive_input": str(args.archive) if args.archive else "local git archive",
                "channels": []}
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    env["NIMAGENT_FIXTURE_URL"] = f"http://127.0.0.1:{server.server_port}/v1"
    env["OLLAMA_HOST"] = f"http://127.0.0.1:{server.server_port}"
    try:
        with tempfile.TemporaryDirectory(prefix="nimagent-installation-") as temp:
            workspace = Path(temp)
            for channel in ["clone", "archive"]:
                start = time.perf_counter()
                folder = workspace / channel
                folder.mkdir()
                steps = []

                def step(label, command, cwd=folder):
                    before = time.perf_counter()
                    output = run(list(map(str, command)), cwd, env)
                    steps.append({"step": label, "seconds": round(time.perf_counter() - before, 3),
                                  "command": list(map(str, command))})
                    return output

                source = folder / "sdk-source"
                if channel == "clone":
                    command = ["git", "clone", "--no-checkout"]
                    if Path(args.source_repo).exists():
                        command.append("--no-hardlinks")
                    step("obtain_sources", command + [args.source_repo, source])
                    step("pin_revision", ["git", "-C", source, "checkout", "--detach", revision])
                    assert step("check_revision", ["git", "-C", source, "rev-parse", "HEAD"]).strip() == revision
                    (source / "SOURCE_REVISION").write_text(revision + "\n")
                else:
                    archive_path = folder / "sdk-source.zip"
                    if args.archive:
                        shutil.copy2(args.archive, archive_path)
                    else:
                        step("prepare_archive", ["git", "-C", ROOT, "archive", "--format=zip",
                             f"--prefix=ThomasValbret-NimAgentLibrary-{revision}/", "-o", archive_path, revision])
                    # Execute the exact extraction block from the guide (including receipt verification).
                    extract_script = marked_block(guide, "sdk-archive-extract", "bash")
                    step("extract_identified_archive", ["bash", "-eu", "-c", extract_script], folder)
                    source = folder / "archive-source" / f"ThomasValbret-NimAgentLibrary-{revision}"
                    assert not any(p.name == ".git" for p in source.rglob("*"))
                assert (source / "SOURCE_REVISION").read_text().strip() == revision
                version = re.search(r'^version\s*=\s*"([^"]+)"', (source / "nimagent.nimble").read_text(), re.M).group(1)
                assert version == package_version, (revision, version, package_version)
                packages = folder / "nimble-local"
                step("install_local_package", [*local_nimble(packages, nimble), "-y", "install"], source)
                installed = list((packages / "pkgs2").glob(f"nimagent-{package_version}-*/nimagent.nim"))
                assert len(installed) == 1 and not installed[0].is_symlink(), installed
                assert not any(p.is_symlink() for p in installed[0].parent.rglob("*"))
                source_hashes = {}
                for original in sorted((source / "src").rglob("*.nim")):
                    relative = original.relative_to(source / "src")
                    copied = installed[0].parent / relative
                    assert copied.read_bytes() == original.read_bytes(), relative
                    source_hashes[str(relative)] = hashlib.sha256(original.read_bytes()).hexdigest()
                sdk_digest = hashlib.sha256(json.dumps(source_hashes, sort_keys=True).encode()).hexdigest()
                consumer = folder / "first-agent"
                consumer.mkdir()
                (consumer / "first_agent.nimble").write_text(manifest)
                (consumer / "agent.nim").write_text(program)
                shutil.copy2(source / "SOURCE_REVISION", consumer / "SDK_SOURCE_REVISION")
                shutil.copy2(source / "tests/consumers/sdk_simple/main.nim", consumer / "fixture_agent.nim")
                assert not consumer.is_relative_to(source) and not (consumer / "config.nims").exists()
                path_output = step("check_installed_path", [*local_nimble(packages, nimble), "path", "nimagent"], consumer)
                assert str(installed[0].parent) in path_output, path_output
                step("compile_documented_consumer", [*local_nimble(packages, nimble), "-y", "build", "-d:nimagentProfile=ollama", "--nimcache:build/nimcache-ollama"], consumer)
                first_compile = round(time.perf_counter() - start, 3)
                assert (consumer / "agent").is_file()
                # Only a temporary source tree is moved; never mutate the actual repository.
                assert source.is_relative_to(workspace)
                moved = source.with_name(source.name + "-moved")
                source.rename(moved)
                assert not source.exists() and moved.exists()
                (consumer / "agent").unlink()
                step("force_recompile_after_source_move", [*local_nimble(packages, nimble), "-y", "build",
                     "--forceBuild:on", "-d:nimagentProfile=ollama", "--nimcache:build/after-move"], consumer)
                assert (consumer / "agent").is_file()
                default_output = step("execute_documented_default_agent", [consumer / "agent"], consumer)
                assert "Tool result: 42" in default_output, default_output
                step("compile_existing_fixture_client", [nim, "c", f"--nimblePath:{packages / 'pkgs2'}",
                     "--nimcache:build/fixture", "-o:fixture_agent", "fixture_agent.nim"], consumer)
                output = step("execute_existing_fixture", [consumer / "fixture_agent"], consumer)
                assert "tool result: 42" in output, output
                fixture_success = round(time.perf_counter() - start, 3)
                for flags, profile in [(["-d:ssl"], "tls"), (["-d:release"], "release"),
                                       (["-d:release", "-d:ssl"], "release-tls"),
                                       (["-d:nimagentMinimal"], "minimal"), (["-d:withCli"], "cli"),
                                       (["-d:nimagentMinimal", "-d:withCli"], "minimal-cli")]:
                    step("compile_documented_profile", [*local_nimble(packages, nimble), "-y", "build", *flags,
                         f"--nimcache:build/nimcache-{profile}"], consumer)
                evidence["channels"].append({"channel": channel, "source_moved": True,
                    "archive_without_git": channel == "archive", "consumer_manifest_verified": True,
                    "installed_nim_files": len(source_hashes), "installed_sdk_sha256": sdk_digest,
                    "first_compile_seconds": first_compile, "fixture_after_move_seconds": fixture_success,
                    "steps": steps, "tool_result": "42"})
                print(f"PASS {channel}: local install, own project, source moved, fresh compile, actual tool=42", flush=True)
                print(f"MEASURE {channel}: first compile {first_compile}s; fixture after move {fixture_success}s", flush=True)
            assert OBSERVED == ["ollama:add=42", "42", "ollama:add=42", "42"], OBSERVED
            evidence["fixture_results_received"] = OBSERVED.copy()
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(json.dumps(evidence, indent=2) + "\n")
            print("PASS clone and archive: no internal imports, no --path:src, no real model or paid call", flush=True)
            print("Evidence:", args.report, flush=True)
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)


if __name__ == "__main__":
    main()
