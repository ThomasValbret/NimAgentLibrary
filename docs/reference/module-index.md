# Source module inventory

The current tree contains **320 Nim source files** under `src/`. Use the [API map](api.md) to choose supported imports and the [SDK manual](../guides/sdk.md) to assemble an agent. Internal files, including those in `private/`, are listed for maintainers. Listing a file does not enable its capabilities.

## Files added since the comparison below

These paths supplement the pinned inventory. The release comparison below remains specific to its original revision.

| Source directory | Additional files |
|---|---|
| `src/nimagent` | [`cognition.nim`](../../src/nimagent/cognition.nim) · [`composition.nim`](../../src/nimagent/composition.nim) · [`diagnostics.nim`](../../src/nimagent/diagnostics.nim) · [`interface.nim`](../../src/nimagent/interface.nim) · [`remote.nim`](../../src/nimagent/remote.nim) · [`state_machine.nim`](../../src/nimagent/state_machine.nim) · [`testing.nim`](../../src/nimagent/testing.nim) |
| `src/nimagent/cli` | [`secure_terminal.nim`](../../src/nimagent/cli/secure_terminal.nim) · [`terminal_style.nim`](../../src/nimagent/cli/terminal_style.nim) · [`tui.nim`](../../src/nimagent/cli/tui.nim) · [`tui_completion.nim`](../../src/nimagent/cli/tui_completion.nim) · [`tui_picker.nim`](../../src/nimagent/cli/tui_picker.nim) · [`tui_view.nim`](../../src/nimagent/cli/tui_view.nim) · [`windows_console_input.nim`](../../src/nimagent/cli/windows_console_input.nim) |
| `src/nimagent/cognition` | [`catalog.nim`](../../src/nimagent/cognition/catalog.nim) · [`compute_tool.nim`](../../src/nimagent/cognition/compute_tool.nim) · [`deliberation.nim`](../../src/nimagent/cognition/deliberation.nim) · [`metacognition.nim`](../../src/nimagent/cognition/metacognition.nim) · [`postures.nim`](../../src/nimagent/cognition/postures.nim) · [`procedures.nim`](../../src/nimagent/cognition/procedures.nim) · [`semantic.nim`](../../src/nimagent/cognition/semantic.nim) |
| `src/nimagent/compat` | [`constructors.nim`](../../src/nimagent/compat/constructors.nim) |
| `src/nimagent/composition` | [`projects.nim`](../../src/nimagent/composition/projects.nim) · [`roles.nim`](../../src/nimagent/composition/roles.nim) |
| `src/nimagent/context` | [`catalogue_forecast.nim`](../../src/nimagent/context/catalogue_forecast.nim) · [`catalogue_forecast_binding.nim`](../../src/nimagent/context/catalogue_forecast_binding.nim) · [`catalogue_observations.nim`](../../src/nimagent/context/catalogue_observations.nim) · [`catalogue_refs.nim`](../../src/nimagent/context/catalogue_refs.nim) · [`documentary_catalogue.nim`](../../src/nimagent/context/documentary_catalogue.nim) · [`documentary_module.nim`](../../src/nimagent/context/documentary_module.nim) · [`read_recall.nim`](../../src/nimagent/context/read_recall.nim) |
| `src/nimagent/controls` | [`secure_input.nim`](../../src/nimagent/controls/secure_input.nim) · [`core_catalog.nim`](../../src/nimagent/controls/core_catalog.nim) |
| `src/nimagent/diagnostics` | [`pricing.nim`](../../src/nimagent/diagnostics/pricing.nim) · [`harness_graph.nim`](../../src/nimagent/diagnostics/harness_graph.nim) · [`metacognition_observer.nim`](../../src/nimagent/diagnostics/metacognition_observer.nim) · [`neural_catalogue.nim`](../../src/nimagent/diagnostics/neural_catalogue.nim) · [`react_observer.nim`](../../src/nimagent/diagnostics/react_observer.nim) |
| `src/nimagent/discovery` | [`catalogue_relations.nim`](../../src/nimagent/discovery/catalogue_relations.nim) · [`research_cognition.nim`](../../src/nimagent/discovery/research_cognition.nim) · [`web_research.nim`](../../src/nimagent/discovery/web_research.nim) |
| `src/nimagent/experimental` | [`asymmetric_transfer.nim`](../../src/nimagent/experimental/asymmetric_transfer.nim) · [`browser_console.nim`](../../src/nimagent/experimental/browser_console.nim) · [`console_contract.nim`](../../src/nimagent/experimental/console_contract.nim) · [`console_control.nim`](../../src/nimagent/experimental/console_control.nim) · [`console_trace.nim`](../../src/nimagent/experimental/console_trace.nim) · [`operator_link.nim`](../../src/nimagent/experimental/operator_link.nim) |
| `src/nimagent/interface` | [`panels.nim`](../../src/nimagent/interface/panels.nim) · [`window_port.nim`](../../src/nimagent/interface/window_port.nim) · [`identity.nim`](../../src/nimagent/interface/identity.nim) · [`gui.nim`](../../src/nimagent/interface/gui.nim) · [`gui_views.nim`](../../src/nimagent/interface/gui_views.nim) · [`gui_widgets.nim`](../../src/nimagent/interface/gui_widgets.nim) · [`tui_port.nim`](../../src/nimagent/interface/tui_port.nim) · [`terminal.nim`](../../src/nimagent/interface/terminal.nim) |
| `src/nimagent/lab` | [`agent_models.nim`](../../src/nimagent/lab/agent_models.nim) |
| `src/nimagent/memory` | [`plasticity.nim`](../../src/nimagent/memory/plasticity.nim) · [`procedural.nim`](../../src/nimagent/memory/procedural.nim) · [`procedural_compiler.nim`](../../src/nimagent/memory/procedural_compiler.nim) · [`procedural_events.nim`](../../src/nimagent/memory/procedural_events.nim) |
| `src/nimagent/memory/private` | [`procedural_control_flow.nim`](../../src/nimagent/memory/private/procedural_control_flow.nim) · [`procedural_feedback.nim`](../../src/nimagent/memory/private/procedural_feedback.nim) · [`procedural_qualification_store.nim`](../../src/nimagent/memory/private/procedural_qualification_store.nim) · [`procedural_resume.nim`](../../src/nimagent/memory/private/procedural_resume.nim) · [`procedural_semantic.nim`](../../src/nimagent/memory/private/procedural_semantic.nim) |
| `src/nimagent/normalization` | [`final_output.nim`](../../src/nimagent/normalization/final_output.nim) |
| `src/nimagent/optional_tools` | [`workspace_ocr.nim`](../../src/nimagent/optional_tools/workspace_ocr.nim) |
| `src/nimagent/providers` | [`ollama_metadata.nim`](../../src/nimagent/providers/ollama_metadata.nim) · [`scoped_native.nim`](../../src/nimagent/providers/scoped_native.nim) · [`scoped_openai.nim`](../../src/nimagent/providers/scoped_openai.nim) |
| `src/nimagent/remote` | [`preferences.nim`](../../src/nimagent/remote/preferences.nim) · [`terminal.nim`](../../src/nimagent/remote/terminal.nim) · [`controller.nim`](../../src/nimagent/remote/controller.nim) · [`crypto.nim`](../../src/nimagent/remote/crypto.nim) · [`locations.nim`](../../src/nimagent/remote/locations.nim) · [`recording.nim`](../../src/nimagent/remote/recording.nim) · [`relay.nim`](../../src/nimagent/remote/relay.nim) · [`relay_host.nim`](../../src/nimagent/remote/relay_host.nim) · [`transport.nim`](../../src/nimagent/remote/transport.nim) |
| `src/nimagent/runtime` | [`recording_level.nim`](../../src/nimagent/runtime/recording_level.nim) · [`intent_priority.nim`](../../src/nimagent/runtime/intent_priority.nim) · [`trace_feed.nim`](../../src/nimagent/runtime/trace_feed.nim) |
| `src/nimagent/secrets` | [`broker.nim`](../../src/nimagent/secrets/broker.nim) · [`crypto_gcm.nim`](../../src/nimagent/secrets/crypto_gcm.nim) · [`encrypted_enrollment.nim`](../../src/nimagent/secrets/encrypted_enrollment.nim) · [`enrollment.nim`](../../src/nimagent/secrets/enrollment.nim) · [`envelope.nim`](../../src/nimagent/secrets/envelope.nim) · [`scoped_http.nim`](../../src/nimagent/secrets/scoped_http.nim) |
| `src/nimagent/state_machine` | [`agent_events.nim`](../../src/nimagent/state_machine/agent_events.nim) · [`induction.nim`](../../src/nimagent/state_machine/induction.nim) · [`plasticity_events.nim`](../../src/nimagent/state_machine/plasticity_events.nim) · [`procedural_traces.nim`](../../src/nimagent/state_machine/procedural_traces.nim) · [`session_binding.nim`](../../src/nimagent/state_machine/session_binding.nim) |
| `src/nimagent/storage` | [`session_copy.nim`](../../src/nimagent/storage/session_copy.nim) |
| `src/nimagent/testing` | [`scripted_provider.nim`](../../src/nimagent/testing/scripted_provider.nim) |
| `src/nimagent/tools` | [`result_observation.nim`](../../src/nimagent/tools/result_observation.nim) |
| `src/nimagent/utils` | [`secret_redaction.nim`](../../src/nimagent/utils/secret_redaction.nim) |
| `src/nimagent/workspace` | [`goal_verifier.nim`](../../src/nimagent/workspace/goal_verifier.nim) · [`markdown_goal.nim`](../../src/nimagent/workspace/markdown_goal.nim) · [`modules.nim`](../../src/nimagent/workspace/modules.nim) |

## Historical comparison with the release

Exact inventory at [`c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/commit/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba): **220 Nim source files** under src/. Release comparison by Git blob against [v0.5.1](https://github.com/ThomasValbret/NimAgentLibrary/commit/6d840e9838d1bd319f025e2a3ec00f06f9390648); identical, changed or new. This is a source inventory, not a promise that every module is public or stable. For curated entry points see [API map](api.md) and [module descriptions (FR)](../agent_modules.fr.md).

## `src`

| Module | Compared with 0.5.1 |
|---|---|
| [`nimagent.nim`](../../src/nimagent.nim) | identical |

## `src/nimagent/adaptation`

| Module | Compared with 0.5.1 |
|---|---|
| [`behavior.nim`](../../src/nimagent/adaptation/behavior.nim) | identical |
| [`correction.nim`](../../src/nimagent/adaptation/correction.nim) | identical |
| [`editing.nim`](../../src/nimagent/adaptation/editing.nim) | identical |
| [`presets.nim`](../../src/nimagent/adaptation/presets.nim) | identical |
| [`profiles.nim`](../../src/nimagent/adaptation/profiles.nim) | identical |
| [`protocol.nim`](../../src/nimagent/adaptation/protocol.nim) | identical |
| [`selection.nim`](../../src/nimagent/adaptation/selection.nim) | identical |
| [`suitability.nim`](../../src/nimagent/adaptation/suitability.nim) | identical |

## `src/nimagent`

| Module | Compared with 0.5.1 |
|---|---|
| [`agent.nim`](../../src/nimagent/agent.nim) | changed on main |
| [`context.nim`](../../src/nimagent/context.nim) | identical |
| [`delegation.nim`](../../src/nimagent/delegation.nim) | identical |
| [`discovery.nim`](../../src/nimagent/discovery.nim) | changed on main |
| [`docworkers.nim`](../../src/nimagent/docworkers.nim) | identical |
| [`jobs.nim`](../../src/nimagent/jobs.nim) | identical |
| [`mcp.nim`](../../src/nimagent/mcp.nim) | identical |
| [`memory.nim`](../../src/nimagent/memory.nim) | identical |
| [`messages.nim`](../../src/nimagent/messages.nim) | identical |
| [`mission_trace.nim`](../../src/nimagent/mission_trace.nim) | identical |
| [`optional_tools.nim`](../../src/nimagent/optional_tools.nim) | identical |
| [`recipes.nim`](../../src/nimagent/recipes.nim) | new on main |
| [`retrieval.nim`](../../src/nimagent/retrieval.nim) | identical |
| [`scheduler.nim`](../../src/nimagent/scheduler.nim) | changed on main |
| [`version.nim`](../../src/nimagent/version.nim) | identical |

## `src/nimagent/cli`

| Module | Compared with 0.5.1 |
|---|---|
| [`agentcli.nim`](../../src/nimagent/cli/agentcli.nim) | identical |
| [`confinecli.nim`](../../src/nimagent/cli/confinecli.nim) | identical |
| [`inbox.nim`](../../src/nimagent/cli/inbox.nim) | identical |
| [`interactive.nim`](../../src/nimagent/cli/interactive.nim) | identical |
| [`interrupt.nim`](../../src/nimagent/cli/interrupt.nim) | identical |
| [`tool_preview.nim`](../../src/nimagent/cli/tool_preview.nim) | identical |

## `src/nimagent/context`

| Module | Compared with 0.5.1 |
|---|---|
| [`agent_binding.nim`](../../src/nimagent/context/agent_binding.nim) | identical |
| [`builder.nim`](../../src/nimagent/context/builder.nim) | identical |
| [`citable_snapshot.nim`](../../src/nimagent/context/citable_snapshot.nim) | identical |
| [`citation_compose.nim`](../../src/nimagent/context/citation_compose.nim) | identical |
| [`compaction.nim`](../../src/nimagent/context/compaction.nim) | changed on main |
| [`contributors.nim`](../../src/nimagent/context/contributors.nim) | identical |
| [`corpus_files.nim`](../../src/nimagent/context/corpus_files.nim) | changed on main |
| [`corpus.nim`](../../src/nimagent/context/corpus.nim) | identical |
| [`documentary_ingestion.nim`](../../src/nimagent/context/documentary_ingestion.nim) | changed on main |
| [`evidence.nim`](../../src/nimagent/context/evidence.nim) | changed on main |
| [`experience.nim`](../../src/nimagent/context/experience.nim) | identical |
| [`live_documentary.nim`](../../src/nimagent/context/live_documentary.nim) | new on main |
| [`ocr_chain.nim`](../../src/nimagent/context/ocr_chain.nim) | new on main |
| [`passages.nim`](../../src/nimagent/context/passages.nim) | identical |
| [`practices.nim`](../../src/nimagent/context/practices.nim) | identical |
| [`prepared_sources.nim`](../../src/nimagent/context/prepared_sources.nim) | identical |
| [`presentation.nim`](../../src/nimagent/context/presentation.nim) | identical |
| [`project_guidance.nim`](../../src/nimagent/context/project_guidance.nim) | identical |
| [`relations.nim`](../../src/nimagent/context/relations.nim) | identical |
| [`selection.nim`](../../src/nimagent/context/selection.nim) | identical |
| [`sql_store.nim`](../../src/nimagent/context/sql_store.nim) | identical |
| [`store_contract.nim`](../../src/nimagent/context/store_contract.nim) | identical |
| [`task_assembler.nim`](../../src/nimagent/context/task_assembler.nim) | identical |

## `src/nimagent/context/private`

| Module | Compared with 0.5.1 |
|---|---|
| [`assembler_helpers.nim`](../../src/nimagent/context/private/assembler_helpers.nim) | identical |
| [`assembler_journal.nim`](../../src/nimagent/context/private/assembler_journal.nim) | identical |
| [`assembler_pipeline.nim`](../../src/nimagent/context/private/assembler_pipeline.nim) | changed on main |

## `src/nimagent/controls`

| Module | Compared with 0.5.1 |
|---|---|
| [`declarations.nim`](../../src/nimagent/controls/declarations.nim) | identical |
| [`session_controls.nim`](../../src/nimagent/controls/session_controls.nim) | identical |
| [`shell_controls.nim`](../../src/nimagent/controls/shell_controls.nim) | identical |
| [`tool_controls.nim`](../../src/nimagent/controls/tool_controls.nim) | identical |

## `src/nimagent/core`

| Module | Compared with 0.5.1 |
|---|---|
| [`config.nim`](../../src/nimagent/core/config.nim) | changed on main |
| [`execution.nim`](../../src/nimagent/core/execution.nim) | changed on main |
| [`features.nim`](../../src/nimagent/core/features.nim) | identical |
| [`goal.nim`](../../src/nimagent/core/goal.nim) | changed on main |
| [`mission_briefing.nim`](../../src/nimagent/core/mission_briefing.nim) | changed on main |
| [`procedure.nim`](../../src/nimagent/core/procedure.nim) | changed on main |
| [`run_result.nim`](../../src/nimagent/core/run_result.nim) | identical |
| [`runtime.nim`](../../src/nimagent/core/runtime.nim) | changed on main |
| [`security.nim`](../../src/nimagent/core/security.nim) | identical |
| [`sudo_auth.nim`](../../src/nimagent/core/sudo_auth.nim) | identical |
| [`task_runtime.nim`](../../src/nimagent/core/task_runtime.nim) | changed on main |
| [`workspace.nim`](../../src/nimagent/core/workspace.nim) | changed on main |

## `src/nimagent/core/private`

| Module | Compared with 0.5.1 |
|---|---|
| [`execution_dispatch.nim`](../../src/nimagent/core/private/execution_dispatch.nim) | changed on main |
| [`execution_entrypoints.nim`](../../src/nimagent/core/private/execution_entrypoints.nim) | changed on main |
| [`execution_loops.nim`](../../src/nimagent/core/private/execution_loops.nim) | changed on main |
| [`task_checkpoints.nim`](../../src/nimagent/core/private/task_checkpoints.nim) | identical |
| [`task_inference.nim`](../../src/nimagent/core/private/task_inference.nim) | changed on main |
| [`task_llm_decision.nim`](../../src/nimagent/core/private/task_llm_decision.nim) | identical |

## `src/nimagent/delegation`

| Module | Compared with 0.5.1 |
|---|---|
| [`bounded.nim`](../../src/nimagent/delegation/bounded.nim) | identical |
| [`subagent.nim`](../../src/nimagent/delegation/subagent.nim) | identical |

## `src/nimagent/discovery`

| Module | Compared with 0.5.1 |
|---|---|
| [`arch_report.nim`](../../src/nimagent/discovery/arch_report.nim) | identical |
| [`commands.nim`](../../src/nimagent/discovery/commands.nim) | identical |
| [`content.nim`](../../src/nimagent/discovery/content.nim) | identical |
| [`index.nim`](../../src/nimagent/discovery/index.nim) | changed on main |
| [`language_adapters.nim`](../../src/nimagent/discovery/language_adapters.nim) | identical |
| [`symbols.nim`](../../src/nimagent/discovery/symbols.nim) | identical |

## `src/nimagent/docworkers`

| Module | Compared with 0.5.1 |
|---|---|
| [`host.nim`](../../src/nimagent/docworkers/host.nim) | identical |
| [`protocol.nim`](../../src/nimagent/docworkers/protocol.nim) | identical |
| [`transform.nim`](../../src/nimagent/docworkers/transform.nim) | identical |
| [`worker_loop.nim`](../../src/nimagent/docworkers/worker_loop.nim) | identical |

## `src/nimagent/jobs`

| Module | Compared with 0.5.1 |
|---|---|
| [`approval.nim`](../../src/nimagent/jobs/approval.nim) | identical |
| [`kinds.nim`](../../src/nimagent/jobs/kinds.nim) | identical |
| [`persistence.nim`](../../src/nimagent/jobs/persistence.nim) | identical |
| [`store.nim`](../../src/nimagent/jobs/store.nim) | identical |

## `src/nimagent/lab`

| Module | Compared with 0.5.1 |
|---|---|
| [`comparison.nim`](../../src/nimagent/lab/comparison.nim) | identical |
| [`context_lab.nim`](../../src/nimagent/lab/context_lab.nim) | identical |

## `src/nimagent/mcp`

| Module | Compared with 0.5.1 |
|---|---|
| [`client.nim`](../../src/nimagent/mcp/client.nim) | identical |

## `src/nimagent/memory`

| Module | Compared with 0.5.1 |
|---|---|
| [`basic_memory.nim`](../../src/nimagent/memory/basic_memory.nim) | identical |
| [`candidate.nim`](../../src/nimagent/memory/candidate.nim) | identical |
| [`commit_adapter.nim`](../../src/nimagent/memory/commit_adapter.nim) | changed on main |
| [`context_provider.nim`](../../src/nimagent/memory/context_provider.nim) | identical |
| [`editable.nim`](../../src/nimagent/memory/editable.nim) | changed on main |
| [`hub_protocol.nim`](../../src/nimagent/memory/hub_protocol.nim) | identical |
| [`personal_store.nim`](../../src/nimagent/memory/personal_store.nim) | identical |
| [`prospective.nim`](../../src/nimagent/memory/prospective.nim) | identical |
| [`session.nim`](../../src/nimagent/memory/session.nim) | identical |
| [`vector_memory.nim`](../../src/nimagent/memory/vector_memory.nim) | identical |
| [`write_gate.nim`](../../src/nimagent/memory/write_gate.nim) | changed on main |

## `src/nimagent/mission_trace`

| Module | Compared with 0.5.1 |
|---|---|
| [`compare.nim`](../../src/nimagent/mission_trace/compare.nim) | identical |
| [`replay.nim`](../../src/nimagent/mission_trace/replay.nim) | identical |
| [`trace_export.nim`](../../src/nimagent/mission_trace/trace_export.nim) | identical |

## `src/nimagent/normalization`

| Module | Compared with 0.5.1 |
|---|---|
| [`normalizer.nim`](../../src/nimagent/normalization/normalizer.nim) | identical |
| [`regex.nim`](../../src/nimagent/normalization/regex.nim) | identical |

## `src/nimagent/optional_tools`

| Module | Compared with 0.5.1 |
|---|---|
| [`doc_reader.nim`](../../src/nimagent/optional_tools/doc_reader.nim) | identical |
| [`external_runner.nim`](../../src/nimagent/optional_tools/external_runner.nim) | identical |
| [`gaps.nim`](../../src/nimagent/optional_tools/gaps.nim) | identical |
| [`gmail.nim`](../../src/nimagent/optional_tools/gmail.nim) | identical |
| [`mission_goal.nim`](../../src/nimagent/optional_tools/mission_goal.nim) | identical |
| [`obsidian.nim`](../../src/nimagent/optional_tools/obsidian.nim) | identical |
| [`ocr.nim`](../../src/nimagent/optional_tools/ocr.nim) | identical |
| [`voice.nim`](../../src/nimagent/optional_tools/voice.nim) | identical |

## `src/nimagent/providers`

| Module | Compared with 0.5.1 |
|---|---|
| [`anthropic.nim`](../../src/nimagent/providers/anthropic.nim) | identical |
| [`base.nim`](../../src/nimagent/providers/base.nim) | identical |
| [`gemini.nim`](../../src/nimagent/providers/gemini.nim) | identical |
| [`llamacpp.nim`](../../src/nimagent/providers/llamacpp.nim) | identical |
| [`lmstudio.nim`](../../src/nimagent/providers/lmstudio.nim) | identical |
| [`ollama.nim`](../../src/nimagent/providers/ollama.nim) | identical |
| [`openai_compatible.nim`](../../src/nimagent/providers/openai_compatible.nim) | identical |
| [`router.nim`](../../src/nimagent/providers/router.nim) | identical |
| [`tool_call_adapter.nim`](../../src/nimagent/providers/tool_call_adapter.nim) | identical |
| [`tool_call_formats.nim`](../../src/nimagent/providers/tool_call_formats.nim) | identical |

## `src/nimagent/retrieval`

| Module | Compared with 0.5.1 |
|---|---|
| [`hybrid.nim`](../../src/nimagent/retrieval/hybrid.nim) | changed on main |

## `src/nimagent/roles`

| Module | Compared with 0.5.1 |
|---|---|
| [`interactive_bindings.nim`](../../src/nimagent/roles/interactive_bindings.nim) | identical |
| [`profiles.nim`](../../src/nimagent/roles/profiles.nim) | changed on main |

## `src/nimagent/runtime`

| Module | Compared with 0.5.1 |
|---|---|
| [`command_output.nim`](../../src/nimagent/runtime/command_output.nim) | identical |
| [`errors.nim`](../../src/nimagent/runtime/errors.nim) | changed on main |
| [`hooks.nim`](../../src/nimagent/runtime/hooks.nim) | identical |
| [`inference_receipts.nim`](../../src/nimagent/runtime/inference_receipts.nim) | identical |
| [`inspection.nim`](../../src/nimagent/runtime/inspection.nim) | changed on main |
| [`journal_http.nim`](../../src/nimagent/runtime/journal_http.nim) | identical |
| [`journal_sql.nim`](../../src/nimagent/runtime/journal_sql.nim) | identical |
| [`journal.nim`](../../src/nimagent/runtime/journal.nim) | changed on main |
| [`preparation.nim`](../../src/nimagent/runtime/preparation.nim) | identical |
| [`provider_usage.nim`](../../src/nimagent/runtime/provider_usage.nim) | identical |
| [`session_history.nim`](../../src/nimagent/runtime/session_history.nim) | identical |
| [`session_lifecycle.nim`](../../src/nimagent/runtime/session_lifecycle.nim) | identical |
| [`trace.nim`](../../src/nimagent/runtime/trace.nim) | identical |
| [`usage_costs_http.nim`](../../src/nimagent/runtime/usage_costs_http.nim) | identical |
| [`usage_costs.nim`](../../src/nimagent/runtime/usage_costs.nim) | identical |

## `src/nimagent/scheduler`

| Module | Compared with 0.5.1 |
|---|---|
| [`api.nim`](../../src/nimagent/scheduler/api.nim) | changed on main |
| [`autonomy.nim`](../../src/nimagent/scheduler/autonomy.nim) | new on main |
| [`leases.nim`](../../src/nimagent/scheduler/leases.nim) | identical |
| [`projection.nim`](../../src/nimagent/scheduler/projection.nim) | identical |
| [`types.nim`](../../src/nimagent/scheduler/types.nim) | changed on main |

## `src/nimagent/skills`

| Module | Compared with 0.5.1 |
|---|---|
| [`config_packs.nim`](../../src/nimagent/skills/config_packs.nim) | identical |
| [`skill_manager.nim`](../../src/nimagent/skills/skill_manager.nim) | identical |

## `src/nimagent/storage`

| Module | Compared with 0.5.1 |
|---|---|
| [`artifacts.nim`](../../src/nimagent/storage/artifacts.nim) | identical |
| [`backend.nim`](../../src/nimagent/storage/backend.nim) | changed on main |
| [`posix_perms.nim`](../../src/nimagent/storage/posix_perms.nim) | identical |

## `src/nimagent/tools`

| Module | Compared with 0.5.1 |
|---|---|
| [`builtin.nim`](../../src/nimagent/tools/builtin.nim) | identical |
| [`composition_contract.nim`](../../src/nimagent/tools/composition_contract.nim) | identical |
| [`confinement.nim`](../../src/nimagent/tools/confinement.nim) | new on main |
| [`disposable_shell.nim`](../../src/nimagent/tools/disposable_shell.nim) | new on main |
| [`edit_formats.nim`](../../src/nimagent/tools/edit_formats.nim) | identical |
| [`macros.nim`](../../src/nimagent/tools/macros.nim) | identical |
| [`metatools.nim`](../../src/nimagent/tools/metatools.nim) | identical |
| [`permissions.nim`](../../src/nimagent/tools/permissions.nim) | identical |
| [`registry.nim`](../../src/nimagent/tools/registry.nim) | changed on main |
| [`shell.nim`](../../src/nimagent/tools/shell.nim) | changed on main |
| [`web_search.nim`](../../src/nimagent/tools/web_search.nim) | new on main |
| [`windows_shell.nim`](../../src/nimagent/tools/windows_shell.nim) | new on main |
| [`work_tools.nim`](../../src/nimagent/tools/work_tools.nim) | changed on main |

## `src/nimagent/tools/builtin`

| Module | Compared with 0.5.1 |
|---|---|
| [`calculator.nim`](../../src/nimagent/tools/builtin/calculator.nim) | changed on main |
| [`computer_control.nim`](../../src/nimagent/tools/builtin/computer_control.nim) | identical |
| [`echo_tool.nim`](../../src/nimagent/tools/builtin/echo_tool.nim) | identical |
| [`time.nim`](../../src/nimagent/tools/builtin/time.nim) | changed on main |
| [`web_address.nim`](../../src/nimagent/tools/builtin/web_address.nim) | identical |
| [`web_transfer.nim`](../../src/nimagent/tools/builtin/web_transfer.nim) | identical |
| [`web.nim`](../../src/nimagent/tools/builtin/web.nim) | identical |
| [`workspace_tools.nim`](../../src/nimagent/tools/builtin/workspace_tools.nim) | changed on main |

## `src/nimagent/utils`

| Module | Compared with 0.5.1 |
|---|---|
| [`async_compat.nim`](../../src/nimagent/utils/async_compat.nim) | identical |
| [`digest.nim`](../../src/nimagent/utils/digest.nim) | identical |
| [`http_compat.nim`](../../src/nimagent/utils/http_compat.nim) | identical |
| [`json_compat.nim`](../../src/nimagent/utils/json_compat.nim) | identical |
| [`platform.nim`](../../src/nimagent/utils/platform.nim) | identical |
| [`process_groups.nim`](../../src/nimagent/utils/process_groups.nim) | identical |
| [`provider_send_registry.nim`](../../src/nimagent/utils/provider_send_registry.nim) | identical |
| [`token_estimator.nim`](../../src/nimagent/utils/token_estimator.nim) | identical |
| [`usage_json.nim`](../../src/nimagent/utils/usage_json.nim) | identical |

## `src/nimagent/validation`

| Module | Compared with 0.5.1 |
|---|---|
| [`json_schema.nim`](../../src/nimagent/validation/json_schema.nim) | identical |
| [`strict_json.nim`](../../src/nimagent/validation/strict_json.nim) | identical |

## `src/nimagent/workspace`

| Module | Compared with 0.5.1 |
|---|---|
| [`access.nim`](../../src/nimagent/workspace/access.nim) | identical |
| [`candidate.nim`](../../src/nimagent/workspace/candidate.nim) | changed on main |
| [`cgroup_limits.nim`](../../src/nimagent/workspace/cgroup_limits.nim) | new on main |
| [`change_watch.nim`](../../src/nimagent/workspace/change_watch.nim) | new on main |
| [`confinement.nim`](../../src/nimagent/workspace/confinement.nim) | identical |
| [`fingerprint.nim`](../../src/nimagent/workspace/fingerprint.nim) | changed on main |
| [`kernel_lock.nim`](../../src/nimagent/workspace/kernel_lock.nim) | new on main |
| [`localgit.nim`](../../src/nimagent/workspace/localgit.nim) | changed on main |
| [`namespace_lock.nim`](../../src/nimagent/workspace/namespace_lock.nim) | new on main |
| [`native_edit.nim`](../../src/nimagent/workspace/native_edit.nim) | identical |
| [`native_namespace.nim`](../../src/nimagent/workspace/native_namespace.nim) | new on main |
| [`patch_guard.nim`](../../src/nimagent/workspace/patch_guard.nim) | identical |
| [`project_files.nim`](../../src/nimagent/workspace/project_files.nim) | changed on main |
| [`project_policy.nim`](../../src/nimagent/workspace/project_policy.nim) | identical |
| [`runner.nim`](../../src/nimagent/workspace/runner.nim) | identical |
| [`scopes.nim`](../../src/nimagent/workspace/scopes.nim) | changed on main |
| [`session_binding.nim`](../../src/nimagent/workspace/session_binding.nim) | identical |
| [`session_forks.nim`](../../src/nimagent/workspace/session_forks.nim) | identical |
| [`subprocess_result.nim`](../../src/nimagent/workspace/subprocess_result.nim) | new on main |
| [`types.nim`](../../src/nimagent/workspace/types.nim) | identical |
| [`verification.nim`](../../src/nimagent/workspace/verification.nim) | identical |
| [`windows_bundle.nim`](../../src/nimagent/workspace/windows_bundle.nim) | new on main |
| [`windows_job_guardian.nim`](../../src/nimagent/workspace/windows_job_guardian.nim) | new on main |
| [`windows_lease_journal.nim`](../../src/nimagent/workspace/windows_lease_journal.nim) | new on main |
| [`windows_process.nim`](../../src/nimagent/workspace/windows_process.nim) | new on main |
| [`windows_sandbox.nim`](../../src/nimagent/workspace/windows_sandbox.nim) | new on main |
| [`windows_snapshot.nim`](../../src/nimagent/workspace/windows_snapshot.nim) | new on main |
| [`windows_workspace.nim`](../../src/nimagent/workspace/windows_workspace.nim) | new on main |
| [`windows_worktree_lock.nim`](../../src/nimagent/workspace/windows_worktree_lock.nim) | new on main |
