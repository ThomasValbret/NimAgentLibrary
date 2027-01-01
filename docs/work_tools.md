# Reusable work tools

> **Language.** This is the English translation. The French text in [`work_tools.fr.md`](work_tools.fr.md) is the reference if the two diverge.


File, edit, and command tools are available independently of the Code Zero and
Deep applications and their demonstrators. On development main the standard
workspace-enabled profile exposes `projectEditModule` and `WorkToolLimits` through
`import nimagent`. The host chooses which tools to attach.
No third-party Nim package, SQL database, or external service is required.

```nim
import nimagent
import nimagent/tools/work_tools

let session = newSession()
let agent = newAgent(session = session, tools = newWorkTools("/path/to/checkout", session,
  modifiableFiles = @["src/main.nim"],
  commands = @[approvedCommand("tests", "nim", @["c", "-r", "tests/test_main.nim"], timeoutMs = 30_000)]))
# agent.runSync("Inspecte le défaut et propose une correction vérifiée")
```

The three construction lines use the same `Session`, its storage, and the usual
dispatch. The compilable example [example_work_tools.nim](../examples/example_work_tools.nim)
is local/deterministic and calls no model. The block above issues no call while
`runSync` remains commented; supplying your own provider or `offline=true`
follows the usual SDK path. The tools also compose with `runProcedure`.

`newWorkTools(root, session, ...)` fixes the current Git HEAD and creates a
temporary state directory **outside** the checkout. For durable storage, supply a
`Session` on `newFileStorageBackend`, then the same object to the agent and the
tools. The advanced overload `newWorkTools(mandate, session, limits, clock)`
consumes `WorkspaceMandate` directly. The module exports the mandate, approved
commands, and limits needed for this composition.

## Tool contracts

| Tool | Input | Result |
|---|---|---|
| `workRead` | `path`, `startLine=1`, `maxLines`, `maxBytes` | text, **full** SHA-256 of the current file, lines/bytes and explicit truncation |
| `workSearch` | `query` (literal substring, case-insensitive) | hits (path, line, revision, excerpt), `examinedPaths` (authorized files actually opened), counters and truncation |
| `workEdit` | `path`, `expectedRevision`, `oldText`, `newText` | unique-occurrence replacement, new revision, checkout fingerprints and proof artifact |
| `workCommand` | `commandId` | `status`, `stdout`, `stderr`, `exitCode`, duration, counters and `artifactId` |

Only regular UTF-8 files without NUL, tracked in `100644` mode at the base, are
read/edited. Modifiable files are readable; `readableFiles` and
`readablePrefixes` add read rights. The default read prefix is `.`: pass
`readablePrefixes=@[]` to limit to explicitly named files. Hidden files remain
refused by default (`allowHidden=false`).
`workSearch` does a literal per-line search, not a semantic search.
Choose a distinctive word or a passage that actually appears in the files.
The result ceiling is configured by the host with `WorkToolLimits.maxSearchResults`;
it is not asked of the model. The search, its bytes, and its file count remain
bounded by host policy. Even without a hit, `examinedPaths` enumerates the
authorized files opened for that query so a later `workRead` can target a
concrete path without inventing it.

Absolute paths, traversals, symbolic links, and repository/HEAD changes are
refused by the common workspace and mandate controls.

`expectedRevision` comes from `workRead` or a search result. If the bytes have
changed, the edit returns `stale_revision` before any write. Edits go under the
existing Code Zero lock, through its patch inspector and `git apply --check`,
then apply the same verified bytes. The full patch and expected revisions are
stored before mutation. Success then requires the expected revision and an
authorized checkout state. A final drift is `indeterminate`, never an implicit
success. As with the existing common lock, serialization covers cooperating
writers; no portable filesystem CAS against an arbitrary editor that ignores the
lock is claimed.

Commands are declared by the host with `approvedCommand(id, executable,
args, workingDir=".", timeoutMs=30000, envAllowlist=[])`. The model chooses only
the identifier: additional JSON arguments are refused. `workingDir` is relative
to the checkout and controlled; no implicit `/bin/sh` or interpretation of a
shell string is added. A command may write outputs into the outer state
directory; modifying sources during its execution makes the result
`indeterminate`. A checkout containing out-of-mandate changes, untracked, or
ignored files is refused before launch, as with the Code Zero runner.
Use a clean/dedicated checkout and the `TMPDIR`/cache paths imposed by the
runner.

The common runner provides a scrubbed environment, temporary HOME/cache, process
limits, a POSIX group, and an exclusive lock. It does not constitute network
isolation or a full container: the host approves the program and its arguments.
Separate bounded capture fails explicitly on a non-POSIX system; it does not
claim to provide guarantees absent from that platform.

## Declared editing and anchored reads

Harnesses may choose `esExact`, `esPatch`, `esHashline` or `esDeclared`.
Declared exposes one `workEdit` call with a mandatory per-call
`strategy: "exact" | "patch" | "hashline"` and only the fields belonging to
that concrete format. Mixed fields are refused before mutation. No
intermediate selector call is required.

`workRead` automatically returns numbered anchors for complete returned
lines, irrespective of the selected editor. No additional argument or tool
call is required. Each anchor is the line number and the first
eight hex characters of SHA-256 of the line bytes excluding LF. Every edit
still requires the full current file SHA-256 as `expectedRevision`.

With `projectSearchModule(..., catalogueEditAnchors=true)`, a work harness can expose the two verified declaration-range anchors and full file
revision in its addressable catalogue. These are not necessarily full
function-body boundaries. Catalogue anchors are omitted for non-LF
editions, under budget pressure, or absent authorization. They never grant
write permission; read the passage when its content is not sufficiently known.

Hashline `replace` consumes inclusive line boundaries. For a nonempty replacement
without a final LF the consumed LF (or CRLF) is preserved. Set
`literalLineEndings: true` on an edit for byte-for-byte replacement, including
intentional newline removal. Empty text still deletes; insertions remain literal.

## Bounds and artifacts

`defaultWorkToolLimits()` sets:

| Limit | Default | Scope |
|---|---:|---|
| `maxReadBytes` | 4 096 | UTF-8 bytes of read content / sum of search excerpts |
| `maxReadLines` | 80 | complete lines at most in a read |
| `maxFileBytes` | 1 048 576 | bytes read per file before revision/edit; a larger file is refused, no partial revision announced |
| `maxSearchFiles` | 100 | examined file payloads; metadata enumeration uses the common Git tree |
| `maxSearchResults` | 25 | matching lines at most |
| `maxInlineOutputBytes` | 1 024 | sum of stdout/stderr previews in the result |
| `maxCommandOutputBytes` | 1 048 576 | captured stdout/stderr sum before stopping the group |

Values requested by the model are capped to the host limits. Bounds apply to
content bytes; the JSON envelope and escaping add their own size. The
runner/patch snapshot checks inspect the full tracked checkout and are not
presented as a paginated file read.

Each command output is kept in a structured artifact of the **same
StorageBackend** then recorded in the session. The inline response gives its
previews and `artifactId`; `artifactRead` is the session’s standard reader.
The complete result contains the captures, not unlimited output: on exceeding
`maxCommandOutputBytes`, the group is stopped, `status="output_limit"`,
`outputLimitExceeded=true`, and the lost suffix is never claimed to be archived.
The `stdoutBytes`/`stderrBytes` fields count the bytes observed before stop.
Historical combined order follows pipe drainage; no exact order between stdout
and stderr is promised. Artifacts known from the session’s tool messages are
re-registered when tools are reconstructed; they do not become readable by
another session.

Command statuses: `ok`, `failed` (non-zero exit), `timed_out`, `output_limit`,
`launch_failed`, `indeterminate` (checkout drift), or `denied`. A timeout and an
output limit remain distinct, even though both have `exitCode=-1`.
Standard dispatch/journal keeps events and the indeterminate state until the
call has finished; no second task runtime is added.

## Verification

`tests/test_work_tools.nim` composes an independent agent with the **two public
imports**, then calls the shared dispatch. It covers scope/bounds, stale and
valid edit, exit code 7, stdout/stderr, timeout, capture limit, missing program,
unapproved command, standard artifact, and an attempt to override argv from the
model. The same file can be compiled against a package installed outside the
checkout, without `--path:src`. Git/Python fixtures and simulated providers do
not constitute proof of better reasoning or a user driver.

A complete read from line 1 keeps the final newline: if it is not truncated, its
bytes can be re-ingested as-is with `putContextSource`, with an identical
revision. The final newline counts in the bound.
For LF-only editions, `workRead` includes the additive
`catalogueSourceUriSha256` field. A progressive catalogue attached to the
same workspace may use complete returned lines and the exact revision;
the absolute locator itself is not added to the tool reply. Partial line
previews are not counted as coverage. This does not grant discovery or
editing rights.
Each `workSearch` hit also includes the workspace-bound location digest.
The explicitly progressive catalogue uses the latest settled search and its
first eight distinct source editions in a bounded prefix. Stale revisions,
other roots and empty/failed searches never revive an older hit.
Durable backend errors surface as `StorageError` at dispatch; they are not
converted into a successful command result. After reopen, reconstructing the
tools with the same session re-registers references from the persisted complete
messages, even when their inline projection was short.

## Choosing and changing the edit format

```nim
import nimagent
import nimagent/tools/work_tools

let agent = newAgent(offline = true)
let editor = agent.bindWorkTools(repo, @["src/module.nim"], esHashline)
editor.selectEditStrategy(agent, esPatch)
```

In this excerpt, `repo` denotes the path of a Git checkout. The binding keeps
the session, preexisting tools, and the agent’s controls.
The change happens between two runs. The model always receives a single
`workEdit` function. The historical constructor `newWorkTools` also accepts
`editor = newWorkEditor(esHashline)`. Its default remains exact replacement.

| Strategy | Additional fields beyond `path` and `expectedRevision` | Scope |
|---|---|---|
| `esExact` | `oldText`, `newText` | One unique occurrence, possibly multiline |
| `esPatch` | `patch` | One unified Git diff, with headers and hunks, for the single declared path |
| `esHashline` | `edits` | 1 to 128 ordered operations on the read revision |
| `esDeclared` | `strategy` and fields of the chosen format | One concrete edit per call |

By default, `workRead.anchors` contains one anchor per fully rendered line, in
content order. An anchor associates the line number (1-based) with the first
eight hexadecimal digits of the SHA-256 of the line bytes before LF. CR, if
present, is part of those bytes. The number distinguishes duplicates and digest
collisions. The full revision binds all anchors to the same file state. For an
empty file, the first page provides an empty anchor.

### Read each anchor next to its source

On development main the host can select this presentation on the work module.
The model still calls `workRead` with the same arguments.

```nim
import nimagent

let edits = projectEditModule("./workspace", @["src/main.py"], strategy = esHashline,
  limits = WorkToolLimits(pairedAnchors: true, enrichedFeedback: true))
```

`anchoredLines` replaces `content` and `anchors` with a list of
`[anchor, text]` pairs. Copy the first element directly into `first` or
`last`. The second preserves indentation and any CR. The optional
`partialLine` carries the remaining UTF-8 bytes without an anchor, including
any separating LF. Joining the texts with LF and appending that suffix
reconstructs the source excerpt. `returnedBytes` counts source bytes.
Revision checks and read limits still apply. A rejected anchor never
triggers an automatic rewrite. Enriched feedback adds `anchorReason` to
identify syntax, file bounds, digest, ordering and operation errors.

### Replace or insert

Each operation contains `op`, `first`, `last`, and `text`. `replace` replaces
the inclusive interval of the two anchors, including the terminator of the last
line. Empty text deletes that interval. `before` and `after` insert around a
single line and require the same anchor at both bounds. The supplied text
contains the intended terminators. Ranges must be disjoint and increasing. The
SDK translates the entire proposal before publishing the write intent.

The patch uses `git apply` in a temporary directory to compute the expected
bytes. All strategies go through the same mandate, HEAD, Git mode, revision,
size, and UTF-8 control. They share the work lock, diff inspection, intent and
result artifacts. State readers of the same worktree use the same lock path for
mutating tools, even with distinct state directories. External processes that
ignore this lock may still intervene. An `indeterminate` result asks to confront
the evidence with the current file.

## Comparing two assemblies

The optional public module `nimagent/lab/comparison` freezes the starting commit
with `newComparison`. `prepareTrial` creates an independent clone and a session
on a file backend under the chosen directory. Uncommitted local modifications of
the initial repository stay outside the variants. A provider factory must build
a fresh instance on each call. The host sets step, inference, POST, and tool
limits for the entire variant group, with an identical envelope per trial.

`compare` calls the same exercise and the same oracle on each variant.
The default exercise uses `runTowardGoalSync`. A deterministic exercise may call
the public dispatch. The verification callback receives the checkout path after
the exercise. JSON lines distinguish its verdict, the execution result, events,
provider reservations, proposal bytes, elapsed time, and parent-process CPU.
Compile with `-d:nimAllocStats` to count Nim allocations. Monetary costs of a
provider-backed run remain unknown without prices.

The program [prepare_comparison.nim](../examples/composition/prepare_comparison.nim)
prepares two OpenAI variants in configuration mode with the same model.
The examples [coding.nim](../examples/composition/coding.nim) and
[duration.nim](../examples/composition/duration.nim) show two assemblies that
use the same facade and different tools.

With the CLI enabled, `runCliMain` accepts `--goal start "objectif"`, `--goal
list`, `--goal show ID`, `--goal advance ID`, and `--goal cancel ID`. Output is
JSON. A distinct process reopens the same session backend on each invocation.
The conversational progress command returns the business status in `attainment`.
The exit code is 1 for failure, 4 for a suspended or cancelled stop, 64 for an
invalid command. For an application procedure, the embedded client supplies its
callbacks to `goalCommand`.

### Session resume and active contract

After restart, the host explicitly reattaches its strategy with
`agent.bindWorkTools(repo, files, esPatch)`. Historical arguments remain in the
journal and the session messages. Dispatch validates every new call against the
active schema. An indeterminate action prevents strategy change and facade
reattachment. Dispatch also refuses new edits and commands until
reconciliation, including for tools assembled by the low-level constructor.

A write whose receipt is missing or whose final fingerprint diverges may already
have produced an effect. The journal keeps its action pending reconciliation.
Locks serialize cooperative writers. Host-authorized commands execute with the
process rights. A campaign that executes model-supplied code must isolate that
code at the system level.

Git mandate, read, patch control, fingerprint, and execution primitives are
under `nimagent/workspace/`. The public mandate type is `WorkspaceMandate`.
Existing fingerprints and storage formats are preserved.

In a comparison result, `schemaBytes` measures the initial registry.
`schemaBytesByInference` describes the schemas projected at observed inferences
and keeps an unknown value for uninstrumented paths.
`reportedTokenDelta` requires a reported consumption for all sends of the trial.
An unknown financial cost remains `null`.

The [Patch / Hashline campaign](../examples/comparison/README.md) provides a
reserved protocol, its oracles, and a keyless preparation. It relies on
`nimagent/lab/comparison` and the SDK’s OpenAI connector.

## Edit feedback and experimental publication

The host enables enriched feedback with `limits.enrichedFeedback = true` in
`projectEditModule`, `newWorkTools` or `bindWorkTools`. The three strategies keep the name
`workEdit`. The result contains the path, before/after SHA-256, workspace
fingerprints, and references to the intent and end artifacts.
After the common verification, the editor rereads the file bytes and compares
them to the expected content before building `feedback`. A divergence after
intent leaves an indeterminate action in the journal.

`beforeRange` and `afterRange` are zero-origin, exclusive-upper-bound line
intervals. Excerpts number lines from one like `workRead` and include their line
endings. A change in line count produces a single encompassing range. Feedback
contains at most four ranges and five lines per excerpt. The source-excerpt
budget is `maxInlineOutputBytes`, in addition to the structured fields. An
omission is signaled by `truncated`. The intent artifact keeps the full patch.

Hashline attaches current anchors to its excerpts. On an invalid digest, the
diagnostic proposes up to three neighboring lines in the authorized file. The
full revision remains a precondition. An explicit new proposal must be submitted
to modify the file.

On Linux, `limits.nativeEdit = true` enables the experimental path by intervals
and `writev` at the edit publication point. The default remains Git apply.
[Measurements by file size](qa/native_edit/qualification.md)

## Contemplated workspace extensions

The CLI consumer of this delivery uses reading. Targeted edits, search, and
approved commands already exist in `nimagent/tools/work_tools`. To create a file
in a classic workspace, the host may register the builtin
`workspaceWriteTool(ws)` with its root and overwrite policy. A mandate that also
requires a proof of absence or an expected revision needs a dedicated primitive.

| Future extension | Public contract to provide |
| --- | --- |
| Create, delete, move, and rename under mandate | The host explicitly authorizes source and destination paths. Dispatch revalidates the source revision, destination absence or revision, and the mandate just before the effect. The receipt keeps both paths, the revisions, and the outcome. An interruption with unknown outcome requires reconciliation. |
| Opt-in dynamic shell | The model supplies the command; the host supplies the acceptance policy, working root, environment, timeout, output limits, and isolated executor. Use the same dispatch and the same effect receipts. Launch, observed end, and truncated outputs are distinct states. |
| Preapproved commands | `workCommand` continues to accept a command identifier whose arguments and program are fixed by the host. |

The current POSIX runner has process groups, a filtered environment, descriptor
limits, and a timeout. These measures and workspace path validation leave the
process its system rights on other files and the network. A host giving the
model a free command must provide appropriate isolation, for example a container
process with restricted mounts and network. No free shell is registered by the
CLI profile.

### Optional native inspection shell

For a trusted Git checkout whose complete tracked tree is readable by the
agent, attach `inspectionShellModule(root)` alongside the ordinary workspace
and work modules. The standard SDK facade exports it; no additional package
or import is needed.

```nim
import nimagent

let agent = newAgent(config = applicationConfig(workspaceTools = false, modules = [
  projectSearchModule("./workspace"),
  projectEditModule("./workspace", @["src/main.py"], strategy = esDeclared),
  inspectionShellModule("./workspace")]))
```

This Linux-native tool permits only fixed-argument literal Git search and
tracked-file listing; it does not grant writes or arbitrary shell commands.
The existing work tools still provide revision-bound reads and edits.
The inspection grant covers the whole tracked tree; do not combine it with
a narrower read mandate. It is not a sandbox for untrusted repository
configuration. Use the explicitly confined shell facilities in
[confinement.md](confinement.md) for broader subprocess capabilities.
