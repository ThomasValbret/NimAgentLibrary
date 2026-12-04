# Programming tools contract

> **Language.** This is the English translation. The French text in [`coder_tools.fr.md`](coder_tools.fr.md) is the reference if the two diverge.

## File-effect perimeter

`newProjectTools(root, session, permissions)` binds the tools to a Linux Git worktree and its Git directory. A commit may advance during the session. File revisions are rechecked at publication and the `head` field of `workChanges` identifies the commit used for comparison. The four permissions `pfEdit`, `pfCreate`, `pfMove`, and `pfDelete` are independent. The empty set exposes discovery, read, search, and change inspection. The mandated profile of `newWorkTools` keeps the fixed commit, the declared paths, and the preapproved `workCommand` commands. Outside Git, `newWorkspaceTools` provides workspace list, read, search, and write. Git classification and the project’s revisioned edit profile require a worktree with a first commit.

| Tool | Precondition and witness |
| --- | --- |
| `workspaceList`, `workSearch`, `workRead` | Bounded list, literal search in tracked and new non-ignored files, bounded UTF-8 read with SHA-256 of the full bytes. A missing path returns `absent`. |
| `workCreate` | Absent destination, exclusive creation and optionally parents. Returns the reread revision. An existing destination returns `destination_occupied`. |
| `workEdit` | Observed revision and exact replacement of a unique occurrence. Native publication verifies the preimage and rereads the postimage. |
| `workMove`, `workDelete` | Expected revision mandatory. Move requires an existing parent and a non-overwriting rename on the same filesystem. A stale preimage returns `stale_revision`. |
| `workChanges` | Without a path, short Git status, including names of new files. With a file path, bounded diff against HEAD, or against `/dev/null` for a new file. External diff, textconv, file-monitor, and clean-filter drivers are disabled for preview. |

`ProjectFilePolicy` by default excludes ignored files and hidden paths. Content actions exclude traversals, symbolic links, special files, multiple hard links, and binary content. Enumeration may show names without giving access to content. Writes use the worktree lock among cooperating writers. Native operations use directory descriptors and recheck source and destination before publication. A hostile external writer that moves directories concurrently requires OS isolation. The host must control Git metadata, the root, and storage. Concurrent operations between a shell and an external editor are subject to the same limits.

A tool result carries its business status. The end-of-call event attests that the SDK received that result. A publication whose effect may have started and whose outcome remains unknown leaves the action to reconcile. The intention artifact indicates expected paths and revisions. Several directory and file creations may leave a partial state.

## File authority and confirmations

`newProjectTools` accepts `policy`, `permissions`, and `confirmations`. The policy distinguishes paths in the Git index (`pcTracked`), new (`pcNew`), and ignored (`pcIgnored`). Each category has a set of list, search, read, create, edit, move, and delete rights. The list also respects the visibility of directories traversed. An authorized search reveals matching names and excerpts. Global change inspection filters names according to the list right, and an individual diff requires the read right.

```nim
import nimagent/tools/work_tools

var files = defaultProjectFilePolicy()
files.hiddenPaths = @[".gitignore", ".github/workflows"]
files.hiddenGrants = {paList, paRead, paSearch}
files.reservedPaths = @["secrets"]
files.grants[pcIgnored] = {paList}
let tools = newProjectTools(root, session, permissions = {pfCreate, pfEdit},
  policy = files, confirmations = {pfEdit})
```

This host allows creation in an authorized category, subjects edit to confirmation, and leaves move and delete out of the registry. The hidden-paths list and the `hiddenGrants` ceiling limit what each operation can do on those paths. Git rules are read at every decision. Authorizing an edit of `.gitignore` can therefore change files’ category. A sensitive prefix can be reserved independently of Git. A reserved path overrides all authorizations and any `.git` component remains forbidden. The default profile keeps confirmation of create, move, and delete. A more restrictive policy or a common SDK control can still refuse a call. The policy is re-evaluated before the effect, under the work lock. It applies to file tools. OS accesses of a process launched by the shell depend on its executor.

## Hierarchical documents

The opt-in module `nimagent/context/project_guidance` attaches a `ProjectGuidance` to the agent. The constructor chooses document names, initial paths, root-first or proximity-first order, argument fields that designate new targets, the per-source ceiling, the number of sources, and the context budget. Only readable documents in the ancestor chain of the targets enter the fragment store. Inference rereads their bytes. The SDK assembler presents them as project data and publishes their revisions in the manifest.

For a target marked `beforeEffect`, dispatch requires that the manifest fully covers the applicable revisions. A create proposal can therefore be deferred before confirmation so that the next turn examines the destination’s guidance. A move takes both paths into account. The check is repeated after confirmation. A size or context limit can block the effect until the documents fit. The attachment preserves the host’s pre-call hook and contributes to the same assembly as the existing context factory and other sources. [Documentary consumer](../tests/consumers/sdk_cli/researcher.nim)

## Process execution

`newShellTool(root, session, policy)` requires the exposed modes and a host callback `authorize(ShellRequest)`. The CLI cannot attach this tool. `argv` mode passes an executable and its separated arguments. `shell` mode interprets the script with `/bin/sh -c`. The request may designate an ordinary subdirectory if `allowSubdirectories` is enabled. The process may then perform a `chdir` itself.

The policy provides the transmitted variables (only `PATH=/usr/bin:/bin` is provided by default), the timeout, capture and preview ceilings, an optional process quota, and the authorization callback. SDK confirmation is mandatory by default. If its confirmation path is disabled, dispatch refuses the operation. An automated host can explicitly set `requireConfirmation=false` and apply its exact authorization in the callback.

The result associates command, directory, operation identifier, duration, exit code, stdout and stderr, truncation, and artifact identifier. The artifact keeps the capture within the fixed total limit. Non-UTF-8 bytes are encoded in base64. A non-zero code, a timeout, excess output, and a launch failure each have a distinct status. Timeout and excess output interrupt the process group. Modifications already made may remain. An executor exception after it has taken charge leads to an indeterminate action.

The local executor requires Linux with `close_range(CLOSE_RANGE_CLOEXEC)`. It launches the command under the program’s UID, filters the environment, and closes inherited descriptors at execution. It applies `no_new_privs` and uses a process group. The optional `maxProcesses` quota uses `RLIMIT_NPROC` by real UID. The executor refuses a request for that quota under UID 0. The value zero keeps the inherited limit.

**The local shell has the host UID’s file and network access.** It can launch project code, write elsewhere, and spawn descendants that leave its group. For untrusted code, supply `ShellPolicy.executor` tied to an isolated environment, with mounts, network, resources, and termination controlled by the host. That callback must respect the timeout and output limits, return both streams, and signal an uncertain outcome with an exception. The SDK keeps dispatch, confirmation, journal, and storage.

## Contributions to a decision’s context

A host can keep its `contextRequestFactory` or its `useContext` selection and add several independent sources to it. `nimagent/context/contributors` exposes the attachments. The `collect` function supplies an updated selection at every decision. Content remains in the store chosen by the host. The common assembler opens fragments under their scopes and verifies revision.

```nim
import nimagent
import nimagent/context
import nimagent/context/contributors

let store = newAutonomousContextStore()
let note = store.putContextSource("catalog:17", "Edition 2026, page 12", scope="catalog")
agent.attachContributor(ContextContributor(id: "catalog", collect:
  proc(active: Agent): FragmentContribution =
    FragmentContribution(store: store, allowedScopes: @["catalog"], maxTokens: 400,
      pins: @[PinnedFragmentRequest(fragmentId: note.fragmentId, revision: note.revision)])))
```

The identifier belongs to the constructor. Each fragment batch declares admitted scopes, forbidden subjects, references, and optionally a priority and a ceiling. Content type comes from the fragment’s metadata. A reference without revision follows the current revision. An old revision requires explicit historical admission. The registry adjusts between runs with `attachContributor` and `removeContributor`. A permanent contribution, especially one tied to an effect guard, refuses isolated removal.

All candidates compete for the same input budget, after reserving instructions, conversation, tools, and output. A contributor-specific ceiling can only reduce the place granted to it. With `requireComplete: true`, each reference must be present in full in the final projection, otherwise the run is suspended with `required_contribution_unavailable`. The manifest specifies the contributor, source, revision, range, and omission reasons. Older decisions keep their own manifest.

The assembler keeps the host’s instructions and the role’s fixed instructions at system level. The role’s editable preferences are labeled in a user message. Documents and tool results keep their data status. A text change cannot register a tool, modify the connection, or approve an effect. [Role control](compiled_control.md)

### Host-defined shell effect verification

By default, `workShell` remains opaque and is refused by `requireVerifiedEffects`. Hosts may declare `ShellPolicy.effect = ShellEffectContract(id: ..., prepare: ..., probe: ...)` for a narrowly authorized command family. Both callbacks must be read-only, bounded and trusted, and preparation must be deterministic. The destination witness is recorded before execution and rechecked. The process receipt is tied to the stable invocation key; only an independent destination observation confirms the postcondition. Exit zero is not proof; inconclusive observations block subsequent effects. This is not a sandbox or proof of absence of other effects. Verified mode requires governed dispatch, not direct Tool.action. Change the contract identifier when semantics change.

### First opt-in Linux kernel lock

`ShellPolicy.kernelLock = KernelLockPolicy(enabled: true, readOnlyRoots: @["/usr", "/lib"], writableRoots: @[workspace])` applies Landlock ABI >= 3 and a native seccomp filter before execve. Host-selected directory roots must exist; writable roots stay within the workspace. The filter denies socket creation, including UNIX sockets, and selected sensitive kernel interfaces; inherited descriptors are closed on exec. Unsupported kernels/architectures fail closed without an unrestricted fallback. This is not effect verification or a complete hostile-code sandbox: PID/mount namespaces, signals, cgroups and OverlayFS remain future work; metadata and permitted output channels are not confidential.
