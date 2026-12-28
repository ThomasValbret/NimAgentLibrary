"""Limit PR platform jobs for proven host-side QA-only changes.

An unknown/missing diff never reduces the matrix. Main and explicit dispatch
always run every platform; skipping a redundant PR macOS runner isn't a pass
of a native test. Keep this policy separate from the SDK and the campaign.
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
        return FULL, "full qualification on push/manual dispatch"
    if not paths:
        return FULL, "missing or empty diff; retain native qualification"
    for path in paths:
        if path == WORKFLOW:
            before = portable_contract(before_workflow or "")
            after = portable_contract(after_workflow or "")
            if before is None or before != after:
                return FULL, "portable test contract changed or unverified"
        elif path not in POLICY_FILES and path not in QA_ENTRYPOINTS and not QA_FILE.fullmatch(path):
            return FULL, "native or unclassified change"
    return PR_QA, "host-side campaign QA / CI routing only; macOS qualified on main"


def runner_matrix(platforms, event):
    """Stable logical check names, explicit physical runner pool.

    PR macOS uses the standard Intel pool; main and manual qualifications
    keep the default ARM64 pool. This is placement, not a skipped assertion.
    """
    return {"include": [
        {"os": platform, "runner": "macos-15-intel"
         if event == "pull_request" and platform == "macos-latest" else platform}
        for platform in platforms
    ]}


def run_git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.PIPE)


def plan(event, base, head):
    if event != "pull_request":
        return decide(event, [])
    # HEAD is the tested merge tree, not the PR branch's last commit.
    if not all(re.fullmatch(r"[a-f0-9]{40}", value or "") for value in (base, head)):
        return FULL, "invalid source revision; retain native qualification"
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
        return FULL, "could not verify changed paths; retain native qualification"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", required=True)
    parser.add_argument("--base", default="")
    parser.add_argument("--head", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--summary", required=True)
    args = parser.parse_args()
    platforms, reason = plan(args.event, args.base, args.head)
    matrix = runner_matrix(platforms,args.event)
    with open(args.output, "a", encoding="utf-8") as output:
        print("matrix=" + json.dumps(matrix, separators=(",", ":")), file=output)
    with open(args.summary, "a", encoding="utf-8") as summary:
        print("### Platform qualification", file=summary)
        print(f"- Requested: {', '.join(platforms)}", file=summary)
        print(f"- Scope: {reason}", file=summary)
        print("- Physical runners: " + ", ".join(row["runner"] for row in matrix["include"]), file=summary)
        if args.event == "pull_request" and "macos-latest" in platforms:
            print("- macOS: Intel on this PR; ARM64 remains required on main/manual qualification.", file=summary)
        if "macos-latest" not in platforms:
            print("- macOS: not requested for this PR; no new native result is claimed.", file=summary)
    print(reason)


if __name__ == "__main__":
    main()
