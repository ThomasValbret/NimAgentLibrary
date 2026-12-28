#!/usr/bin/env python3
"""Stage byte-identical public QA archives and factual harness indexes.

Only run on qa/consolidated-test-evidence in a clean dedicated checkout.
No test execution, provider calls, private files, verdict transformations or
analysis. Only pinned Git commits are read. Original tree/blob objects are
reused; the index is verified before committing. This program does not push.
"""
import collections
import gzip
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import urllib.parse

BRANCH = "qa/consolidated-test-evidence"
ROOT = pathlib.Path(__file__).resolve().parent.parent
DEST = "experimental-evidence"
INDEX = DEST + "/index"
HEX = re.compile(r"[0-9a-f]{40}\Z")
RUN = re.compile(r"run-[A-Za-z0-9_-]+\Z")
NIM_URL = "https://github.com/ThomasValbret/NimAgentLibrary.git"
OMNI_URL = "https://github.com/ThomasValbret/Omnitest.git"
PATHS = ("docs/qa", "docs/archive", "campaigns", "tests/evidence",
         "tests/campaigns", "scripts/qa", "benchmarks", "results",
         "evidence", "test-results", "test_results", "docs/benchmarks",
         "tests/results", "tests/benchmarks")
FACTORS = ("harness_source", "harness_sha", "harness_id", "architecture",
           "editor_mode", "effort_mode", "catalogue_ranking", "placement",
           "catalogue_token_cap", "context_limit_tokens", "output_tokens",
           "max_steps", "max_completion_tokens", "model", "provider",
           "case_id", "repetition", "block_id", "position", "lane_id")


def git(*args, check=True):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=check,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def data(*args):
    return git(*args).stdout


def sha(value):
    if not isinstance(value, str) or not HEX.fullmatch(value):
        raise ValueError("Invalid pinned commit/tree/blob identifier")
    return value


def tree_entries(treeish, paths=(), recursive=False):
    args = ["ls-tree", "-z"]
    if recursive:
        args.append("-r")
    args.extend([treeish, "--", *paths])
    for row in data(*args).split(b"\0"):
        if not row:
            continue
        meta, name = row.split(b"\t", 1)
        mode, kind, oid = meta.decode("ascii").split()
        yield {"mode": mode, "kind": kind, "sha": sha(oid),
               "path": name.decode("utf-8", errors="surrogateescape")}


def exists(oid, kind="commit"):
    return git("cat-file", "-e", sha(oid) + "^{" + kind + "}",
               check=False).returncode == 0


def fetch(url, revisions):
    """Fetch exact public object IDs only; try individual IDs if batch fails."""
    if url not in (NIM_URL, OMNI_URL):
        raise ValueError("Unexpected repository")
    needed = sorted({sha(s) for s in revisions if not exists(s)})
    for start in range(0, len(needed), 20):
        batch = needed[start:start+20]
        attempt = git("-c", "http.https://github.com/.extraheader=", "fetch",
                      "--depth=1", "--no-tags", "--no-recurse-submodules",
                      url, *batch, check=False)
        if attempt.returncode:
            for oid in batch:
                if not exists(oid):
                    git("-c", "http.https://github.com/.extraheader=", "fetch",
                        "--depth=1", "--no-tags", "--no-recurse-submodules",
                        url, oid, check=False)
    return [s for s in needed if not exists(s)]


def json_blob(oid):
    return json.loads(data("cat-file", "blob", sha(oid)))


def dumps(obj):
    return json.dumps(obj, ensure_ascii=True, sort_keys=True,
                      separators=(",", ":"), allow_nan=False)


def write_jsonl(name, rows):
    path = ROOT / INDEX / name
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as out:
        for row in rows:
            out.write(dumps(row) + "\n")
    git("add", "-f", "--", str(path.relative_to(ROOT)))


def project_matches(report):
    """Select NimAgentLibrary, not the other projects in Omnitest results."""
    repo = report.get("source_repository")
    if isinstance(repo, str) and repo.strip():
        normalized = repo.strip().rstrip("/").lower()
        if normalized.endswith(".git"):
            normalized = normalized[:-4]
        return normalized == "https://github.com/thomasvalbret/nimagentlibrary"
    return str(report.get("project", "")).lower() in {
        "nimagentlibrary", "nimagentlibrary-nimagentlibrary", "nimagent"}


class Archive:
    def __init__(self):
        self.expected = {}
        self.by_tree = {}
        for path in PATHS:
            for item in tree_entries("HEAD", [path]):
                if item["kind"] == "tree":
                    self.by_tree[item["sha"]] = item["path"]
        for item in tree_entries("HEAD", [DEST + "/legacy/docs/qa",
                DEST + "/legacy/docs/archive", DEST + "/legacy/campaigns",
                DEST + "/legacy/tests/campaigns", DEST + "/legacy/scripts/qa",
                DEST + "/legacy/transport-fix/tests/evidence"]):
            if item["kind"] == "tree":
                self.by_tree[item["sha"]] = item["path"]

    def stage_tree(self, path, oid):
        sha(oid)
        if any(part in ("", ".", "..") for part in path.split("/")):
            raise ValueError("Invalid destination path")
        previous = self.expected.get(path)
        if previous is not None:
            if previous != oid:
                raise ValueError("Archive destination collision")
            return
        old = list(tree_entries("HEAD", [path]))
        if old:
            if len(old) != 1 or old[0]["kind"] != "tree" or old[0]["sha"] != oid:
                raise ValueError("Existing archived tree differs: " + path)
        else:
            git("read-tree", "--prefix=" + path + "/", oid)
        self.expected[path] = oid

    def stage_blob(self, path, item):
        oid = sha(item["sha"])
        mode = item["mode"]
        if mode not in ("100644", "100755"):
            raise ValueError("Non-regular standalone file")
        old = list(tree_entries("HEAD", [path]))
        if old and (len(old) != 1 or old[0]["sha"] != oid or old[0]["mode"] != mode):
            raise ValueError("Existing archived blob differs: " + path)
        if not old:
            git("update-index", "--add", "--cacheinfo", mode + "," + oid + "," + path)
        self.expected[path] = oid

    def source(self, item):
        oid = item["sha"]
        if item["kind"] == "tree":
            target = self.by_tree.get(oid, DEST + "/nimagent-trees/" + oid)
            if oid not in self.by_tree:
                self.stage_tree(target, oid)
                self.by_tree[oid] = target
            self.expected[target] = oid
        elif item["kind"] == "blob":
            target = DEST + "/nimagent-blobs/" + oid + "/" + pathlib.PurePosixPath(item["path"]).name
            self.stage_blob(target, item)
        else:
            raise ValueError("Unexpected source entry")
        return {"source_path": item["path"], "git_object": oid,
                "kind": item["kind"], "archive_path": target}

    def verify(self):
        staged = data("write-tree").decode().strip()
        paths = sorted(self.expected)
        for start in range(0, len(paths), 100):
            batch = paths[start:start+100]
            actual = {x["path"]: x["sha"] for x in tree_entries(staged, batch)}
            for path in batch:
                if actual.get(path) != self.expected[path]:
                    raise ValueError("Staged Git object mismatch: " + path)
        return staged


def check_manifest(run_id, files, missing):
    path = "evidence/manifest.json"
    if path not in files:
        return [{"run_id": run_id, "status": "manifest_absent"}]
    try:
        manifest = json_blob(files[path]["sha"])
    except (ValueError, KeyError) as error:
        missing.append({"run_id": run_id, "path": path, "issue": "invalid_json"})
        return [{"run_id": run_id, "status": "manifest_unreadable"}]
    rows = []
    for expected in manifest.get("files", []):
        name = "evidence/" + expected["path"]
        item = files.get(name)
        raw = data("cat-file", "blob", item["sha"]) if item else None
        actual = hashlib.sha256(raw).hexdigest() if raw is not None else None
        size = len(raw) if raw is not None else None
        state = ("missing" if item is None else
                 "matched" if actual == expected.get("sha256") and size == expected.get("bytes")
                 else "mismatch")
        rows.append({"run_id": run_id, "path": name, "manifest_entry": expected,
                     "observed_sha256": actual, "observed_bytes": size,
                     "status": state})
        if state != "matched":
            missing.append({"run_id": run_id, "path": name, "issue": state})
    return rows


def extract_harness(run_id, revision, files, missing):
    configs, graphs, snapshots, descriptors, matrices = [], [], [], [], []
    for path, item in sorted(files.items()):
        if path.endswith("catalogue-comparison.json"):
            try:
                doc = json_blob(item["sha"])
                rows = doc.get("cells", [])
                local = []
                for i, row in enumerate(rows):
                    if not isinstance(row, dict):
                        continue
                    config = {k: row[k] for k in FACTORS if k in row}
                    record = {"run_id": run_id, "source_sha": revision,
                              "file": path, "cell_index": i, "id": row.get("id"),
                              "fields": config}
                    configs.append(record)
                    local.append(config)
                varying = {}
                for key in FACTORS:
                    values = {dumps(r[key]): r[key] for r in local if key in r}
                    absent = sum(key not in r for r in local)
                    if len(values) > 1 or (values and absent):
                        varying[key] = {"values": [values[k] for k in sorted(values)],
                                        "absent_rows": absent}
                matrices.append({"run_id": run_id, "source_sha": revision,
                                 "file": path, "rows": len(local),
                                 "varying_fields": varying})
            except (ValueError, TypeError, AttributeError) as error:
                missing.append({"run_id": run_id, "path": path, "issue": "comparison_unreadable"})
        elif path.endswith("harness-structures.json"):
            try:
                doc = json_blob(item["sha"])
                for key, graph in sorted(doc.get("graphs", {}).items()):
                    graphs.append({"run_id": run_id, "source_sha": revision,
                                   "file": path, "graph_sha256": key, "graph": graph})
                for trial in doc.get("trials", []):
                    snapshots.append({"run_id": run_id, "source_sha": revision,
                                      "file": path, "snapshot": trial})
            except (ValueError, TypeError, AttributeError) as error:
                missing.append({"run_id": run_id, "path": path, "issue": "graph_index_unreadable"})
        elif path.endswith("catalogue-trajectories.jsonl.gz"):
            try:
                raw = data("cat-file", "blob", item["sha"])
                for n, line in enumerate(gzip.decompress(raw).splitlines(), 1):
                    if not line.strip():
                        continue
                    row = json.loads(line)
                    if isinstance(row, dict) and any(k in row for k in
                            ("harness_descriptor", "harness_fingerprint", "harness_structure")):
                        desc = {k: row[k] for k in ("trial_id", "id", "job_id",
                            "harness_descriptor", "harness_fingerprint", "harness_structure")
                            if k in row}
                        descriptors.append({"run_id": run_id, "source_sha": revision,
                                            "file": path, "line": n, "observation": desc})
            except (ValueError, OSError, EOFError) as error:
                missing.append({"run_id": run_id, "path": path, "issue": "trajectory_unreadable"})
    return configs, graphs, snapshots, descriptors, matrices


def main():
    if data("symbolic-ref", "--short", "HEAD").decode().strip() != BRANCH:
        raise SystemExit("Use the dedicated evidence branch only")
    if data("status", "--porcelain", "--untracked-files=all"):
        raise SystemExit("Use a clean dedicated checkout")
    refs = json.loads((ROOT / DEST / "source-refs.json").read_text(encoding="utf-8"))
    omni = sha(refs["omnitest_revision"])
    if fetch(OMNI_URL, [omni]):
        raise SystemExit("Pinned Omnitest revision unavailable")
    archive = Archive()
    missing, reports, manifest_rows = [], [], []
    configs, graphs, snapshots, descriptors, matrices = [], [], [], [], []
    counts = collections.Counter()
    revisions = {}
    for entry in tree_entries(omni, ["runs"]):
        if entry["kind"] != "tree" or entry["path"] != "runs":
            continue
        for run in tree_entries(entry["sha"]):
            run_id = run["path"]
            if run["kind"] != "tree" or not RUN.fullmatch(run_id):
                counts["other_entries"] += 1
                continue
            counts["run_directories"] += 1
            files = {f["path"]: f for f in tree_entries(run["sha"], recursive=True)
                     if f["kind"] == "blob"}
            try:
                report = json_blob(files["report.json"]["sha"])
                if not isinstance(report, dict):
                    raise ValueError("Report not an object")
            except (KeyError, ValueError):
                counts["unclassified"] += 1
                missing.append({"run_id": run_id, "issue": "report_absent_or_unreadable"})
                continue
            if not project_matches(report):
                if not report.get("source_repository") and not report.get("project"):
                    counts["unclassified"] += 1
                    missing.append({"run_id": run_id, "issue": "project_unidentified"})
                else:
                    counts["other_projects"] += 1
                continue
            counts["nimagent_runs"] += 1
            counts["nimagent_blobs"] += len(files)
            dest = DEST + "/omnitest/runs/" + run_id
            archive.stage_tree(dest, run["sha"])
            revision = report.get("source_sha")
            if isinstance(revision, str) and HEX.fullmatch(revision):
                revisions[revision] = "Omnitest " + run_id
            else:
                missing.append({"run_id": run_id, "issue": "source_sha_absent_or_invalid"})
            reports.append({"run_id": run_id, "source_sha": revision,
                            "archive_path": dest, "tree_sha": run["sha"],
                            "report": report, "files": len(files)})
            manifest_rows.extend(check_manifest(run_id, files, missing))
            parts = extract_harness(run_id, revision, files, missing)
            for target, part in zip((configs, graphs, snapshots, descriptors, matrices), parts):
                target.extend(part)

    sources = [{"branch": r["branch"], "sha": sha(r["sha"])}
               for r in refs["nimagent_refs"]]
    known = {r["sha"] for r in sources}
    for revision, label in sorted(revisions.items()):
        if revision not in known:
            sources.append({"branch": None, "sha": revision, "source": label})
    # The published planned card is retained separately from run evidence.
    for revision, label in (("6fd5d74a767afdc5d096787c9c74ea712e03f4f7", "planned_card_548"),
                            ("c4fa8ed52bfce46c4c2e2309b32cbafce1b6367a", "planned_sdk_548")):
        if revision not in {r["sha"] for r in sources}:
            sources.append({"branch": None, "sha": revision, "source": label})
    unavailable = set(fetch(NIM_URL, [r["sha"] for r in sources]))
    sources_index = []
    by_commit = {}
    for ref in sources:
        revision = ref["sha"]
        if revision in unavailable or not exists(revision):
            sources_index.append({**ref, "status": "source_unavailable", "entries": []})
            missing.append({**ref, "issue": "source_unavailable"})
            continue
        if revision not in by_commit:
            entries = list(tree_entries(revision, PATHS))
            entries += [item for item in tree_entries(revision)
                        if item["kind"] == "blob" and
                        (item["path"] == ".omnitest.json" or
                         re.fullmatch(r"omnicard[^/]*\.json", item["path"]))]
            by_commit[revision] = [archive.source(item) for item in entries
                                   if item["kind"] in ("tree", "blob")]
        sources_index.append({**ref, "status": "available", "entries": by_commit[revision]})

    write_jsonl("nimagent-sources.jsonl", sources_index)
    write_jsonl("omnitest-runs.jsonl", reports)
    write_jsonl("omnitest-manifest-verification.jsonl", manifest_rows)
    write_jsonl("harness-configurations.jsonl", configs)
    write_jsonl("harness-graphs.jsonl", graphs)
    write_jsonl("harness-snapshots.jsonl", snapshots)
    write_jsonl("harness-descriptors.jsonl", descriptors)
    write_jsonl("harness-varying-fields.jsonl", matrices)
    write_jsonl("missing-data.jsonl", missing)
    summary = {"schema": "nimagent.evidence-index/1", "omnitest_revision": omni,
               "counts": dict(counts), "nimagent_source_refs": len(sources),
               "unavailable_source_refs": sum(x["status"] != "available" for x in sources_index),
               "archived_git_objects": len(archive.expected),
               "manifest_entries": len(manifest_rows),
               "manifest_statuses": dict(collections.Counter(x["status"] for x in manifest_rows)),
               "configuration_rows": len(configs), "graph_rows": len(graphs),
               "snapshot_rows": len(snapshots), "descriptor_rows": len(descriptors),
               "varying_field_rows": len(matrices), "missing_rows": len(missing)}
    path = ROOT / INDEX / "inventory.json"
    path.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    git("add", "-f", "--", str(path.relative_to(ROOT)))
    staged = archive.verify()
    print(json.dumps({**summary, "verified_staged_tree": staged}, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        print(error.stderr.decode("utf-8", "replace")[:2000], file=sys.stderr)
        raise
