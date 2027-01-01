"""Run focused public SDK checks for the complete range of a push."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

# Platform defines must live only in utils/platform.nim (config.nims is outside src/).
# Whitelist emptied in lot L4 after migrating historical callers.
_PLATFORM_DEFINED = re.compile(r"defined\((linux|posix|windows|osx|macosx|js)\)")
_PLATFORM_DEFINED_ALLOW = {
    Path("src/nimagent/utils/platform.nim"),
}
_PLATFORM_DEFINED_WHITELIST: set[Path] = set()


def check_platform_defined_hygiene(root: Path = Path(".")) -> None:
    """Fail if src/ still scatters OS `defined(...)` outside platform.nim."""
    offenders: list[str] = []
    for path in sorted((root / "src").rglob("*.nim")):
        rel = path.relative_to(root)
        if rel in _PLATFORM_DEFINED_ALLOW or rel in _PLATFORM_DEFINED_WHITELIST:
            continue
        text = path.read_text(encoding="utf-8")
        for i, line in enumerate(text.splitlines(), 1):
            if _PLATFORM_DEFINED.search(line):
                offenders.append(f"{rel}:{i}:{line.strip()}")
    if offenders:
        raise SystemExit(
            "platform defined() hygiene failed; use nimagent/utils/platform "
            "capabilities instead:\n" + "\n".join(offenders)
        )

# Representative unit contracts. The merge workflow runs the exhaustive suite.
UNITS = {
    "agent": ["agent_construction_contract", "sdk_paths", "sdk_simple_api"],
    "recipes": ["assistant_recipes", "sdk_paths"], "testing": ["sdk_paths"],
    "adaptation": ["adaptation"], "cli": ["core_and_cli", "declared_controls"],
    "interface": ["progressive_composition"], "diagnostics": ["progressive_composition"],
    "composition": ["progressive_composition", "journal_and_trace", "mission_trace_replay"],
    "context": ["context_roles", "context_selection_api"], "controls": ["declared_controls"],
    "core": ["runtime_invariants", "sdk_simple_api", "sdk_paths"],
    "delegation": ["bounded_delegation"],
    "docworkers": ["docworkers"],
    "optional_tools": ["optional_doc_reader", "optional_ocr_voice",
                       "optional_gmail_obsidian", "optional_mission_goal",
                       "optional_config_packs"],
    "discovery": ["local_authority"], "lab": ["decision_bench"], "mcp": ["mcp_client"],
    "memory": ["memory", "session_and_context", "memory_commit_adapter", "editable_memory",
               "message_codec"],
    "messages": ["messages", "message_codec"],
    "jobs": ["background_job_resume_after_restart", "background_jobs_session"],
    "normalization": ["normalization"],
    "providers": ["providers_protocol", "provider_router", "provider_tool_call_adapter"],
    "mission_trace": ["mission_trace_compare_regressions", "trace_export_redaction",
                      "mission_trace_replay"],
    "remote": ["remote", "browser_console", "operator_link", "trace_feed"],
    "retrieval": ["context_selection_api"],
    "roles": ["context_roles"], "runtime": ["runtime", "journal_and_trace"],
    "skills": ["phase3_features"], "storage": ["storage_and_artifacts"],
    "tools": ["tool_registry", "work_tools", "adversarial_computer_control", "builtin_tools"],
    "utils": ["runtime_invariants", "message_codec"],
    "validation": ["validation"], "workspace": ["project_tools", "local_authority", "assistant_recipes"],
}

def changed_paths(before, after):
    if not before.strip("0"):
        args = ["git", "ls-tree", "-rz", "--name-only", after]
    else:
        args = ["git", "diff", "-z", "--no-renames", "--name-only", before, after]
    return [Path(p.decode()) for p in subprocess.check_output(args).split(b"\0") if p]


def commands(paths):
    domains, units = set(), set()
    for p in paths:
        if p.parts[:2] == ("src", "nimagent"):
            domains.add(Path(p.parts[2]).stem)
        elif p == Path("src/nimagent.nim"):
            domains.add("core")
        elif p.parent == Path("tests") and p.match("test_*.nim") and p.is_file():
            units.add(p.stem.removeprefix("test_"))
    for domain in domains:
        units.update(UNITS.get(domain, ["sdk_simple_api"]))

    if any(p.as_posix().startswith("scripts/qa/campaign") or
           p.name.startswith("test_campaign") or p.name == "nimagent.nimble" for p in paths):
        yield ["python3", "-m", "unittest", "discover", "-s", "tests", "-p", "test_campaign*.py"]

    def nim(source, output, flags=(), run=True):
        return ["nim", "c", "--path:src", *flags, "-o:build/push/" + output,
                *(["-r"] if run else []), source]

    for name in sorted(units):
        yield nim("tests/test_" + name + ".nim", name, ["-d:ssl"])
    if any(p.name in {"catalogue_worker.nim", "self_service_common.nim",
                      "campaign_catalogue.py", "test_campaign_catalogue.py"} for p in paths):
        yield nim("tests/campaigns/catalogue_worker.nim", "catalogue-worker", ["-d:ssl"], run=False)
        yield ["build/push/catalogue-worker", "--self-test"]
        yield ["python3", "tests/campaigns/test_catalogue_delegation_receipts.py",
               "--worker", "build/push/catalogue-worker"]
    if any(p.name in {"catalogue_multilingual_fixtures.py","catalogue_multilingual_fixture.nim",
                      "catalogue_repair_verify.py","catalogue_relations.nim",
                      "language_adapters.nim"} for p in paths):
        # The complete native multilingual gate is explicit, never a skip
        # pretending to qualify a missing interpreter/compiler.
        from catalogue_multilingual_fixtures import CASES
        if not any(p.name in {"catalogue_worker.nim", "self_service_common.nim",
                              "campaign_catalogue.py", "test_campaign_catalogue.py"} for p in paths):
            yield nim("tests/campaigns/catalogue_worker.nim", "catalogue-worker", ["-d:ssl"], run=False)
        for case in CASES:
            yield ["build/push/catalogue-worker","--self-test-repair-case",case]
    if any(p.as_posix().startswith("examples/comparison/") or
           p.as_posix() in ("src/nimagent/lab/agent_models.nim","src/nimagent/lab/comparison.nim")
           for p in paths):
        yield nim("examples/comparison/pair.nim", "architecture-pair", ["-d:ssl","-d:nimagentProfile=openai"], run=False)
        yield ["python3","examples/comparison/test_prepare.py","build/push/architecture-pair"]
    if any(p.as_posix().startswith("examples/harnesses/") or
           p.name in {"harness_binary_acceptance.py", "test_declarative_harnesses.nim",
                      "documentary_module.nim"} for p in paths):
        yield ["python3", "tests/harness_binary_acceptance.py", "--compile", "build/harnesses"]
    # The helper is an independent executable, not just an imported library.
    if "workspace" in domains or any(p.name == "test_disposable_shell.nim" for p in paths):
        yield nim("src/nimagent/workspace/native_namespace.nim", "native-namespace",
                  ["-d:release"], run=False)
        yield nim("src/nimagent/workspace/namespace_lock.nim", "namespace-lock",
                  ["-d:release"], run=False)
    if "remote" in domains or any(
            p.as_posix().startswith(("examples/remote/", "src/nimagent/experimental/console")) or
            p.name in {"browser_console.nim", "build_agent.py", "remote_acceptance.py"}
            for p in paths):
        yield ["nimble", "remote_acceptance"]
    if "remote" in domains or any(
            p.name in {"relay_acceptance.py", "remote_acceptance.py", "build_agent.py", "secure_terminal.nim"}
            or p.as_posix().startswith("examples/remote/") for p in paths):
        yield ["python3", "tests/relay_acceptance.py"]
    if "remote" in domains or any(
            p.as_posix().startswith("packages/desktop/") or p.name == "build_agent.py"
            for p in paths):
        for target in ("linux", "windows"):
            yield ["nim", "check", "--path:src", "--os:" + target, "--cpu:amd64",
                   "packages/desktop/src/nimagent_desktop.nim"]
    if any(p.name in {"expedition.nim", "expedition_acceptance.py"} for p in paths):
        source = "examples/agents/expedition.nim"
        yield ["nim", "check", "--path:src", "--os:windows", "--cpu:amd64", source]
        yield nim(source, "expedition", ["-d:release", "--opt:size", "--parallelBuild:2"], run=False)
        yield ["python3", "tests/expedition_acceptance.py", "build/push/expedition"]
    if "interface" in domains or "diagnostics" in domains or any(
            p.name in {"window.nim", "update_model_prices.py"} for p in paths):
        for target in ("linux", "windows"):
            yield ["nim", "check", "--path:src", "--os:" + target, "--cpu:amd64",
                   "-d:nimagentProfile=offline", "-d:withSkills", "examples/agents/window.nim"]
    if any(p.name in {"panels.nim", "window_port.nim", "panel_isolation.py"} for p in paths):
        yield ["nim", "check", "--path:src", "--os:windows", "--cpu:amd64",
               "-d:nimagentProfile=offline", "examples/agents/panels.nim"]
        yield ["python3", "tests/panel_isolation.py"]
    if "composition" in domains or any(
            p.name in {"sdk_composition_acceptance.py", "test_progressive_composition.nim",
                       "agentcli.nim", "tui_view.nim", "terminal.nim"} for p in paths):
        yield ["nimble", "sdk_composition_acceptance"]
    # This consumer installs the package outside the checkout.
    yield ["nimble", "sdk_acceptance"]
    # Full CI already executes these independently on main pushes. On PRs,
    # exercise changed Python harnesses and their known shared-fixture consumers.
    if os.environ.get("NIMAGENT_QA_FULL_CI") != "1":
        changed = {p.as_posix() for p in paths}
        acceptance = {
            "tests/sdk_acceptance.py": ("sdk_async_acceptance", "sdk_installation_acceptance",
                                        "sdk_convergence_acceptance", "sdk_cli_acceptance",
                                        "sdk_profile_acceptance", "sdk_capabilities_acceptance"),
            "tests/sdk_convergence_acceptance.py": ("sdk_convergence_acceptance",
                                                    "sdk_installation_acceptance", "sdk_cli_acceptance"),
            "README.md": ("sdk_installation_acceptance",),
            "docs/getting_started.md": ("sdk_installation_acceptance", "sdk_convergence_acceptance"),
            "nimagent.nimble": ("sdk_installation_acceptance",),
            "tests/consumers/sdk_capabilities/main.nim": ("sdk_capabilities_acceptance",),
            "src/nimagent/agent.nim": ("sdk_capabilities_acceptance",),
            "src/nimagent/core/config.nim": ("sdk_capabilities_acceptance",),
            **{p: ("sdk_capabilities_acceptance",) for p in changed
               if p.startswith(("examples/start/", "src/nimagent/testing"))},
            # Installed Wave 3 copies these examples out of the source tree.
            # Qualify changes before merge, not only in the exhaustive main matrix.
            "examples/capture_scrub.nim": ("wave3_acceptance",),
            "examples/repair_stop_report.nim": ("wave3_acceptance",),
            "examples/example_usage_repair.nim": ("wave3_acceptance",),
            "examples/example_usage_revision.nim": ("wave3_acceptance",),
            "src/nimagent/utils/secret_redaction.nim": ("wave3_acceptance",),
        }
        for task in ("sdk_async_acceptance", "sdk_installation_acceptance",
                     "sdk_convergence_acceptance", "sdk_cli_acceptance",
                     "sdk_profile_acceptance", "sdk_capabilities_acceptance",
                     "wave1_acceptance", "wave2_acceptance", "wave3_acceptance"):
            acceptance.setdefault("tests/" + task + ".py", (task,))
        for name in ("wave3_verify", "wave3_real", "v3r1_memory_acceptance", "postv3_api_provider_acceptance"):
            acceptance["tests/" + name + ".py"] = ("wave3_acceptance",)
        selected = {task for path in changed for task in acceptance.get(path, ())}
        for task in sorted(selected):
            yield ["nimble", task]
    if domains & {"core", "cli", "memory", "storage", "runtime"} or any(p.name == "session_hooks.nim" for p in paths):
        yield nim("tests/consumers/runtime_composition/session_hooks.nim", "session-hooks", ["-d:withCli"])
    if domains & {"core", "tools", "runtime"} or any("metatools" in p.parts for p in paths):
        yield nim("tests/consumers/metatools/review_edit.nim", "review-edit")
    if "delegation" in domains or any(p.name == "subagent.nim" for p in paths):
        yield nim("tests/consumers/wave2/subagent.nim", "subagent", ["-d:nimagentProfile=offline"])
        yield nim("tests/consumers/wave2/delegation_contracts.nim", "delegation-contracts", ["-d:ssl"])
    if domains & {"discovery", "workspace"} or any("discovery" in p.parts for p in paths):
        yield nim("tests/consumers/discovery/scoped_search.nim", "discovery")
    if domains & {"discovery", "retrieval", "memory", "context"} or any("retrieval" in p.parts for p in paths):
        source = "tests/consumers/retrieval/ranking.nim"
        yield nim("tests/consumers/retrieval/admission.nim", "admission", ["-d:nimagentProfile=offline"])
        yield nim(source, "ranking")
        yield ["build/push/ranking", ".", "heldOut"]
        yield nim(source, "ranking-offline", ["-d:nimagentProfile=offline"])
    if domains & {"cli", "controls", "roles"} or any(
        "sdk_cli" in p.parts or p.name in {"local_controls.sh", "local_control_acceptance.py",
        "workspace_session_acceptance.py", "interactive_terminal_acceptance.py"} for p in paths
    ):
        yield ["bash", "scripts/qa/local_controls.sh"]
    yield nim("examples/example_compiled_binary.nim", "minimal",
              ["-d:release", "-d:ssl", "-d:nimagentMinimal"], run=False)


def assert_no_shell_in_computer_control():
    """L3 gate: computer_control must not regain a shell-backed execCmd surface."""
    target = Path("src/nimagent/tools/builtin/computer_control.nim")
    if not target.is_file():
        return
    text = target.read_text(encoding="utf-8")
    for needle in ("execCmd", "execCmdEx"):
        if needle in text:
            raise SystemExit(
                f"{target}: forbidden shell surface '{needle}' (L3 adversarial gate)"
            )


def always_commands():
    # Lot L1: tree-wide Apache-2.0 gate (independent of changed domains).
    yield ["python3", "scripts/qa/check_apache_license.py"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()
    check_platform_defined_hygiene()
    Path("build/push").mkdir(parents=True, exist_ok=True)
    paths = changed_paths(args.before, args.after)
    if not args.list:
        assert_no_shell_in_computer_control()
    for cmd in (*always_commands(), *commands(paths)):
        print(" ".join(cmd), flush=True)
        if not args.list:
            actual = ([sys.executable, str(Path(__file__).resolve().parents[2] /
                        "tests/local_nimble.py"), *cmd[1:]]
                      if cmd[0] == "nimble" else cmd)
            subprocess.run(actual, check=True)
