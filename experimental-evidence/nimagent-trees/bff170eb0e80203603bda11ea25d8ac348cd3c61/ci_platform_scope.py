"""Plan platform qualification from a verified PR diff.

Unknown/missing diffs, target-branch pushes and explicit dispatch run every
native assertion on every platform. Only host QA and an exact list of
platform-neutral ranking files qualify for the shorter PR route. Omitted
platforms/assertions are not evidence of success.
"""
import argparse
import json
import re
import subprocess

FULL = ["ubuntu-latest", "windows-latest", "macos-latest"]
PR_QA = FULL[:2]
WORKFLOW = ".github/workflows/ci.yml"
POLICY_FILES = {"scripts/qa/ci_platform_scope.py", "tests/test_ci_platform_scope.py"}
# The host-side campaign entry point has no underscore suffix. Keep the
# exception exact; arbitrary scripts/qa files are not admitted.
QA_ENTRYPOINTS = {"scripts/qa/campaign.py"}
QA_FILE = re.compile(r"(?:scripts/qa/(?:campaign|catalogue)_[^/]+\.py|tests/test_campaign_[^/]+\.py|docs/qa/[^/]+\.md)")
# Narrow, reviewed scope: the pure lexical/feature ranker and its controls.
# Binding, discovery, filesystem ingestion, dispatch, journal, public SDK,
# platform adapters, dependencies, and arbitrary new files remain full scope.
RANKING_FILES = {
    "src/nimagent/context/catalogue_forecast.nim",
    "tests/test_catalogue_coverage.nim",
    "tests/campaigns/catalogue_worker.nim",
    "tests/campaigns/catalogue_repair_worker.nim",
    "tests/campaigns/self_service_common.nim",
    "scripts/qa/context_policy_placement.py",
    "docs/context_selection.md",
}
FULL_DEPTH = "full"
FAST_DEPTH = "fast"



def portable_contract(workflow):
    """Extract native assertions verbatim, not the runner provisioning policy.

    If the job boundaries/anchor change, fail closed. Setup/routing changes are
    exercised by Linux/Windows before merge and the full macOS job on main.
    """
    start = "      - name: Record runner architecture\n"
    end = "\n  compile:\n"
    if workflow.count(start) != 1 or workflow.count(end) != 1:
        return None
    _, remainder = workflow.split(start, 1)
    if end not in remainder:
        return None
    return start + remainder.split(end, 1)[0]


def decide(event, paths, before_workflow=None, after_workflow=None):
    if event != "pull_request":
        return FULL, "full qualification on push/manual dispatch", FULL_DEPTH
    if not paths:
        return FULL, "missing or empty diff; retain native qualification", FULL_DEPTH
    ranking = False
    for path in paths:
        if path == WORKFLOW:
            before = portable_contract(before_workflow or "")
            after = portable_contract(after_workflow or "")
            if before is None or before != after:
                return FULL, "portable test contract changed or unverified", FULL_DEPTH
        elif path in RANKING_FILES:
            ranking = True
        elif path not in POLICY_FILES and path not in QA_ENTRYPOINTS and not QA_FILE.fullmatch(path):
            return FULL, "native or unclassified change", FULL_DEPTH
    kind = "pure catalogue ranking / its controls" if ranking else "host-side campaign QA / CI routing"
    return PR_QA, kind + " only; full native qualification on target push", FAST_DEPTH


def runner_matrix(platforms, event, depth=FULL_DEPTH):
    """Stable check names, explicit physical pools and qualification depth.

    Reduced scope is possible only for a PR with a verified fast decision.
    Linux never drops assertions; Windows retains a representative native
    smoke set. Full macOS is deferred to target-branch/manual qualification.
    """
    return {"include": [
        {"os": platform, "runner": "macos-15-intel"
         if event == "pull_request" and platform == "macos-latest" else platform,
         "qualification": "smoke"
         if event == "pull_request" and depth == FAST_DEPTH and platform == "windows-latest"
         else "full"}
        for platform in platforms
    ]}


def run_git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.PIPE)


def plan(event, base, head):
    if event != "pull_request":
        return decide(event, [])
    # HEAD is the tested merge tree, not the PR branch's last commit.
    if not all(re.fullmatch(r"[a-f0-9]{40}", value or "") for value in (base, head)):
        return FULL, "invalid source revision; retain native qualification", FULL_DEPTH
    try:
        # --no-renames includes both sides of any rename. NUL separates paths.
        raw = run_git("diff", "--name-only", "--no-renames", "-z", base, head, "--")
        paths = [p.decode("utf-8") for p in raw.split(b"\0") if p]
        if WORKFLOW in paths:
            before = run_git("show", f"{base}:{WORKFLOW}").decode("utf-8")
            after = run_git("show", f"{head}:{WORKFLOW}").decode("utf-8")
            return decide(event, paths, before, after)
        return decide(event, paths)
    except (OSError, UnicodeError, subprocess.CalledProcessError):
        return FULL, "could not verify changed paths; retain native qualification", FULL_DEPTH


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", required=True)
    parser.add_argument("--base", default="")
    parser.add_argument("--head", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--summary", required=True)
    args = parser.parse_args()
    platforms, reason, depth = plan(args.event, args.base, args.head)
    matrix = runner_matrix(platforms,args.event,depth)
    with open(args.output, "a", encoding="utf-8") as output:
        print("matrix=" + json.dumps(matrix, separators=(",", ":")), file=output)
    with open(args.summary, "a", encoding="utf-8") as summary:
        print("### Platform qualification", file=summary)
        print(f"- Requested: {', '.join(platforms)}", file=summary)
        print(f"- Scope: {reason}", file=summary)
        print("- Physical runners and depth: " + ", ".join(f'{row["runner"]} ({row["qualification"]})' for row in matrix["include"]), file=summary)
        if args.event == "pull_request" and "macos-latest" in platforms:
            print("- macOS: Intel on this PR; ARM64 remains required on main/manual qualification.", file=summary)
        if "macos-latest" not in platforms:
            print("- macOS: not requested for this PR; no new native result is claimed.", file=summary)
        if depth == FAST_DEPTH:
            print("- Windows: native smoke only; all portable assertions remain mandatory on target pushes/manual runs.", file=summary)
    print(reason)


if __name__ == "__main__":
    main()
