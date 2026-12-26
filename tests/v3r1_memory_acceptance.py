"""Installed external consumer test for memory revision/restart mechanics; no model calls."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import time

from local_nimble import local_nimble

ROOT = Path(__file__).resolve().parents[1]
CONSUMER = ROOT / "tests/consumers/v3r1_memory"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def run(args, cwd, env, timeout=240):
    p = subprocess.run(list(map(str, args)), cwd=cwd, env=env, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    if p.returncode:
        raise RuntimeError(f"{args} failed ({p.returncode}):\n{p.stdout}")
    return p.stdout


def check_manifest(manifest, uri, revision):
    return any(item.get("sourceUri") == uri and item.get("revision") == revision
               for item in manifest.get("includedFragments", []))


def exercise_case(name, package_revision, initial_text, revised_text, initial_value, revised_value,
                  query, install_dir, nim_version, compiler_version, output_dir):
    case_root = output_dir / name
    case_root.mkdir(parents=True, exist_ok=False)
    source_dir = case_root / "corpus"
    source_dir.mkdir()
    authority = source_dir / "authority.txt"
    authority.write_text(initial_text, encoding="utf-8")
    initial_sha = sha(authority.read_bytes())
    report_dir = case_root / "process-records"
    report_dir.mkdir()
    memory_state = case_root / "durable-state"
    mcp_log = case_root / "mcp-tool-calls.jsonl"
    binary = case_root / "consumer"
    nimcache = case_root / "nimcache"
    source = case_root / "consumer-source"
    shutil.copytree(CONSUMER, source)
    package_path = install_dir / "pkgs2"
    compile_cmd = ["nim", "c", "--processing:filenames", "--listFullPaths:on",
                   f"--nimblePath:{package_path}", f"--nimcache:{nimcache}",
                   f"-o:{binary}", "memory_case.nim"]
    compile_output = run(compile_cmd, source, os.environ.copy())
    binary_sha = sha(binary.read_bytes())
    real_source = case_root / "real-consumer-source"
    shutil.copytree(ROOT / "tests/consumers/wave3_real", real_source)
    real_binary = case_root / "ollama-revision-compile-only"
    real_compile_cmd = ["nim", "c", "-d:nimagentProfile=ollama",
                        f"--nimblePath:{package_path}",
                        f"--nimcache:{case_root / 'ollama-nimcache'}",
                        f"-o:{real_binary}", "revision.nim"]
    real_compile_output = run(real_compile_cmd, real_source, os.environ.copy())
    real_binary_sha = sha(real_binary.read_bytes())
    package_files = sorted(p for p in (install_dir / "pkgs2").glob("nimagent-*")
                           if p.is_dir())
    assert len(package_files) == 1, package_files
    installed_module = package_files[0] / "nimagent.nim"
    assert installed_module.is_file()
    consumer_sources = sorted(source.glob("*.nim"))
    consumer_sha = {p.name: sha(p.read_bytes()) for p in consumer_sources}
    explicit_imports = sorted(set(re.findall(
        r"\bimport\s+(nimagent(?:/[A-Za-z0-9_/]+)?)",
        "\n".join(p.read_text(encoding="utf-8") for p in consumer_sources))))
    assert set(explicit_imports) == {
        "nimagent", "nimagent/delegation", "nimagent/mcp", "nimagent/memory"}, explicit_imports
    server_sha = sha((source / "source_server.py").read_bytes())
    provider_sha = sha((source / "provider_fixture.nim").read_bytes())
    real_revision_sha = sha((real_source / "revision.nim").read_bytes())
    base_env = os.environ.copy()
    for key in list(base_env):
        if key.endswith("API_KEY") or key.startswith(("NIMAGENT_COSTS_", "OLLAMA_")):
            base_env.pop(key)
    base_env["V3R1_MCP_LOG"] = str(mcp_log)
    common_args = [binary, memory_state, authority, source / "source_server.py", name]

    def invoke(mode, value):
        env = base_env.copy()
        env["V3R1_CURRENT_VALUE"] = value
        record = report_dir / f"{mode}.json"
        stdout = run([*common_args[:1], mode, *common_args[1:], record, query], source, env)
        assert record.is_file(), stdout
        result = json.loads(record.read_text(encoding="utf-8"))
        return result, stdout

    observed, observe_stdout = invoke("observe", initial_value)
    assert observed["run"]["status"] == "rsCompleted"
    old_card = observed["finding"]
    assert initial_value in old_card["text"]
    assert old_card["state"] == "current"
    old_revision = old_card["revision"]
    old_source_revision = observed["source"]["revision"]
    old_context_revision = observed["source"]["subjectRevision"]
    assert observed["reservedBeforeRead"] == 0 and observed["reservedAfterRead"] == 1
    assert observed["closedToolsCount"] == 0
    assert old_context_revision == observed["source"]["contentSha256"]
    assert check_manifest(observed["manifest"], observed["source"]["sourceUri"], old_context_revision)
    assert observed["derived"]["state"] == "current"
    assert observed["independent"]["state"] == "current"

    authority.write_text(revised_text, encoding="utf-8")
    revised_sha = sha(authority.read_bytes())
    assert revised_sha != initial_sha
    verified, verify_stdout = invoke("verify", revised_value)
    assert verified["run"]["status"] == "rsCompleted"
    assert verified["reservedBeforeRead"] == 0 and verified["reservedAfterRead"] == 1
    assert verified["closedToolsCount"] == 0
    assert verified["oldFinding"]["text"] == old_card["text"]
    assert verified["oldFinding"]["revision"] == old_revision
    assert verified["oldFinding"]["state"] == "needs_reverification"
    assert verified["source"]["revision"] != old_source_revision
    assert verified["corrected"]["state"] == "current"
    assert revised_value in verified["corrected"]["text"]
    assert verified["corrected"]["revision"] != old_revision
    assert verified["historical"]["text"] == old_card["text"]
    assert verified["historical"]["revision"] == old_revision
    assert verified["derivedBefore"]["state"] == "needs_reverification"
    assert verified["derivedAfter"]["state"] == "needs_reverification"
    assert verified["independentBefore"]["state"] == "current"
    assert verified["independentAfter"]["state"] == "current"
    child = verified["child"]
    assert child["status"] == "rsCompleted"
    assert child["parentSessionId"] == name + "-verify"
    assert child["sessionId"] == child["manifest"]["sessionId"]
    assert child["sessionId"] != child["parentSessionId"]
    current_evidence_revision = verified["source"]["subjectRevision"]
    assert current_evidence_revision == verified["source"]["contentSha256"]
    assert verified["source"]["revision"] != old_source_revision
    assert check_manifest(child["manifest"], verified["source"]["sourceUri"], current_evidence_revision)
    assert revised_value in child["text"]
    assert revised_value in verified["run"]["text"]
    assert check_manifest(verified["parentManifest"], verified["source"]["sourceUri"], current_evidence_revision)
    saved = verified["savedFinding"]
    saved_meta = verified["savedFindingProjection"]
    assert saved["text"] == old_card["text"]
    assert saved["memoryRevision"] == old_revision
    assert saved["state"] == "needs_reverification"
    assert len(saved["provenance"]) == 1
    assert saved["provenance"][0]["requiredRevision"] == old_source_revision
    assert saved["provenance"][0]["sourceUri"]
    assert saved_meta["sourceUri"] == "saved-finding:" + saved["id"]
    assert sha(verified["savedFindingText"].encode()) == saved_meta["revision"]
    assert check_manifest(verified["parentManifest"], saved_meta["sourceUri"], saved_meta["revision"])
    assert not check_manifest(child["manifest"], saved_meta["sourceUri"], saved_meta["revision"]), \
        "bounded child must receive the current source only, not the parent's full saved note"
    assert verified["run"]["reservedPosts"] == 2, "one child and one parent inference are reserved in this verify process"
    assert verified["run"]["reservedInferences"] == 2
    mcp_lines_after_verify = mcp_log.read_text(encoding="utf-8").splitlines()
    assert len(mcp_lines_after_verify) == 2
    assert all(json.loads(line)["allowed"] for line in mcp_lines_after_verify)

    resumed, resume_stdout = invoke("resume", revised_value)
    assert resumed["status"] == "rsCompleted"
    assert resumed["parentSessionId"] == name + "-verify"
    assert resumed["children"] == 1
    assert resumed["postsAfter"] == resumed["postsBefore"]
    assert resumed["toolCallsAfter"] == resumed["toolCallsBefore"] == 1
    assert (len(mcp_log.read_text(encoding="utf-8").splitlines()) == len(mcp_lines_after_verify)), \
        "resuming completed work must not replay the MCP effect"

    process_records = [json.loads(p.read_text(encoding="utf-8"))
                       for p in sorted(report_dir.glob("*.json"))]
    attestation = {
        "case": name,
        "packageRevision": package_revision,
        "installedModule": str(installed_module),
        "installedModuleSha256": sha(installed_module.read_bytes()),
        "nimVersion": nim_version,
        "compilerVersion": compiler_version,
        "compileCommand": list(map(str, compile_cmd)),
        "compileOutputSha256": sha(compile_output.encode()),
        "realOllamaBranchCompileOnly": True,
        "realRevisionSourceSha256": real_revision_sha,
        "realCompileCommand": list(map(str, real_compile_cmd)),
        "realCompileOutputSha256": sha(real_compile_output.encode()),
        "realCompileBinarySha256": real_binary_sha,
        "consumerSourceSha256": consumer_sha,
        "explicitSdkImports": explicit_imports,
        "usesInternalImports": False,
        "usesCheckoutPath": False,
        "providerFixtureSha256": provider_sha,
        "mcpFixtureSha256": server_sha,
        "binarySha256": binary_sha,
        "initialSourceSha256": initial_sha,
        "revisedSourceSha256": revised_sha,
        "sourceInitial": initial_text,
        "sourceRevised": revised_text,
        "providerCurrentValues": [initial_value, revised_value],
        "query": query,
        "sessions": {r["mode"]: r["sessionId"] for r in process_records if "sessionId" in r},
        "pids": {r["mode"]: r["pid"] for r in process_records},
        "records": process_records,
        "mcpCallCount": len(mcp_lines_after_verify),
        "mcpLogSha256": sha(mcp_log.read_bytes()),
        "providerKind": "deterministic fixture; zero inference requests",
        "stdoutSha256": {"observe": sha(observe_stdout.encode()),
                         "verify": sha(verify_stdout.encode()),
                         "resume": sha(resume_stdout.encode())},
    }
    (case_root / "attestation.json").write_text(json.dumps(attestation, indent=2) + "\n", encoding="utf-8")
    return attestation


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-repo", type=Path, default=ROOT)
    parser.add_argument("--revision", default="HEAD")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    source_repo = args.source_repo.resolve()
    output = args.output.resolve()
    if output.exists():
        output = output.with_name(f"{output.name}-{time.time_ns()}")
    output.mkdir(parents=True, exist_ok=False)
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith(("NIMAGENT_COSTS_", "OLLAMA_")):
            env.pop(key)
    revision = run(["git", "rev-parse", args.revision], source_repo, env).strip()
    assert len(revision) == 40, f"expected a full Git SHA, got {revision!r}"
    nim_version = run(["nim", "--version"], source_repo, env).splitlines()[0]
    compiler_version = run(["gcc", "--version"], source_repo, env).splitlines()[0]
    with tempfile.TemporaryDirectory(prefix="nimagent-v3r1-installed-memory-") as temporary:
        temp = Path(temporary).resolve()
        package_source = temp / "package-source"
        package_source.mkdir()
        archive = subprocess.check_output(["git", "archive", "--format=tar", revision], cwd=source_repo)
        package_archive_sha = sha(archive)
        with tarfile.open(fileobj=io.BytesIO(archive)) as stream:
            stream.extractall(package_source, filter="data")
        install_dir = temp / "nimble"
        run([*local_nimble(install_dir), "-y", "install"], package_source, env)
        package_source.rename(temp / "retired-source")
        assert not package_source.exists()
        installed_package = next((install_dir / "pkgs2").glob("nimagent-*/nimagent.nim"))
        assert installed_package.is_file()
        results = []
        results.append(exercise_case("reference", revision,
            "Document: ingestion limits.\nRevision: 1.\nMaximum accepted batch size: 12 records.\n",
            "Document: ingestion limits.\nRevision: 2.\nMaximum accepted batch size: 7 records.\n",
            "12 records", "7 records", "maximum accepted batch size for one request",
            install_dir, nim_version, compiler_version, output))
        results.append(exercise_case("variant", revision,
            "Document: disaster recovery service.\nRevision: 1.\nRecovery objective: 60 seconds.\n",
            "Document: disaster recovery service.\nRevision: 2.\nRecovery objective: 45 seconds.\n",
            "60 seconds", "45 seconds", "recovery objective duration",
            install_dir, nim_version, compiler_version, output))
    campaign = {"packageRevision": revision, "packageArchiveSha256": package_archive_sha,
                "nimVersion": nim_version, "compilerVersion": compiler_version,
                "installSourceRetired": True,
                "realInferenceRequests": 0, "deterministicCases": results}
    (output / "campaign-attestation.json").write_text(json.dumps(campaign, indent=2) + "\n", encoding="utf-8")
    print(f"PASS deterministic installed memory cases: {len(results)}; inference requests=0")


if __name__ == "__main__":
    main()
