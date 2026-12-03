# Modules for local agents

> **Language.** This is the English translation. The French text in [`local_agent_modules.fr.md`](local_agent_modules.fr.md) is the reference if the two diverge.

| Public import | Constructor choice | Operation |
| --- | --- | --- |
| `nimagent/controls/declarations` | Declarations, channels, constraints | Embedded calls and descriptions for adapters |
| `nimagent/controls/session_controls` | `sessionControls`, optionally `compactControl` | Diagnostics, journal, and compaction under budget |
| `nimagent/workspace/localgit` | `GitPolicy`, `newLocalGitTools`, `gitControls` | Git tools and user controls selected independently |
| `nimagent/workspace/scopes` | `ScopePolicy`, `newWorkspaceScopes`, `bindSession`, `scopeTools`, `scopeControls` | Local files and extension decisions |
| `nimagent/tools/shell`, `nimagent/controls/shell_controls` | `attachShell`, `shellControls`, `attachShellOutput` | Local process and explicit selection of a result |
| `nimagent/context/practices` | Rules carrying `Skill`s, customizable fields, channels | Revisioned contribution, consultation, and preferences |
| `nimagent/context/prepared_sources` | One cache per attachment | Reuse of a fragment batch under an explicit scope |

## Local Git

`GitPolicy(operations:reads)` provides status, branch and HEAD, diff, history, inspection by full commit identifier, tracked and new files, and the worktree list. Status includes the index fingerprint. Results report `status`, with Git code and bounded outputs when a command was run. An operation on an ordinary folder may return `no_repository`. Initialization is a distinct right, subject to confirmation by default.

Each write requires its operation to be explicitly selected. `confirm` chooses confirmations. Stage and unstage concern a literal path. Writes on an existing repository require `expectedHead` and `expectedIndex`. Stage also requires revision of the bytes read. Unstage keeps the file on disk. Commit verifies the modes, objects, and paths of the indexed tree and the exact list of approved paths. Updating the reference compares the old OID. Creating a branch and changing branch require an allowed name. Switch refuses local changes. Adding a worktree also requires an exact, free, and allowed destination. The reference profile selects Git reads.

The module uses `runGit` and its bounded executor. Transport protocols are disabled for these invocations. Hooks, fsmonitor, and commit signing are disabled. Operations that may run a Git filter are refused if external drivers are configured. An unmerged index, a Git operation in progress, a changed revision, or a dirty worktree produce distinct reasons. An ambiguous interruption of a write requires inspection before resume. Revision checks precede the effect. Other processes using the same account can still act between two Git commands. The directory and its configuration must be trusted.

Git reads cover the authorized repository, including historical data. Their perimeter differs from the fine-grained read rights of file tools. Network, cleanup, rewrite, and branch-deletion operations have no declaration in this module.

## File perimeter

`singleRoot` mode allows one root, `multipleRoots` a list, `extensibleRoots` an initial list and an extension ceiling. `processAccess` starts from `/` with the chosen operations. The kernel applies the account’s rights. Independent controls for file type, hidden paths, Git metadata, session storage, and maximum bytes continue to apply. These Linux tools also work in a directory without Git. Mandates tied to a commit keep their own constructor.

A root separately grants discovery, read, directory or file creation, edit, move, and delete. The most specific root governs each path. Edit requires the preimage hash and reuses the SDK’s native publication. Directory creation targets a single component in an existing parent. It grants no new right. Operations verify the identity of the opened root and work from its descriptor. Symbolic links, traversals, special files, and files with multiple hard links are refused for read or mutation. A move between two roots is refused.

`requestWorkspace` records a request with canonical root, reason, operations, and duration (process or persistent). Only the declared user channel can approve or refuse the exact identifier. On resume, persistent authorizations are compared to the current root identity, predicate, and ceiling. Authorizations that have become incompatible are removed. Session storage writable by third parties falls outside this contract.

Local shell and Git have their own permissions. A non-isolated shell can use the UID’s rights beyond the file tools’ perimeter. The host chooses the executor, limits, and confirmations. The model shell and the terminal command go through the same dispatch. The journal keeps `llm` or `user:cmInteractive` / `user:cmArguments` as origin. `/shell-context` allows injecting the last bounded result as revisioned data; `/shell` selects no new output.

## Practices, context, and cache

A rule references an identified `Skill`. The catalog locally tests request words, extensions of the targeted path, role, profile, and present tools. The constructor can supply words associated with a phase or a language. A sensitive tool declared in `beforeTools` requires full revision in the manifest before dispatch, then again after confirmation. The corresponding rule remains locked. Practice and project fragments are data under the host’s policy. Selection consumes no POST.

`/practices` presents identifiers, choices, and preferences. `/practice {"op":"edit","id":"verify","value":"…"}` modifies an editable practice. `enable`, `disable`, `reset`, `profile`, and `add` apply the catalog’s rights. An identifier added by the user starts with `local-`. Default storage is the session. For a project or personal scope, the host supplies read and save callbacks into its preference store; save receives the expected value to detect a concurrent write.

Project sources are reread under the policy applicable to each decision. Each attachment keeps a prepared batch under its scope as long as the selected sources and their bytes are identical. A change invalidates that batch. Other attachments and past manifests keep their state. Conversational continuity keeps the order of turns and tool call/reply pairs. The assembler places decision data before the last user request and keeps earlier history in place.

The manifest records the size and SHA-256 of the stable system content, a separate fingerprint of the tools schema, and the preparation result and duration per instrumented contributor. The budget always covers the full set of messages and schemas. Input and cache counters from the last provider receipt appear only when declared. Local fingerprints measure neither the prefix serialized by the adapter, nor a provider cache rate, nor a local KV cache. Preparation caches are rebuilt on restart.

## Terminal

`--help` describes the binary before the session opens. `/help` describes interactive controls. In a compatible terminal, the arrow keys recall or edit this process’s inputs. A backslash at end of line continues the prompt on the next line. `/more` expands the previous long output. Fragments remain provisional until the run status. Argument controls produce their result on stdout.

The host can enable `terminalInterrupt` for the POSIX terminal. Ctrl-C requests stop; the runtime checks the request before a new inference or a new effect and on receiving the reply. An in-flight HTTP request may wait for its reply or its transport timeout. The local shell attached to the agent stops its process group and waits for confirmed end. Effects already performed remain. A host executor must document its own stop semantics. Descendants that detach from the group require system confinement if the host must also control them.
