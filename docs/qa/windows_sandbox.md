# Optional Windows AppContainer shell backend (candidate)

This backend is independent of Linux, Bubblewrap and default agent construction. `nimagent/tools/windows_shell` plugs into the existing host-authorized `ShellPolicy.executor`; `nimagent/workspace/windows_sandbox` owns the native process boundary. Windows 10+ with AppContainer and the job-list process-creation attribute is required. No elevation, fallback or automatic registration. Only explicitly authorized absolute argv for independent trusted .exe files; not cmd scripts or arbitrary PATH discovery. Arguments use Microsoft CRT escaping (applications with other parsers require host-specific contracts).

Host setup is deliberately explicit: create a fresh dedicated profile with `createWindowsSandboxProfile("nimagent.unique-name")` (returns the SID; existing names are not adopted by this function). The host provisions a **private** workspace with the minimum DACL for that SID and compatible low integrity label; grant the chosen trusted executable and its dependencies read/execute only as needed. Do not grant the source repository, home, journal, or credentials. The executor does not alter ACLs, copy a workspace, delete profiles automatically or publish changes. Use `windowsProfileSid` to identify a previously provisioned dedicated profile; the host must verify its ACLs and lack of network exemptions. AppContainer is not a mount namespace: other resources explicitly granted to the package SID or broad application-package groups may remain accessible. Zero capability SIDs do not establish an unconditional network-denial proof on a host with loopback exemptions or other brokered resources. No LPAC or firewall automation in this first lot. No claim of complete hostile-code isolation.

```nim
import nimagent
import nimagent/tools/[shell, windows_shell]
# privateWorkspace and trustedExe are host-provisioned absolute paths.
agent.attachWindowsShell(privateWorkspace,
  ShellPolicy(modes: {smArgv}, authorize: authorizeCommand),
  WindowsShellOptions(profile: "nimagent.unique-name",
    allowedExecutables: @[trustedExe],
    limits: WindowsSandboxLimits(memoryBytes: 512*1024*1024, maxProcesses: 16)))
```

Win32 native structs, UTF-16 command and fixed environment, three-handle allowlist for stdin EOF/stdout/stderr. Unnamed Job Object with kill-on-close, aggregate user CPU budget, job memory and active-process quotas; no breakaway. Job assigned **at creation** via PROC_THREAD_ATTRIBUTE_JOB_LIST, avoiding the suspended-but-unassigned crash window. Process starts suspended; verify job membership and AppContainer token SID/empty capabilities before resuming. Bounded separate pipe reads, wall-clock timeout, cancellation, then terminate the entire job and observe ActiveProcesses=0 and leader termination. Unconfirmed termination propagates through the existing shell effect contract. This is not a proof of file effects or an exact CPU wall-time limit. Profile cleanup is a separate host operation after all jobs terminate. Crash closes the non-inherited job handle and requests kernel termination; action reconciliation remains independent. Persistent private workspace and publication integration, LPAC, network and filesystem canaries and profile lifecycle recovery are follow-up work.

CI compiles the Win32 implementation on Windows and runs portable protocol tests. Actual execution fixture requires a dedicated profile, private ACL workspace and independently compiled trusted fixture: `NIMAGENT_WINDOWS_PROFILE`, `NIMAGENT_WINDOWS_WORKSPACE`, `NIMAGENT_WINDOWS_FIXTURE` (build tests/fixtures/windows_sandbox_payload.nim outside the workspace). No live qualification claimed when these are absent. Fixture checks real launch, output cap and timeout; host should additionally qualify restricted external file and socket access, job descendants and crash. Sources: https://learn.microsoft.com/en-us/windows/win32/secauthz/implementing-an-appcontainer ; https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects ; https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute .

The first adapter is root-only (no working-directory subpaths). It resolves the host root and approved executables through Windows file handles, compares final paths with Windows ordinal case-insensitive comparison, checks file identities again before each run, and passes the bound host executable path rather than the model's alias. The trusted host must still exclude concurrent host-side modification of executable bytes, directories and ACLs. The optional provisioned fixture now also leaves a child process behind and requires confirmed job teardown; set NIMAGENT_WINDOWS_OUTSIDE_CANARY to an independently protected readable-by-host file outside the private workspace to check an actual external-read denial and an authorized private write. Neither this single canary nor a zero-capability token proves general filesystem or network confinement.

## Host-owned disposable workspace (opt-in)

`createWindowsWorkspace(trustedParent, seeds)` creates a fresh randomly named AppContainer profile and a new private directory on a fixed local volume with persistent ACLs. The directory is created with a protected DACL, host/SYSTEM access, dedicated package access to the private tree and inheritable low integrity label. The actual ACL and mandatory label are read back before writing seed bytes. No ACL changes to existing directories, source repositories or executables. Explicit seed files (default 16 MiB, max 4096) use conservative relative names, reject .git, streams, DOS aliases and file/dir collisions. They carry bytes only, not source ACLs or links. The host still provisions trusted executable read/execute access and ensures the parent is trusted and not modified by other actors.

```nim
let lease = createWindowsWorkspace(privateParent,
  @[WindowsSeedFile(path: "src/main.nim", content: source)])
agent.attachDisposableWindowsShell(lease, shellPolicy,
  WindowsShellOptions(allowedExecutables: @[trustedExe]))
# host explicitly closes after use; false means inspect, not force deletion
if not lease.closeWindowsWorkspace():
  echo "Workspace cleanup requires review"
```

A host-only lease serializes governed calls and cleanup; confirmed termination returns to ready, uncertain termination/exception poisons the lease and prevents cleanup/reuse. A handle pins the root against deletion while active. Explicit close removes only the owned directory tree, never follows reparse points, never modifies attributes/ACLs of possible hardlinks, and then deletes the dedicated profile. Failed deletion is reported, not silently swallowed; partially cleaned leases cannot execute again. No automatic recovery after host crash, no automatic publication, no disk quota on the tree, no equivalent to OverlayFS or proof of blanket network denial. The host must not launch other processes with this profile or alter workspace security concurrently. Ordinary CI verifies the seed contract and compiles Win32; the live creation/seed/write/cleanup canary needs NIMAGENT_WINDOWS_WORKSPACE_PARENT and NIMAGENT_WINDOWS_FIXTURE (fixture must be readable/executable to the fresh profile). A new workspace starts with independently chosen bytes, never inherited changes from a prior lease.

The live disposable fixture also creates a host-side junction to a separate sentinel directory, verifies the link resolves, closes the lease and checks the sentinel is unchanged. This tests the no-traversal cleanup rule rather than assuming ordinary recursive deletion is safe. The directory's volume capability check resolves the already existing trusted parent.

## Windows candidate transfer and publication bridge

The existing candidate Git engine still requires a POSIX bounded subprocess runner (Windows runSubprocessArgv explicitly refuses separate/bounded capture; the non-POSIX worktree lock is a no-op). Do not bypass these safeguards. This first bridge allows a Windows execution host and a POSIX publication host. `candidateWindowsSeeds` reads the exact base blobs from the independent object store, not from mutable worktree files. It currently inherits the Git helper's 2 MiB single-command output cap. The host may also explicitly provide seeds. `exportWindowsCandidate(lease,journal,baseCommit)` takes a full-tree snapshot while the lease is exclusively admitted and no action is indeterminate in the supplied durable journal; the lease must be explicitly bound before its first run to that exact durable journal object/backend. The governed attach helper automatically binds a durable fsync journal when present; nondurable execution is still optional but cannot export. The host must not run other processes with the profile. It refuses reparse points, hardlinks, special entries, empty dirs and unsafe/case-ambiguous names, reads exact bytes using a no-follow Win32 file handle, and records the canonical SHA-256 digest. The unnamed data stream only is exported; no ACL, ADS, executable modes or .git are transferred. Bound: 16 MiB decoded, 24 MiB encoded, 4096 entries. Export is not authentication of the base or evidence of effect; the caller provides base and trusted transfer channel.

```nim
# Windows host (explicit owner journal)
let bundle = lease.exportWindowsCandidate(journal, baseCommit)
let encoded = encodeWindowsBundle(bundle)
let digest = windowsBundleDigest(bundle)
# POSIX publication host: trusted base, paths, destination and digest
let c = prepareCandidateFromWindowsBundle(repo, baseCommit, freshCandidate,
  modifiable, encoded, digest, addable, removable, publishRef)
let proof = c.verifyCandidate(publicationJournal, "oracle", trustedOracle)
let receipt = c.publishCandidate(publicationJournal, proof)
```

The host supplies the exact mandate, not the bundle. Import validates canonical encoding, digest, base, full path set, modifications, additions and removals before modifying a fresh independent candidate; the POSIX snapshot engine checks the resulting tree again. Existing Git modes are preserved, new files non-executable. If import fails after preparing the candidate, the private checkout may remain for host inspection; no destination ref is changed. No source tree mutation, no automatic transfer or publication. The digest provides integrity, not authenticity or permission; transport and destination must be explicitly trusted. Local Windows publication and durable crash recovery/adoption of Windows leases remain separate work; ownership binding in this lot is only for the lifetime of the live lease. Offline tests exercise binary roundtrip, alias/tampering rejection, mandate refusal and actual POSIX oracle/ref publication; provisioned Windows test adds real export and junction refusal.

## Generic native Windows process runner

The shared `workspace/windows_process.nim` now supplies the Win32 process engine for both the ordinary `runSubprocessArgv` Windows branch and the opt-in AppContainer adapter. Existing SDK result shape is shared via `subprocess_result.nim`. Generic processes retain the host token; this is **not** an AppContainer or a filesystem/network sandbox. Absolute .exe resolution (or explicit absolute PATH entries), CRT argv quoting, Unicode environment (nil inherits, supplied table replaces), atomic unnamed Job Object membership, kill-on-close and explicit stdio handle list. Optional maximum process count; POSIX-specific sandbox policies refuse rather than silently weaken. Separate/merged output, combined byte cap, live observer, deadlines and cancellation, native stdin writer with a C-owned copy and bounded cancellation/join, independent job/leader termination confirmation. Child that closes stdin early is allowed; unexpected pipe or wait failure is indeterminate. If the OS cannot confirm writer termination, retain worker storage rather than use-after-free and report unconfirmed. Cooperating host launchers must not use broad handle inheritance concurrently. Unlimited capture remains explicit via maxOutputBytes=0, and a blocking host observer can still delay cancellation. Windows 10+ Job List support required. Real ordinary Windows CI runs self-child duplex, environment/argv, cap, timeout/cancellation, descendant teardown and refusals; no AppContainer provisioning needed. Native Git candidate publication still requires Windows-specific worktree locking, safe snapshots/mode and Git configuration portability; do not infer it from this runner alone.

The Windows matrix also runs real Git init/hash-object/cat-file with NUL, high bytes and CRLF in stdin/stdout to check the public runGit contract, rather than only testing a synthetic child. This is a process I/O test, not yet a native candidate publication test.

### Publication sur le même hôte Windows

Le pont de transfert n'exige plus un hôte POSIX : `prepareCandidateFromWindowsBundle`, `verifyCandidate` et `publishCandidate` sont désormais proposés sur Windows, avec le runner et le verrou natifs. L'espace AppContainer reste distinct du checkout et du magasin Git de publication. Les restrictions de noms, octets et modes du profil Windows sont conservatrices. Voir docs/contracts/candidate.md pour le nouveau profil et la qualification. Le transfert est explicite et ne signifie pas publication automatique.
