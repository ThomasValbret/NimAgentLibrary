# Tools, workspace and confined execution

## Authority before execution

Use the shared tool registry and dispatcher. `llmTool` generates schema and a tool factory, not a sandbox. Explicit tool permissions, host authorization and mandatory confirmation govern calls; arbitrary Nim procedures run with host authority. [Tool guide](../tools.md), [workspace tools](../work_tools.md), [local modules](../local_agent_modules.md).

Revision-bound reading, editing, search and Git operation grants are separate from shell grants. A host should grant only necessary paths and commands. Scope and revision checks do not authorize a different destination or an arbitrary command. See [coder tools](../coder_tools.md) and [candidate contract](../contracts/candidate.md).

## Choose execution policy explicitly (development main)

| Backend | Semantics | Limits |
|---|---|---|
| Host/local process | Governed argv or script | Not OS isolation |
| Linux kernel lock | Landlock + seccomp, in place | No separate mount/PID namespace |
| Linux disposable namespace | Bubblewrap or independent Nim launcher; temporary overlay | Writes discarded per invocation; optional cgroup, mandatory for native |
| Linux persistent candidate | Fresh namespace/cgroup per command, private checkout | Publication separately verified |
| Windows profile | AppContainer or LPAC plus Job Object | Not a mount namespace; host ACLs matter |
| Windows private lease | Fresh dedicated profile/private files; optional journal and witness | Explicit export, recovery and cleanup |
| Docker execution primitive | Separate host-managed Linux container adapter | Explicit trusted image/policy, not the common shell plan |

Use `nimagent/tools/confinement` and its [composition guide](../confinement.md). All backends are optional. No fallback to a weaker mode. The `nimagent/workspace/confinement` Docker primitive is distinct from that tool adapter. [Linux qualification](../qa/disposable_shell.md) · [Windows qualification](../qa/windows_sandbox.md).

## Propose, verify, publish

Host creates an independent candidate with exact base and allowed changes. The model edits private bytes; the host checks an immutable projection, then publishes only the verified tree to an authorized create-only ref. Windows can transfer a bounded canonical bundle to a separate host-owned Git candidate on the same host. Uncertain effects or teardown block progress; a process exit code is not an effect proof. [Candidate contract](../contracts/candidate.md) · [Coding recipe](../coder_mission_recipe.md) · [Security](../../SECURITY.md).
