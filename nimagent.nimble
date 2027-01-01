# Package
#
# Nimble index readiness (T1 + gel 0.5.0 / release 0.5.1): description, license,
# and tasks are complete for a registry entry. Intended packages.json fields at
# publication:
#   name: nimagent
#   url / web: https://github.com/ThomasValbret/NimAgentLibrary
#   method: git
#   license: Apache-2.0
#   tags: agent, ai, llm, sdk, tools, mcp, offline
# Nimble 0.26.2 has no homepage/web field inside .nimble files; url/web/tags are
# recorded at `nimble publish` time from the git remote and the publish prompt.
import std/strutils
from std/os import quoteShell

version       = "0.5.1"
author        = "Quentin Valbret"
description   = "A Nim agent framework and SDK for composing native-capable agents with typed tools and inspectable results."
license       = "Apache-2.0"
srcDir        = "src"

# Keep non-library trees out of the installed package.
# With srcDir set, Nimble installs from src/ only (root LICENSE/NOTICE/README stay
# in the git tree / index page, not under pkgs2 — same as typical srcDir packages).
skipDirs      = @["docs", "tests", "examples", "scripts", "build"]
skipFiles     = @[".gitignore", "AGENTS.md", "CONTRIBUTING.md", "ROADMAP.md", "CHANGELOG.md"]

# Dependencies (pure stdlib by default; jsony optional via -d:useJsony; useChronos currently excluded)
requires "nim >= 2.4.0"

# CI selects disjoint shards; ordinary local invocations retain the full suite.
proc qaShard(): tuple[index, count: int] =
  let count = parseInt(getEnv("NIMAGENT_QA_SHARD_COUNT", "1"))
  let index = parseInt(getEnv("NIMAGENT_QA_SHARD_INDEX", "0"))
  if count < 1 or index < 0 or index >= count:
    raise newException(ValueError, "Invalid QA shard index/count")
  (index, count)

proc qaExec(command: string) =
  if getEnv("NIMAGENT_QA_LIST", "0") == "1":
    echo "QA_COMMAND " & command
  else:
    exec command

task test, "Run all unit and integration tests":
  let shard = qaShard()
  mkDir "build/tests"
  for i, testFile in [
    "test_messages",
    "test_message_codec",
    "test_config",
    "test_json_serialization",
    "test_basic_memory",
    "test_editable_memory",
    "test_memory",
    "test_memory_commit_adapter",
    "test_personal_memory_store",
    "test_prospective_memory",
    "test_memory_store_gaps",
    "test_background_job_resume_after_restart",
    "test_background_jobs_session",
    "test_validation",
    "test_tool_registry",
    "test_secret_broker",
    "test_secret_envelope",
    "test_secret_crypto",
    "test_scoped_secret_http",
    "test_scoped_secret_stream",
    "test_secure_controls",
    "test_mcp_client",
    "test_tools",
    "test_tool_async_meta",
    "test_tools_integration",
    "test_builtin_tools",
    "test_adversarial_computer_control",
    "test_work_tools",
    "test_editing_comparison",
    "test_agent_models",
    "test_revision_checks",
    "test_edit_feedback",
    "test_native_edit",
    "test_candidate",
    "test_disposable_shell",
    "test_confinement",
    "test_windows_sandbox",
    "test_windows_process",
    "test_windows_worktree_lock",
    "test_windows_network",
    "test_windows_console_input",
    "test_comparison_publication",
    "test_security",
    "test_errors",
    "test_hooks",
    "test_runtime",
    "test_wave2_runtime",
    "test_providers",
    "test_providers_protocol",
    "test_provider_router",
    "test_provider_tool_call_adapter",
    "test_mission_trace_compare_regressions",
    "test_trace_export_redaction",
    "test_mission_trace_replay",
    "test_agent",
    "test_react",
    "test_adaptation",
    "test_runtime_composition",
    "test_normalization",
    "test_tool_qualification",
    "test_run_result",
    "test_sdk_simple_api",
    "test_sdk_paths",
    "test_progressive_composition",
    "test_agent_construction_contract",
    "test_declarative_harnesses",
    "test_candidate_goal_verifier",
    "test_sdk_convergence",
    "test_runtime_invariants",
    "test_provider_options_isolation",
    "test_diagnostic_export_privacy",
    "test_sql_resume_and_capture",
    "test_end_to_end",
    "test_phase3_features",
    "test_core_and_cli",
    "test_assistant_recipes",
    "test_catalogue_coverage",
    "test_storage_and_artifacts",
    "test_session_and_context",
    "test_compaction",
    "test_journal_and_trace",
    "test_journal_sinks",
    "test_deterministic_runtime",
    "test_simple_procedures",
    "test_autonomy_goals",
    "test_durable_scheduler",
    "test_bounded_delegation",
    "test_docworkers",
    "test_optional_doc_reader",
    "test_optional_ocr_voice",
    "test_optional_gmail_obsidian",
    "test_optional_mission_goal",
    "test_optional_config_packs",
    "test_decision_bench",
    "test_code_zero",
    "test_task_context_v1",
    "test_code_zero_v1",
    "test_code_zero_decision_recovery",
    "test_code_zero_openai_compatible",
    "test_usage_costs",
    "test_code_zero_format_retry_crash",
    "test_context_storage_profiles",
    "test_corpus_evidence",
    "test_citation_short_form",
    "test_citable_snapshot",
    "test_web_research",
    "test_documentary_workspace",
    "test_operator_link",
    "test_trace_feed",
    "test_browser_console",
    "test_remote",
    "test_asymmetric_transfer",
    "test_documentary_ingestion",
    "test_deep_v0",
    "test_context_selection_deep",
    "test_context_selection_api",
    "test_cognitive_procedures",
    "test_multimodel_deliberation",
    "test_procedural_learning",
    "test_procedural_plasticity",
    "test_state_machine",
    "test_state_machine_session",
    "test_automaton_induction",
    "test_context_roles",
    "test_declared_controls",
    "test_repair_stop_report",
    "test_capture_scrub",
    "test_context_selection_lab",
    "test_deep_source_discovery",
    "test_deep_resume_corpus_changes",
    "test_code_zero_experience_cards",
    "test_context_relations",
    "test_language_registry",
    "test_token_estimator",
    "test_mission_model_tools",
    "test_mission_briefing",
    "test_d3_offline_qualification",
    "test_schedule_projection",
    "test_cache_aware_prompt_layout",
    "test_scheduler_cost_envelope",
    "test_code_oriented_compaction",
    "test_emblematic_resume",
  ]:
    if i mod shard.count == shard.index:
      qaExec "nim c -d:ssl --path:src -o:build/tests/" & testFile & " -r tests/" & testFile & ".nim"

  when defined(linux):
    # Keep the dependent retrieval commands together; run Linux extras once.
    if shard.index == 0:
      qaExec "nim c -d:ssl --path:src -o:build/tests/test_project_tools -r tests/test_project_tools.nim"
      qaExec "nim c -d:ssl --path:src -o:build/tests/test_local_authority -r tests/test_local_authority.nim"
      qaExec "nim c -d:ssl --path:src -o:build/tests/test_durable_file_perms -r tests/test_durable_file_perms.nim"
      qaExec "nim c -d:withCli --path:src -o:build/tests/session_hooks -r tests/consumers/runtime_composition/session_hooks.nim"
      qaExec "nim c --path:src -o:build/tests/metatools_consumer -r tests/consumers/metatools/review_edit.nim"
      qaExec "nim c --path:src -o:build/tests/discovery_consumer -r tests/consumers/discovery/scoped_search.nim"
      qaExec "nim c --path:src -o:build/tests/retrieval_consumer -r tests/consumers/retrieval/ranking.nim"
      qaExec "build/tests/retrieval_consumer . heldOut"
      qaExec "nim c -d:nimagentProfile=offline --path:src -o:build/tests/retrieval_admission -r tests/consumers/retrieval/admission.nim"
      qaExec "nim c -d:nimagentProfile=offline --path:src -o:build/tests/offline_retrieval -r tests/consumers/retrieval/ranking.nim"
      qaExec "nim c -d:ssl --path:src -o:build/tests/catalogue-worker tests/campaigns/catalogue_worker.nim"
      qaExec "build/tests/catalogue-worker --self-test"
      qaExec "python3 tests/campaigns/test_catalogue_delegation_receipts.py --worker build/tests/catalogue-worker"
      qaExec "nim c -d:ssl --path:src -o:build/tests/ollama-transport-probe tests/campaigns/ollama_transport_probe.nim"
      qaExec "python3 -m unittest discover -s tests -p test_ollama_transport_qualification.py"
      qaExec "python3 -m unittest discover -s tests -p test_campaign*.py"

task campaign, "Qualify offline, or --live for the bounded provider comparison":
  var cmd = "python3 scripts/qa/campaign.py"
  # Nimble 0.26.2's commandLineParams also includes the Nim VM's --define /
  # --hints flags. Forward only arguments after the actual task action.
  var afterTask = false
  for i in 1 .. paramCount():
    let arg = paramStr(i)
    if afterTask:
      cmd.add " " & quoteShell(arg)
    elif arg == "campaign":
      afterTask = true
  exec cmd

task agent, "Compile an agent and its declared companion consoles":
  var cmd = "python3 scripts/build_agent.py"
  var afterTask = false
  for i in 1 .. paramCount():
    let arg = paramStr(i)
    if afterTask:
      cmd.add " " & quoteShell(arg.replace("--out-dir:", "--out-dir=").replace("--define:", "--define=").replace("--direction:", "--direction="))
    elif arg == "agent": afterTask = true
  exec cmd

task remote_acceptance, "Build and connect standalone HTTP and socket operators":
  exec "python3 tests/remote_acceptance.py"

task examples, "Compile all example binaries":
  let shard = qaShard()
  mkDir "build/examples"
  for i, exFile in [
    "example_basic_chat",
    "example_ollama",
    "example_tool_calling",
    "example_async_tool",
    "example_compiled_binary",
    "example_runtime_hooks",
    "example_advanced_rag_stream",
    "example_deterministic_runtime",
    "example_decision_bench",
    "example_run_result",
    "example_work_tools",
    "example_targeted_context",
    "example_procedure_resume",
    "example_autonomy_simple",
    "example_autonomy_durable",
    "example_durable_scheduler",
    "example_editable_memory",
    "example_memory_commit",
    "example_background_jobs",
    "example_mcp_local",
    "example_bounded_delegation",
    "example_docworkers",
    "example_optional_tools",
    "example_mission_trace",
    "example_provider_router",
    "example_usage_repair",
    "example_usage_revision",
    "code_zero_cli",
    "code_zero_v1_campaign",
    "emit_usage_costs_batch",
    "usage_costs_schema2_smoke",
    "deep_cli",
    "example_corpus_inquiry",
    "context_selection_lab",
    "browser_console",
    "research_qualification",
    "operator_integration"
  ]:
    if i mod shard.count == shard.index:
      qaExec "nim c -d:release -d:ssl --path:src -o:build/examples/" & exFile & " examples/" & exFile & ".nim"

  for i, example in ["first_run", "first_tool", "checked_tool"]:
    if i mod shard.count == shard.index:
      qaExec "nim c -d:release --path:src -o:build/examples/" & example & " examples/start/" & example & ".nim"

  for i, program in ["documents", "code_review", "deep", "workbench", "expedition"]:
    if i mod shard.count == shard.index:
      qaExec "nim c -d:release -d:ssl -d:withCli --path:src -o:build/examples/agent_" & program & " examples/agents/" & program & ".nim"

  # Each user harness compiles as its own executable; tasks and oracles are external.
  for i, harness in ["basic", "code_review", "document_meta", "document_navigation", "terminal", "tui_only", "structured", "structured_tui_only", "code_reactive", "code_progressive", "code_work", "code_hashline", "code_patch", "code_declared"]:
    if i mod shard.count == shard.index:
      qaExec "nim c -d:release -d:ssl -d:withCli --path:src -o:build/examples/harness_" & harness & " examples/harnesses/" & harness & ".nim"

task harness_acceptance, "Build independent SDK harnesses and drive them through arguments and a real PTY":
  exec "python3 tests/harness_binary_acceptance.py --compile build/harnesses"

task sdk_composition_acceptance, "Installed terminal combinations, PTY and linked entrypoints":
  exec "python3 tests/sdk_composition_acceptance.py"

task sdk_capabilities_acceptance, "Installed shared context/memory and specialized imports, no model":
  exec "python3 tests/sdk_capabilities_acceptance.py"

task decision_bench, "Compile and run the R42 console decision bench":
  mkDir "build/examples"
  exec "nim c -d:release -d:ssl --path:src -o:build/examples/example_decision_bench -r examples/example_decision_bench.nim"

task code_zero, "Compile the Code Zero v0 console agent binary":
  mkDir "build/examples"
  exec "nim c -d:release -d:ssl --path:src -o:build/examples/code_zero_cli examples/code_zero_cli.nim"

task sdk_acceptance, "Installed-package SDK and terminal acceptance (Python 3, POSIX PTY)":
  exec "python3 tests/sdk_acceptance.py"

task sdk_async_acceptance, "Installed-package async tool metadata acceptance (Python 3, POSIX)":
  exec "python3 tests/sdk_async_acceptance.py"

task sdk_installation_acceptance, "Documented installation from clone/ZIP and checkout relocation (Python 3, POSIX)":
  exec "python3 tests/sdk_installation_acceptance.py"

task sdk_convergence_acceptance, "Installed session budgets, provider transitions and interactive CLI":
  exec "python3 tests/sdk_convergence_acceptance.py"

task sdk_profile_acceptance, "Measure compiled adapter profiles from the installed package":
  exec "python3 tests/sdk_profile_acceptance.py"

task sdk_cli_acceptance, "Installed CLI exit status/streams and model identifier PTY regressions":
  exec "python3 tests/sdk_cli_acceptance.py"

task wave1_acceptance, "Installed composable work tools, context and revisable procedures":
  exec "python3 tests/wave1_acceptance.py"

task wave2_acceptance, "Installed editable memory, local MCP and bounded delegation":
  exec "python3 tests/wave2_acceptance.py"


task wave3_acceptance, "Installed usage examples and independent checks, no model":
  exec "python3 tests/wave3_verify.py self-test"
  exec "python3 tests/wave3_real.py --self-test"
  exec "python3 tests/wave3_acceptance.py"
  exec "python3 tests/v3r1_memory_acceptance.py --output build/v3r1-memory-acceptance"
  exec "python3 tests/postv3_api_provider_acceptance.py"


task namespace_lock, "Build optional Linux second-stage namespace lock launcher":
  mkDir "build"
  exec "nim c -d:release --path:src -o:build/nimagent-namespace-lock src/nimagent/workspace/namespace_lock.nim"


task native_namespace, "Build optional native Linux namespace supervisor":
  mkDir "build"
  exec "nim c -d:release --path:src -o:build/nimagent-native-namespace src/nimagent/workspace/native_namespace.nim"


task windows_job_guardian, "Build optional trusted Windows job recovery witness":
  exec "nim c -d:release --path:src -o:build/nimagent-windows-job-guardian.exe src/nimagent/workspace/windows_job_guardian.nim"
