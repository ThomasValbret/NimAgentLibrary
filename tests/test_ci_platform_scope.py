"""Test the fail-closed platform planner without an Actions runner."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("ci_platform_scope", ROOT / "scripts/qa/ci_platform_scope.py")
scope = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scope)
WORKFLOW = (ROOT / scope.WORKFLOW).read_text(encoding="utf-8")
BASE = "a" * 40
HEAD = "b" * 40


class PlatformScopeTests(unittest.TestCase):
    def test_pure_campaign_oracle_and_docs_are_pr_only(self):
        paths = ["scripts/qa/catalogue_repair_verify.py", "scripts/qa/campaign_catalogue.py",
                 "tests/test_campaign_catalogue_repair.py", "docs/qa/catalogue_comparison.md"]
        self.assertEqual(scope.decide("pull_request", paths)[0], scope.PR_QA)
        self.assertEqual(scope.decide("push", paths)[0], scope.FULL)
        self.assertEqual(scope.decide("workflow_dispatch", paths)[0], scope.FULL)

    def test_parallel_campaign_entrypoint_is_qa_only(self):
        # The complete C06d change set plus its platform-policy regression.
        paths = ["scripts/qa/campaign.py", "scripts/qa/campaign_processes.py",
                 "scripts/qa/campaign_live.py", "scripts/qa/campaign_catalogue.py",
                 "scripts/qa/catalogue_omnicard.py", "docs/qa/catalogue_comparison.md",
                 "tests/test_campaign_parallelism.py", "scripts/qa/ci_platform_scope.py",
                 "tests/test_ci_platform_scope.py", "docs/qa/ci_platform_scope.md"]
        self.assertEqual(scope.decide("pull_request", paths)[0], scope.PR_QA)
        self.assertEqual(scope.decide("push", paths)[0], scope.FULL)
        self.assertEqual(scope.decide("workflow_dispatch", paths)[0], scope.FULL)
        for unknown in ("scripts/qa/campaign_extra.nim", "scripts/qa/campaign-helper.py",
                        "scripts/qa/campaign/sub.py", "src/nimagent.nim"):
            self.assertEqual(scope.decide("pull_request", paths + [unknown])[0], scope.FULL)

    def test_pure_ranker_uses_linux_full_and_windows_smoke(self):
        paths = ["src/nimagent/context/catalogue_forecast.nim",
                 "tests/test_catalogue_coverage.nim",
                 "tests/campaigns/catalogue_repair_worker.nim",
                 "scripts/qa/context_policy_placement.py", "docs/context_selection.md"]
        platforms, reason, depth = scope.decide("pull_request", paths)
        self.assertEqual(platforms, scope.PR_QA)
        self.assertEqual(depth, scope.FAST_DEPTH)
        self.assertIn("pure catalogue ranking", reason)
        rows = scope.runner_matrix(platforms, "pull_request", depth)["include"]
        self.assertEqual([(row["os"], row["qualification"]) for row in rows],
                         [("ubuntu-latest", "full"), ("windows-latest", "smoke")])
        # Do not infer platform neutrality from a directory or broad file prefix.
        for path in ["src/nimagent/context/catalogue_forecast_binding.nim",
                     "src/nimagent/context/documentary_catalogue.nim",
                     "src/nimagent/core/private/execution_dispatch.nim",
                     "src/nimagent/runtime/journal.nim",
                     "src/nimagent/tools/result_observation.nim",
                     "src/nimagent/context/catalogue_new.nim",
                     "tests/test_windows_process.nim", "nimagent.nimble"]:
            with self.subTest(path=path):
                platforms, _, depth = scope.decide("pull_request", paths + [path])
                self.assertEqual((platforms, depth), (scope.FULL, scope.FULL_DEPTH))
        for event in ("push", "workflow_dispatch"):
            platforms, _, depth = scope.decide(event, paths)
            self.assertEqual((platforms, depth), (scope.FULL, scope.FULL_DEPTH))
            rows = scope.runner_matrix(platforms, event, depth)["include"]
            self.assertEqual([row["qualification"] for row in rows], ["full"] * 3)
            # Even a malformed caller-supplied fast depth cannot reduce a push.
            rows = scope.runner_matrix(platforms, event, scope.FAST_DEPTH)["include"]
            self.assertEqual([row["qualification"] for row in rows], ["full"] * 3)

    def test_native_smoke_is_exclusive_and_full_is_default(self):
        self.assertIn("if: matrix.qualification == 'smoke'", WORKFLOW)
        self.assertIn("if: matrix.qualification != 'smoke'", WORKFLOW)
        # Both routes share an unconditional facade check. A missing/unknown
        # qualification value cannot make both native suites skip.
        self.assertIn("run: nim check --path:src -d:nimagentProfile=offline src/nimagent.nim", WORKFLOW)
        self.assertEqual(scope.runner_matrix(scope.FULL, "pull_request", "unknown")["include"][1]["qualification"], "full")
        self.assertEqual(scope.decide("pull_request", [scope.WORKFLOW], WORKFLOW,
                         WORKFLOW.replace("test_documentary_workspace; do", "test_config; do", 1))[2],
                         scope.FULL_DEPTH)

    def test_target_push_is_the_only_post_merge_qualification_trigger(self):
        header = WORKFLOW.split("\njobs:", 1)[0]
        self.assertNotIn("reopened, closed", header)
        self.assertIn("types: [opened, synchronize, reopened]", header)
        self.assertEqual(header.count("branches: [main, feat/sdk-simple-api, feat/sdk-tool-async-meta]"), 2)
        self.assertNotIn("github.event.pull_request.merged", WORKFLOW)
        self.assertNotIn("github.event.pull_request.merge_commit_sha", WORKFLOW)
        # Direct push and manual full qualification are both preserved.
        compile_job = WORKFLOW.split("\n  compile:\n", 1)[1].split("\n  acceptance:\n", 1)[0]
        self.assertIn("if: github.event_name == 'workflow_dispatch' || github.event_name == 'push'", compile_job)

    def test_pr_mac_uses_intel_but_full_main_and_manual_use_arm(self):
        for event, expected in (("pull_request", "macos-15-intel"),
                                ("push", "macos-latest"),
                                ("workflow_dispatch", "macos-latest")):
            with self.subTest(event=event):
                matrix = scope.runner_matrix(scope.FULL,event)
                self.assertEqual([row["os"] for row in matrix["include"]], scope.FULL)
                self.assertEqual([row["runner"] for row in matrix["include"]],
                                 scope.PR_QA + [expected])
        qa = scope.runner_matrix(scope.PR_QA,"pull_request")
        self.assertEqual([row["runner"] for row in qa["include"]],scope.PR_QA)
        self.assertIn("runs-on: ${{ matrix.runner }}",WORKFLOW)
        self.assertIn("name: compile-platforms (${{ matrix.os }})",WORKFLOW)

    def test_macos_openssl_setup_reuses_existing_install_and_validates_fallback(self):
        # Execute the actual workflow shell block against a fake Homebrew
        # prefix. No package install, network, or native macOS claim.
        block = WORKFLOW.split("      - name: Provide OpenSSL (macOS)\n", 1)[1]
        run = block.split("        run: |\n", 1)[1].split("\n\n", 1)[0]
        script = textwrap.dedent(run)
        for scenario in ("present", "missing", "invalid-version", "failed-install"):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prefix = root / "OpenSSL prefix"
                fake_bin = root / "commands"
                fake_bin.mkdir()
                brew = fake_bin / "brew"
                brew.write_text(textwrap.dedent("""\
                    #!/bin/bash
                    set -eu
                    if [ "$1" = "--prefix" ]; then
                      printf '%s\\n' "$FAKE_PREFIX"
                    elif [ "$1" = "install" ]; then
                      printf '%s\\n' "$HOMEBREW_NO_AUTO_UPDATE:$HOMEBREW_NO_INSTALL_UPGRADE" >> "$FAKE_LOG"
                      if [ "$FAKE_SCENARIO" = failed-install ]; then exit 1; fi
                      mkdir -p "$FAKE_PREFIX/bin" "$FAKE_PREFIX/lib" "$FAKE_PREFIX/include/openssl"
                      printf '#!/bin/sh\\necho OpenSSL 3.6.3\\n' > "$FAKE_PREFIX/bin/openssl"
                      chmod +x "$FAKE_PREFIX/bin/openssl"
                      touch "$FAKE_PREFIX/lib/libssl.3.dylib" "$FAKE_PREFIX/lib/libcrypto.3.dylib" "$FAKE_PREFIX/include/openssl/ssl.h"
                    else
                      exit 2
                    fi
                    """))
                brew.chmod(0o755)
                if scenario in ("present", "invalid-version"):
                    for leaf in ("bin/openssl", "lib/libssl.3.dylib", "lib/libcrypto.3.dylib", "include/openssl/ssl.h"):
                        path = prefix / leaf
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.touch()
                    executable = prefix / "bin/openssl"
                    executable.write_text("#!/bin/sh\necho " + ("OpenSSL 3.6.3" if scenario == "present" else "LibreSSL 3.3.6") + "\n")
                    executable.chmod(0o755)
                log = root / "brew.log"
                github_path = root / "path"
                env = dict(os.environ, PATH=str(fake_bin) + os.pathsep + os.environ["PATH"],
                           FAKE_PREFIX=str(prefix), FAKE_LOG=str(log), FAKE_SCENARIO=scenario,
                           GITHUB_PATH=str(github_path))
                completed = subprocess.run(["bash", "-c", script], env=env, capture_output=True, text=True)
                if scenario in ("present", "missing"):
                    self.assertEqual(completed.returncode, 0, completed.stderr)
                    self.assertEqual(github_path.read_text(), str(prefix / "bin") + "\n")
                else:
                    self.assertNotEqual(completed.returncode, 0)
                    self.assertFalse(github_path.exists())
                if scenario in ("missing", "failed-install"):
                    self.assertEqual(log.read_text(), "1:1\n")
                else:
                    self.assertFalse(log.exists(), "must not upgrade an installed formula")

    def test_native_unknown_and_other_python_are_never_skipped(self):
        for path in ["src/nimagent.nim", "tests/test_config.nim", "tests/secure_terminal_acceptance.py",
                     "tests/test_confinement_campaign.py", "scripts/qa/confinement_campaign.py",
                     "examples/comparison/verify.py", "nimagent.nimble", ".github/actions/tool/action.yml",
                     "config.nims", "new-file.txt"]:
            with self.subTest(path=path):
                self.assertEqual(scope.decide("pull_request", ["docs/qa/a.md", path])[0], scope.FULL)

    def test_ci_routing_only_preserves_native_assertion_block(self):
        modified = WORKFLOW.replace("name: CI", "name: CI revised", 1)
        self.assertEqual(scope.decide("pull_request", [scope.WORKFLOW], WORKFLOW, modified)[0], scope.PR_QA)
        changed = WORKFLOW.replace("test_messages test_config", "test_messages", 1)
        self.assertNotEqual(scope.portable_contract(WORKFLOW), scope.portable_contract(changed))
        self.assertEqual(scope.decide("pull_request", [scope.WORKFLOW], WORKFLOW, changed)[0], scope.FULL)
        self.assertEqual(scope.decide("pull_request", [scope.WORKFLOW], WORKFLOW, "")[0], scope.FULL)

    def test_empty_invalid_or_failing_diff_is_full(self):
        self.assertEqual(scope.decide("pull_request", [])[0], scope.FULL)
        self.assertEqual(scope.plan("pull_request", "unknown", HEAD)[0], scope.FULL)
        with patch.object(scope, "run_git", side_effect=subprocess.CalledProcessError(1, ["git"])):
            self.assertEqual(scope.plan("pull_request", BASE, HEAD)[0], scope.FULL)

    def test_renamed_native_file_is_not_ignored(self):
        # --no-renames returns the old path as well as the new QA path.
        with patch.object(scope, "run_git", return_value=b"src/old.nim\0scripts/qa/catalogue_new.py\0") as git:
            self.assertEqual(scope.plan("pull_request", BASE, HEAD)[0], scope.FULL)
            self.assertIn("--no-renames", git.call_args.args)
            self.assertIn("-z", git.call_args.args)

    def test_actual_git_diff_includes_native_deletion(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(["git", "-C", directory, *args])
            git("init", "-q")
            git("config", "user.name", "Platform scope test")
            git("config", "user.email", "test@example.invalid")
            (root / "scripts/qa").mkdir(parents=True)
            (root / "src").mkdir()
            (root / "src/native.nim").write_text("discard\n")
            git("add", ".")
            git("commit", "-qm", "base")
            base = git("rev-parse", "HEAD").decode().strip()
            (root / "scripts/qa/catalogue_probe.py").write_text("# QA\n")
            git("add", ".")
            git("commit", "-qm", "QA")
            qa = git("rev-parse", "HEAD").decode().strip()
            with patch.object(scope, "run_git", side_effect=git):
                self.assertEqual(scope.plan("pull_request", base, qa)[0], scope.PR_QA)
                git("rm", "-q", "src/native.nim")
                git("commit", "-qm", "delete native")
                head = git("rev-parse", "HEAD").decode().strip()
                self.assertEqual(scope.plan("pull_request", base, head)[0], scope.FULL)


if __name__ == "__main__":
    unittest.main()
