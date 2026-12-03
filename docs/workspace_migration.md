# Compose a programming agent

> **Language.** This is the English translation. The French text in [`workspace_migration.fr.md`](workspace_migration.fr.md) is the reference if the two diverge.

The developer chooses the provider, permissions, accessible files, and authorized commands. `newWorkTools` builds tools that the SDK registry and dispatch execute in the ordinary run. The `file_worker` consumer shows an edit proposed by a simulated provider, protected by the `workRead` revision, then a read after reopening the session in another process. [Consumer](../tests/consumers/runtime_composition/file_worker.nim)

| Need | Public import | Contract |
| --- | --- | --- |
| Agent and session | `nimagent` | `newAgent`, procedures, resume, events, indeterminate actions, and artifact storage |
| Work tools | `nimagent/tools/work_tools` | `newWorkTools` with writable and readable files, edit strategy, and approved commands chosen by the host |
| Mandate and Git perimeter | `nimagent/workspace/[types, access, fingerprint]` | `WorkspaceMandate`, `prepareDedicatedWorktree`, repository and commit control, fingerprint of tracked content |
| Patch proposal and resume | `nimagent/workspace/[fingerprint, patch_guard]` | Control of real paths in the diff, preview of the fingerprint after apply, comparison of a persisted intention to the patch bytes and the observed Git state |
| Verification | `nimagent/workspace/[runner, verification]` | `executeApprovedCommand`, captures and limits. `RevisionChecks` links checks to edited revisions |
| Optional usage collection | `nimagent/runtime/provider_usage` | `attachUsageCostsEmitter` attaches collection to an OpenAI-compatible provider. The compiled profile decides availability |

For an application under a mandate, keep before writing the operation identity, the patch digest, and the post-modification fingerprint computed by `computeExpectedPostPatchFingerprint`. During reconciliation, the host recovers that intention by the action and proposal identity. `confirmAppliedPatch` verifies the digest, the real patch perimeter, the repository identity, its base commit, and the worktree fingerprint. An absent result leaves the reconciliation decision open. This observation triggers neither a write nor a restart.

## Import migration

Consumers of `nimagent/codezero` import the workspace modules from the table above and use `WorkspaceMandate`. For the former `deep` and `deep/verifier` imports, use `context/corpus` and `context/corpus_files`. Fingerprint computation keeps the historical prefix `codezero-source-v1`.

Other changed public imports, relative to `nimagent/`:

| Former import | Current import |
| --- | --- |
| `worktools` | `tools/work_tools` for tools and their attachment, `workspace/session_binding` for the durable project identity |
| `candidate`, `localgit`, `confinement` | same-named modules under `workspace/` |
| `shell` | `tools/shell` |
| `controls` | `controls/declarations` |
| `session_controls`, `tool_controls`, `shell_controls` | same-named modules under `controls/` |
| `config`, `inspection` | `core/config`, `runtime/inspection` |
| `roles`, `adaptation`, `normalization` | `roles/profiles`, `adaptation/behavior`, `normalization/normalizer` |
| `composition`, `comparison` | `context/presentation`, `lab/comparison` |

For module and behavior attachments, the shared control is `agent.requireModuleIdle()` (`core/runtime`).

Diagnostic and delivery-decision procedures are examples under `examples/procedures/`. Generic procedure constructors remain available via `import nimagent`. Generic context-lab scenarios are under `examples/context_lab/`.

The full demo application is under `examples/codezero/`. To keep using this workflow in a project, take that directory as application code and import its `application` module. It includes the former `agent_app`, application `types`, `fixture`, `campaign_fixtures`, and `costs_recipe` modules. The lab scenario that depends on this application is now `examples/codezero/scenarios.nim`. The repository continues to compile both former demo entry points. [Application](../examples/codezero/application.nim) · [Demo CLI](../examples/code_zero_cli.nim)
