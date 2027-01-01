# Expedition · a desktop and terminal agent for long assignments

[Français](expedition.fr.md) · [Single Nim source](../../examples/agents/expedition.nim) · [Reproducible test](../../tests/expedition_acceptance.py) · [SDK manual](sdk.md)

**Start the executable to open the window.** Put your source files in `project/` and your reference texts in `documents/`. Ask for a result in your own language. To work entirely in a terminal, start the same program with `--tui`. To use the terminal without leaving the window, click **Terminal**.

Expedition borrows the working style of Oh My Pi. One local agent can plan, look up evidence, ask two specialist agents for help, revise its approach, make authorized Git edits and show the records behind a result. It uses the SDK's own terminal, tool contracts and native window. It does not import Oh My Pi, load its extensions, start a fleet service or bundle model weights.

[First run](#first-run) · [Workspace](#workspace) · [Window](#window) · [Appearance](#appearance) · [Long missions](#long-missions) · [Examples](#examples) · [Terminal](#terminal) · [Composition](#composition) · [Evidence and recovery](#evidence-and-recovery) · [Checks](#checks)

<a id="first-run"></a>
## 1. First run

### If someone gave you a binary

1. Keep the executable outside the two source folders. Use a private account and a local disk. The agent stores readable conversation and tool records.
2. Install [Ollama](https://ollama.com/) or arrange access to a compatible service. The default is `http://localhost:11434`. If `OLLAMA_HOST` is set, check where it points **before sending anything**. A remote host can receive code, excerpts and history.
3. For the default setup, run `ollama pull llama3.2` once. This downloads model weights. Run `ollama list` to check the exact name. If the desktop service is stopped, start it or run `ollama serve` in another terminal. Use a model with reliable tool calling and enough memory for a 32,768-token window. A model that chats fluently may still fail to call tools.
4. Launch `expedition` on Linux or `Expedition.exe` on Windows. The program can display the window, settings and previous records without a running model. The first inference needs the service. Linux uses GTK 3 and a graphical session. Windows uses Win32. Start from an existing terminal if you need to see a launch error.
5. On first launch the two source folders are empty. In **Commandes**, select `progress` and click **Exécuter** to see their paths. Copy a small plain-text document into `documents/`. Reopen the agent for a clean first inventory.
6. In **Conversation**, enter one request, then click **Envoyer**. For example, “Find the approval date in the minutes. Quote the sentence and identify its file and line. If you cannot open the source, tell me.” Look for a read in **Traces** and verify the sentence yourself.

![A real GTK window showing a scripted document answer](../assets/expedition/chat.png)

The screenshots use the Linux application and a simulated Ollama endpoint. The document reads are real. The wording, token counters and dates in the exercise are illustrative.

### If you have the repository

Use this development revision. The published v0.5.1 predates this example. You need Nim 2.4 or newer, a C toolchain, Git for the editing exercise, and the runtime libraries for your platform. Use the standard SDK profile. The repository's `config.nims` enables TLS. No separate controller, browser, JavaScript runtime or `-d:withCli` is needed.

From the repository root on Linux, run these commands.

~~~sh
nim --version
mkdir -p build
nim c --path:src -d:release --opt:size -o:build/expedition examples/agents/expedition.nim
./build/expedition --help
./build/expedition
~~~

On Windows, use PowerShell in a Nim development environment.

~~~powershell
nim --version
New-Item -ItemType Directory -Force build | Out-Null
nim c --path:src -d:release --opt:size -o:build/Expedition.exe examples/agents/expedition.nim
.\build\Expedition.exe --help
.\build\Expedition.exe
~~~

Keep a console-capable executable on Windows so `--tui` can use standard input and output. A console window can accompany the native panel. For hosted HTTPS providers, install compatible OpenSSL runtime libraries. See [provider setup](../provider_setup.md) and [platform support](../reference/platforms.md).

<a id="workspace"></a>
## 2. Workspace and startup choices

The default base is `NimAgent/Expedition` under your user home directory. It does not depend on the directory you launched from. The launcher creates missing directories. Prefer a separate base for each client or trust boundary. Here is a populated example.

~~~text
Expedition/
├── project/                  authorized code and other project files
│   ├── .git/                 needed for editing
│   └── app.nim
├── documents/                read-only reference corpus
│   └── minutes.txt
└── state/
    └── main/                 one session, one writer
        ├── records.jsonl     ordered SDK records
        ├── artifacts/        evidence and bounded tool results
        └── index/            document state, created as needed
~~~

| Option | Effect | Example |
|---|---|---|
| No option | Open the window with the Terminal tab, session `main` and read-only sources | `./build/expedition` |
| `--tui` | Open the interactive terminal directly. Requires an actual terminal | `./build/expedition --tui` |
| `--home DIR` | Use this base, including all three subdirectories. Relative paths start at the current working directory | `--home "./review A"` |
| `--session ID` | Create or reopen the given session in that base. Use 1–100 ASCII letters, digits, hyphens or underscores | `--session release_7` |
| `--model NAME` | Initial Ollama model. Use the full local tag | `--model llama3.2:latest` |
| `--edit FILE` | Authorize changes to this project-relative Git file for the process. Repeat the flag to grant more files | `--edit src/app.nim --edit tests/app_test.nim` |
| `--nim-check FILE` | On Linux also allow a fixed `nim check FILE` on a `.nim` file already named by `--edit` | `--edit app.nim --nim-check app.nim` |
| `--help` | Print syntax and stop before creating directories or a session | `./build/expedition --help` |

Use separate arguments, quote spaces and use `/` inside project-relative file names on both systems. Do not prefix filenames with `project/` or `./`. Absolute edit paths, hidden components, parent traversal and missing files are refused. Keep the base, its children and the session directory free of symlinks. Use ordinary directories under your control. Read grants cover the authorized source trees independently of the shorter write list. Keep keys, backups, logs and unrelated files outside both trees.

**Working on an existing repository.** Place a dedicated checkout at `DIR/project`. To avoid touching a working copy, clone it before starting the agent, for example `git clone --no-local /path/to/repository "$HOME/review-A/project"`. Then use `--home "$HOME/review-A"`. Uncommitted changes in the original checkout will not be in the clone. If a folder already contains a checkout, do not clone on top of it. Use a different base for a different repository. Two session IDs separate history but still see the same sources.

<a id="window"></a>
## 3. Window, from left to right

The current native labels are in French. The following table maps them to tasks.

| Control | How to use it |
|---|---|
| **Conversation** | Type a normal request. **Envoyer** submits it. **Arrêter** requests cancellation. **Activité** shows recent journal metadata. The view retains 40 blocks and shortens long output. |
| **Niveau de détail**, **Appliquer** | Select the setting on the left, its value on the right, then apply. Set the detail level to `detailed` or `expert` to expose more controls. This changes what is displayed. The tool grants stay fixed. |
| Provider and model row | Pick the adapter, type its exact model ID and click **Changer de modèle** between turns. Verify the header. Check credentials before sending. |
| **Télémétrie** | Compare the current session and the latest run. Inspect calls, timing, summaries, denied tools, pending actions, model history, token coverage and estimated cost. |
| **Contexte** | Inspect the latest input selection. Check the budget, reserved output, tools, recent turns, omitted items, source fragments, skills and summary. |
| **Traces** | Page through the recorded events, five per page. This build allows full detail. Keep this view private. |
| **Commandes** | Choose `progress`, `mission` or `advance`. For `mission` enter the objective in the value field. Click **Exécuter**. Read the result in this tab. The same goal appears in the terminal. |
| **Session** | Select trusted Markdown skills, save a copy or load it. For supported active hosted providers, enter the key only in the masked field. |
| **Terminal** | Use the SDK terminal in the window. Type `/help` or `/menu`. **Compléter** offers command completion. `/quit` returns to Conversation. |

**One owner at a time.** Both views share the same session, active provider, grants, tool pauses and remaining budget. Wait for one operation to finish before starting another. You can inspect telemetry, context and traces during ordinary execution. Close the window before launching the standalone terminal with the same session. Open a different session for an independent conversation. Never edit the same checkout concurrently.

![The embedded terminal continuing the conversation](../assets/expedition/terminal.png)

<a id="appearance"></a>
### Choose the appearance and explore settings

The header selector changes the window and its embedded terminal between turns. **Dune** is the default. The seven icons show a speech bubble, a pulse, layers, a page, sliders, a folder and a terminal prompt. Every icon has a text label and the active tab is underlined.

| Theme | Visual cues in the window | Terminal command |
|---|---|---|
| Dune | Dark blue-gray, sand text, gold actions and indigo selection | `/theme dune` |
| [Indigo](../assets/expedition/indigo.png) | Indigo canvas, sharper corners, lilac and cyan highlights | `/theme indigo` |
| [Papier](../assets/expedition/paper.png) | Ivory canvas, dark ink and rounded buttons | `/theme papier` |

Use `/theme` to see your current choice. The preference is local to this running instance. Set `NIMAGENT_THEME=indigo` before launching to start in Indigo each time. On Linux, try `NIMAGENT_THEME=indigo ./expedition --tui`. In PowerShell, run `$env:NIMAGENT_THEME = "indigo"` followed by `.\Expedition.exe --tui`. Accepted names are `dune`, `indigo` and `papier`. A standalone terminal keeps its own font and background. Pair Papier with a light background. `NO_COLOR` turns off ANSI colors.

![The Linux terminal palette with the step limit selected](../assets/expedition/palette.png)

**Exercise without inference**. Switch from simple to detailed controls.

1. Enter `/palette` in the standalone terminal and type `level`. Matching settings appear as you type. The bottom row counts the matches. The line above it shows the selected setting’s current value.
2. Use **↑** or **↓** and press **Enter** to open a setting. At the value prompt, type `2` or `detailed` and press **Enter**. Leave the value empty to cancel.
3. Press **Ctrl+U** to clear the filter. Look for the additional settings, then press **Esc** to return. Check `/settings`. The equivalent direct command is `/level detailed`.
4. In the window, in small terminals or without colors, try `/palette level`. Type `1` for the match, then `2` for detailed controls. Use `*` to see all rows and `0` to exit. `/menu` always opens this numbered editor.

To find commands, try `/` or `/commands pro`. Inside **Terminal**, select **Compléter** with an empty field or a prefix such as `/th`. A single match fills the field. For multiple matches choose a row, then **Insérer**. Review the text and add arguments before you submit it. Only authorized commands are offered. The settings picker never requests an API key.

<a id="long-missions"></a>
## 4. Long missions

A **session** holds history, goals, evidence and budgets. A **goal** stores an objective that survives a restart. A **run** is one bounded attempt. A **plan** is a model response that guides execution inside a run. Use a simple chat request for a short job. Use a goal when you need an identifiable objective, observations and a record of what happened.

### Start, inspect, advance

1. Decide what will count as success, what the agent may touch, what must be cited and when to stop. If you need to approve the plan before any changes, **start in read-only mode** and ask only for a proposed plan. The default planning phase proceeds directly to execution.
2. Open **Commandes**, select `mission` and enter the objective without a slash. Execute once. This registers a goal without asking the model. A new goal becomes active. Previous goals are still listed.
3. Choose `progress`. Check the folders, Git grants, objective, identifier, phase and, when available, the latest run reference and resume condition.
4. Choose `advance`. This requests one advancement of the active goal. It can involve many tool and model calls. Inspect the returned phase, attainment, answer and traces. The same shortcut works after restarting the program with the same base and session.
5. Check every consequential claim. Before another advancement, check unresolved actions, remaining budget and the goal's current phase. A terminal result can be returned from storage without a new inference.

![Result of the advance command, with the goal phase and run ID](../assets/expedition/mission.png)

The equivalent terminal workflow is below. Enter each line separately and wait for the next prompt.

~~~text
/mission Compare the release notes with the implementation. Cite discrepancies and propose checks. Do not edit.
/progress
/advance
/activity
/goal list
~~~

For an older goal, use `/goal show ID` and `/goal advance ID` with the exact ID returned by `/goal list`. `/goal start TEXT` registers an objective. `/goal cancel ID` cancels it, without undoing previous effects. `/goal inform ID TEXT` supplies a human intervention only after a safe operator pause with `operator_intervention_required`. It cannot settle an unknown write or override a policy refusal.

| What you see | Next decision |
|---|---|
| `final_answer_received` or `completed_unverified` | The model answered. Compare citations, diff and tests with your acceptance criteria. Repeating `advance` on this completed goal returns its status. Create a follow-up goal for new work. |
| `progress_observed` | Inspect the observation and next action. Advance again only if more work is justified. |
| `suspended` | Read the condition. Resolve missing information, a loop, an exhausted allowance or a safety issue before proceeding. |
| `reconcile_interrupted_run` or an indeterminate action | Stop. Inspect actual files, receipts and artifacts. Keep the original state. Use the SDK's supported host reconciliation procedures before continuing. |
| `failed` or `cancelled` | Review the failure or cancellation. Register a revised objective when ready. |
| `verified_success` | This requires a verifier with evidence. Expedition provides no general verifier for arbitrary objectives. A successful tool or a persuasive response is insufficient. |

**For a multi-day assignment**, split the work into deliverables. For each, save a handoff containing the objective, accepted findings, source revisions, changed files, exact checks, uncertainties, blockers and next action. Ask the agent to produce that handoff before the budget runs low. Keep a reviewed copy outside the session. A new session starts with fresh context and needs its own brief. There is no background daemon, automatic restart or promise of unattended completion.

<a id="examples"></a>
## 5. Three exercises

### A. Review two documents

Create a new base or choose one with no sensitive files. Put these two UTF-8 files in `documents/` using any text editor.

| File | Text |
|---|---|
| `draft.txt` | The Orchard team proposed 12 April. Approval remained pending. |
| `minutes.txt` | Orchard approval was signed on 16 April. The launch date remains open. |

Use this request in Conversation or as the objective of a mission.

> Establish the Orchard timeline. Have sourceReview check what was signed. Read both originals yourself. Give a table of proposal, approval and launch, including a short quotation, filename, line and revision for each supported claim. Leave unsupported dates unknown.

Check that “12 April” is a proposal, “16 April” is approval, and no launch date is asserted. Inspect the relevant tool outputs. A proposed citation without a matching passage is a gap. For a scanned PDF, first provide a checked UTF-8 transcription. Keep the original and a page mapping for your own verification.

### B. Inspect code, then allow one change

The following Linux exercise creates a new, disposable checkout with local Git identity for one commit. No remote is configured. Run all commands in the same shell from the SDK repository.

~~~sh
LAB="$(mktemp -d)"
mkdir -p "$LAB/project"
printf 'proc backlog(): int = 3\necho backlog()\n' > "$LAB/project/app.nim"
git -C "$LAB/project" init -q
git -C "$LAB/project" add app.nim
git -C "$LAB/project" -c user.name=Example -c user.email=example@example.org commit -qm baseline
./build/expedition --home "$LAB" --session review
~~~

Ask “Find the function that returns the backlog. Ask codeReview about its callers. Show a minimal change to return 4 and tell me how to verify it. Make no changes.” Close the app and confirm that `git -C "$LAB/project" diff` is empty.

To authorize only the edit, run the following command and ask the agent to make the change.

~~~sh
./build/expedition --tui --home "$LAB" --session patch --edit app.nim
~~~

> Use workRead on app.nim. Change only the return value of backlog from 3 to 4. Use the current revision, then reread the file. Report the exact difference and what remains untested.

Close with `/quit`. Review `git -C "$LAB/project" diff -- app.nim` and `git -C "$LAB/project" diff --check`. Expect a single change from `3` to `4`. Only the operator decides whether to accept and commit it.

**Optional Linux check.** In an isolated environment, if you trust the checkout and candidate code, add `--nim-check app.nim` to the editing launch command. Ask for the `nimCheck` result, exit status and diagnostics. The model can select that fixed command multiple times within its budget. Its default timeout is 30 seconds. `nim check` analyzes Nim code and can execute compile-time code, macros and configuration. It does not prove program behavior. The SDK's sanitized process environment is not a network sandbox. Grant this option only where executing the candidate code is acceptable. For other languages or full test suites, run the appropriate checks independently.

### C. Cross-check implementation and policy over several runs

1. Give the agent a clean checkout and a reference corpus. Start a fresh read-only session.
2. Register a mission to list each requirement with its primary source, line and revision. Ask `sourceReview` to flag contradictory wording. Require an “unknown” category.
3. Start a second mission in the same session to map each requirement to functions and tests. Ask `codeReview` to look for one counterexample. Request a matrix with exact paths and uncovered cases.
4. Validate the matrix. Reopen with explicit edit grants for the few files you approve. Request the smallest change and a handoff. Require separate lists for checks actually run and checks still suggested.
5. Inspect the diff, run independent tests and compare the result against the original requirements. Close the editing process. Reopen read-only for a final review. When you need independence from earlier model answers, use a fresh session and supply just the reviewed evidence.

<a id="terminal"></a>
## 6. Terminal reference

These commands work in **Terminal** and in `--tui`. In **Conversation**, enter natural language. The separate **Commandes** tab takes command names without the slash. The shell's own prompt is only for launch commands.

| Command | Meaning |
|---|---|
| `/theme`, `/theme papier` | Show or change the current interface theme. |
| `/palette`, `/palette level` | Find a visible setting by name or ID. |
| `/help`, `/`, `/menu` | Show available commands, find a command or edit settings interactively. Enter `0` to leave the menu. |
| `/settings`, `/activity` | Show the current configuration or up to 12 recent execution events. |
| `/level simple`, `/level detailed`, `/level expert` | Start with the main controls, reveal history and tool switches, then inspect full limits. |
| `/strategy plan` | Make a numbered plan without tool calls, then act with tools. Default. A truncated plan stops before execution. |
| `/strategy react` | Let the model alternate actions and observations without the separate planning request. The interactive TUI can use progressive responses. |
| `/strategy direct` | Request a direct answer. Use it for rewriting supplied text, never as evidence of a fresh file inspection. |
| `/steps 16` | Set a per-run ceiling from 1 to 48. Leave room for synthesis. |
| `/recent 6` | Prefer 1–12 recent turns in the model input. The durable history stays on disk. |
| `/repeats 3` | Set the independent identical-read guard to 2–4 turns. Metacognition can intervene earlier. |
| `/tool-codereview false`, `/tool-sourcereview false` | Pause either child. Use `true` to resume. These affect future dispatch and do not cancel a running child. |
| `/tool-workedit false`, `/tool-workcommand false` | Pause an existing edit or process grant. Each is available only if declared at startup. |
| `/model MODEL`, `/provider KIND MODEL` | Change a model or switch adapter and model between turns. Use `/model -- MODEL` if a prefix would otherwise be interpreted as a provider. |
| `/mission TEXT`, `/progress`, `/advance` | Register a durable objective, inspect it and advance it once. `/goal list` exposes the full SDK records. |
| `/queue`, `/interrupt TEXT` | Inspect pending input or request a stop with a new instruction when supported by the active terminal. Use `/goal advance ID` for the TUI's dedicated goal-interruption flow. Wait for the return status. |
| `/clear`, `/quit` | Clear the screen or leave the terminal. Clearing the screen leaves the session and journal intact. |

A quiet configuration for an initial review is `/level detailed`, then `/steps 8`, `/tool-codereview false` and `/tool-sourcereview false`. Check `/settings`. Afterward you can restore `/steps 48` and enable the desired reviewers. Inspect the effective settings on every restart. Startup options belong to the launcher. Session history, goal records and spent allocations are durable.

<a id="composition"></a>
## 7. How the agent is composed

[Open the source alongside this section](../../examples/agents/expedition.nim). All application-specific choices live in this example. The SDK still constructs an ordinary `Agent`.

### From process to session

1. `options` interprets the launch arguments. `prepare` prepares separate folders and checks requested file names. Neither step invokes a model.
2. `openAgent` creates a fresh list of host modules. `persistentMemory` opens a file backend with the SDK's default `sspFsync` synchronization policy. The document module gets a distinct index inside the current session. A loaded copy gets its own index location.
3. `missionControls` projects the existing goal board into three local commands with `declareQuery`, `declareControl[string]` and `declareCommand`. The two operations that change a goal go through `goalCommand`. This preserves goal checks, cancellation states, run IDs and journal ownership.
4. `lifecycle` supplies finite limits. `planning(planFirst)` selects the initial strategy. `cognitionModule(amExecutive)` adds observation review, metacognition, adaptive posture, bounded computation and finalization. `safeguards` controls effect dispatch.
5. `project`, `documents` and two `subagentModule` declarations supply the read tools and reviewers. Only a nonempty edit list adds `editing`. `switchableTools` exposes only the controls that actually apply.
6. In graphical mode `gui(...)` includes the SDK's embedded terminal. In terminal mode `tui(stream = false)` is the only selected entry point. The launcher calls `agent.start()` in both cases. There is no second agent behind the window.
7. `newAgent` receives one initial `newOllamaProvider`. `setSystemPrompt` adds working instructions to the SDK's general prompt and tells the model about edit scope. Text instructions guide the model. The registry, grants and dispatch enforce the actual limits.
8. The GUI tracks prices at attachment. The standalone terminal reads the local price book at startup and installs the same price tracking. A `finally` block closes storage. Loading a saved copy constructs a fresh agent with the current launch policy.

### What the tools can see

| Tool | Purpose and limits |
|---|---|
| `scopeDiscover`, `scopeReadFile` | Discover and read within the project grant. Use paths and references returned by tools. |
| `searchDiscovery` | Parent-only inventory, paths, glob, regex, symbols and literal content. Example input `{"mode":"glob","query":"*"}`. Check preparation, coverage and truncation. |
| `searchRelevantPassages` | Find routines in the project. This composition uses the local retriever and no external embedding service. A lexical query can be `{"mode":"lexical","query":"backlog"}`. |
| `searchDocuments` | Find up to eight current document locators by meaningful words. Use `{"query":"Orchard"}`. `corpusComplete` and the hit list describe the search coverage. |
| `read_context_fragment` | Use a real `fragmentId`, revision and starting line from a document or passage hit. For a discovery hit follow its `readRef` and range. Page further when needed. Never invent references. |
| `cognitiveCompute` | Run a bounded structured cognitive method when the current decision permits it. It cannot run arbitrary code. It can be omitted from the effective schema. |
| `codeReview`, `sourceReview` | Delegate one focused question per call. Check the returned status, control state, reply and truncation flag before using it. |
| `workRead`, `workSearch` | Available in edit mode. Read tracked text with revision and line anchors or search tracked text literally. Check the list of examined paths. |
| `workEdit` | Only with `--edit`. Choose `exact`, `patch` or `hashline` for each operation. Supply the complete current file SHA-256 from `workRead` or a valid search result. |
| `workCommand` | Only with `--nim-check`. The only approved call is `{"commandId":"nimCheck"}`. Program, arguments, working directory and timeout are fixed by the host. |

The SDK can also expose internal artifact navigation. The **registered** list in `/level expert` and the **presented** list under **Contexte** may differ. The current strategy, cognitive phase and tool pauses determine what the model can request. An omitted tool should never be interpreted as implicit permission to use another one.

### Catalogues and context selection

Both source families use `CatalogueRanking(mode: crmProgressive)`. A catalogue is a bounded set of entries that points to evidence. Search hits, previous reads, the current objective and the available budget influence which entries are useful. A catalogue label alone cannot establish what a file says. Read the actual range, check the exact revision and revisit it if the file changed. An incomplete index or zero matches cannot establish absence.

The standard documentary module accepts up to 256 files with a default example limit of 1,048,576 bytes per source. It reads UTF-8 text and separates paragraphs at blank lines. It provides no automatic PDF conversion, OCR or web browsing. With `automaticRetrieval = false` the agent explicitly searches the corpus and pages the results. Catalogue metadata, user messages and previous tool output can still reach the provider. This setting does not isolate documents from the model.

![Latest input manifest with both progressive catalogues](../assets/expedition/context.png)

In the example, 32,768 tokens minus 2,048 reserved for output leave 30,720 for input. The fixed block already includes tool schemas. Do not add them a second time. The manifest estimates the selected input. Telemetry counts what the provider reports afterward. Long histories can be summarized or partly omitted. A durable session does not guarantee that every previous sentence is visible to the next inference.

### Working with the two reviewers

| Child | Best question | Local tools |
|---|---|---|
| `codeReview` | Which routine uses this value, and what boundary case is missing? | `searchRelevantPassages` and `read_context_fragment` |
| `sourceReview` | Does this quotation support the asserted date, or only a proposal? | `searchDocuments` and `read_context_fragment` |

A reviewer inherits the active provider when called. Its session, question and registry are separate. It receives no automatic copy of the parent conversation. Give a narrow question, the relevant names and any verified references. The shared fragment reader can resolve authorized references from both source families. The specializations guide search and do not provide confidentiality boundaries. Use separate bases and processes for confidential projects.

Each assignment uses a new `requestId` of 1–64 letters, digits, hyphens or underscores and a UTF-8 question up to 4,096 bytes. The SDK reserves **four inferences, four POSTs and three child read calls** per assignment. There is a 120-second default timeout, an 8,192-token child context with 1,024 reserved for output, and a 2,048-byte returned excerpt. An interrupted or truncated answer may be incomplete. A request to stop is distinct from confirmed termination. Children cannot edit, run commands, change provider settings or delegate recursively. Choose assignments deliberately. Unused reservations are not refunded.

### Limits and metacognition

| Scope | Initial limit | What to watch |
|---|---|---|
| Run | 48 execution steps | Planning, retries and delegated work can consume additional inference allowances. |
| Session | 240 inference sends, 360 HTTP POSTs, 160 shared tool calls | Both reviewers spend from the same pools. The parent call and the child's reservation both count. Reopening does not replenish allocations. |
| Working context | 12 preferred recent turns | The available budget can exclude even recent material. |
| Identical read turns | 4 | An independent metacognitive guard can react earlier. |

`amExecutive` observes what happened after dispatch. When the same read-only observation recurs, it can suggest exploration on the second occurrence and suspend with `cognitive_stagnation` on the third. Invalid requests can trigger critique and then suspension. Authority denial, an unknown effect and budget exhaustion require attention. These are control decisions with journal receipts. They do not prove that the model's answer is true.

### What an edit authorizes

A write grant applies for the life of this process, without per-edit confirmation. The Git tools expect a real, dedicated worktree with a valid HEAD and tracked regular UTF-8 files in mode `100644`. Keep ignored, unrelated and untracked output out of the checkout. The read grant remains broader than the write grant. There are no tools for arbitrary shell commands, deleting files, making commits or pushing changes.

For an exact edit, read the current file, provide its full revision and choose a unique old string. For a patch, follow the patch schema. For a hashline operation, use anchors from that same revision. If another writer changed the bytes, a stale revision is refused. Re-read and reconsider the change. On success, check the edit receipt, reread the result, inspect the diff and independently test the behavior. A verified file effect proves a file change. It says nothing about whether the implementation meets the requirement.

Normally `safeguards()` requires durable, probe-verifiable effects. An external process has no such probe. With explicit `--nim-check` only, the example keeps durable effect recording, allows the one fixed opaque command and rejects any other opaque tool at construction. Git edits still carry their revision and probe contracts. With no authorized command the launcher removes `workCommand`. A crash during a command can require manual reconciliation. Never repeat an uncertain command automatically.

### Adaptation points for developers

| To change | Edit in `openAgent` | Retest |
|---|---|---|
| Initial strategy | Use `planning(actWithTools)` or lock the allowed set with `planning(planFirst, {planFirst})` | Confirm the menu reflects the allowed set. |
| Memory and effort | Adjust `recentTurns`, `lifecycle` and `ToolBudget` together | Try an exhausted session and a new session. Keep all delegation ceilings positive. |
| Smaller review policy | Replace `cognitionModule(amExecutive)` with `reflection()` | Check repeated reads and the reduced tool list. Keep one cognition owner. |
| Remove a child | Remove its declaration, its switch and matching guidance | Ensure a paused or absent tool cannot be called. |
| Automatic documentary suggestions | Change `automaticRetrieval` to `true` | The explicit `searchDocuments` contract changes. Update `sourceReview`, the instructions and the test together. |
| Smaller local interface | Remove optional key, skill or full-trace display options in `gui` | Test the settings and saved-session path again. Runtime switches do not shrink a compiled executable. |

Keep provider selection and resource grants explicit. Do not add an unrestricted shell to solve a verification problem. Review the [work-tool contract](../work_tools.md), [delegation contract](../contracts/delegation.md) and [context selection](../context_selection.md) before extending this example.

<a id="evidence-and-recovery"></a>
## 8. Providers, telemetry, secrets and recovery

### Models and prices

The standard build offers `ollama`, `openai`, `anthropic`, `gemini`, `allmodels`, `lmstudio` and `llamacpp`. Each requires a suitable service and model. To switch, finish the turn, inspect the current sources, then use the provider row or `/provider KIND MODEL`. In the GUI, **Session** offers a masked key field for eligible providers. In a standalone terminal use the provider's [documented environment configuration](../provider_setup.md) before startup. Never send a credential as a prompt, a mission, a filename, a command argument or a skill. The masked field applies the key in memory. It is not a permanent key vault.

Changing providers can send existing context to the new service. Use a new private base when changing trust domains. The initial Ollama configuration requests 32,768 tokens for native non-streaming calls. A newly selected adapter or a streaming route can have a different effective limit. Verify server configuration, particularly if a long prompt seems truncated.

![Two runs and six simulated inference receipts](../assets/expedition/telemetry.png)

The initial model, attempted and applied changes and relevant reopen events are recorded via `model.selection.v1`. A prepared change alone does not establish a successful switch. Per-inference receipts identify the model used at that point. AllModels pricing additionally requires the actual serving provider. A missing rate, missing counters or an unidentified route leaves the cost unknown. Ollama has no universal public price. A dash indicates missing data. Compare the number of priced calls with the total before using a subtotal. Text estimates exclude unrelated fees, discounts and unsupported billing categories.

The bundled price table works offline. To refresh the local cache, run `python3 scripts/update_model_prices.py` from the repository. Add `--watch-hours 24` to keep a separate daily updater running. On Windows use `py -3`. This optional program fetches public prices. The panel checks the cache roughly once a minute while idle. Standalone terminal mode loads it at startup. Existing priced receipts keep their recorded price.

### Skills, save, load and replay

1. To attach instructions, choose **Session → Dossier de skills**. Select a trusted directory of Markdown files without symlinks. Keep it small, under 2 MiB. Verify the selected names and later check **Contexte**. Store evidence in `documents/` instead of treating third-party documents as trusted instructions.
2. For ordinary continuation, close cleanly and reopen the same `--home` and `--session`. Confirm `/progress`, `/settings` and the latest journal entries. With no `--edit` flag the new process has no edit tools.
3. For a branch of the conversation, choose **Session → Sauvegarder** and select an existing private destination **outside both source trees**. The SDK copies records and artifacts into a new `session-…` folder and writes `COMPLETE` last. The interactive copy is bounded to 50,000 records and 64 MiB of artifacts. It does not back up source trees. Preserve the relevant Git commit, local diff and document versions separately.
4. In **Charger**, select a complete, trusted copy. It opens for writing under the current launcher's source grants. It can diverge from the original session. Keep an untouched backup if you need an archive. Never load a third-party copy into an editing session. Recheck model, credentials, permissions and sources.
5. Reviewing a trace, reconstructing the journal and resuming a conversation are distinct operations. Inspection never deliberately reissues a tool call. Use SDK replay facilities for the relevant trace format. A storage `records.jsonl` is a mixed record stream. Do not feed it blindly to a mission trace reader. An explicit new advance or prompt can perform new operations.

The journal may include text, arguments, outputs, file paths and evidence. Full trace display is enabled. Protect the base and copies with local permissions and appropriate disk encryption. No remote telemetry listener is launched. If a session is locked, find the active writer before doing anything else. Do not delete the lock or edit the JSONL file to force recovery.

<a id="checks"></a>
## 9. Troubleshooting and verification

| Symptom | Check or action |
|---|---|
| No window | Start from a terminal. On Linux check GTK 3 and the graphical session. For an interactive shell use `--tui`. |
| “Interactive CLI requires a terminal” | Launch from a real terminal or a PTY. Piped stdin is not an interactive terminal. |
| Connection refused or model missing | Check `OLLAMA_HOST`, `ollama list`, the exact tag and whether the service is running. |
| Chat works, files remain unread | Check `/progress`, `/strategy plan`, the tool-capable model, active pauses, source format and **Contexte**. Request a concrete search followed by a read. |
| Empty or stale search | Check coverage and exact case, vary a distinctive query, get a current reference and read again. |
| Edit blocked | Check `--edit`, the real Git root, tracked mode, HEAD and current revision. Inspect the worktree without discarding changes. |
| `nimCheck` missing or failed | It requires explicit Linux opt-in, a matching editable file and a working Nim compiler on PATH. Read stderr and the exit status. |
| Goal seems finished too soon | A final answer can close an unverified goal. Check the acceptance criteria and start a focused follow-up for missing evidence. |
| Too many repeated reads | Ask a narrower question, supply new evidence or change the search strategy. Inspect the refusal before spending more budget. |
| Missing cost | Inspect counters, model identity, actual serving route and price coverage. Unknown does not mean free. |

### Reproduce the acceptance test

With the Linux binary above, Python 3, Git, Nim and a PTY-capable environment, run the following command from the repository.

~~~sh
python3 tests/expedition_acceptance.py ./build/expedition
~~~

The test launches the compiled program in a pseudo-terminal, serves deterministic Ollama responses on loopback and uses a disposable Git repository. It checks invalid arguments, persisted goals across restarts, actual planning requests, two independent reviewer tool sets, document pagination, code retrieval, the Git diff, an actual `nim check`, reopening without write permissions, repeated-read suspension, a paused reviewer, stale-revision refusal and protection of a tracked file outside the edit list. A longer run chains 18 searches and 18 distinct reads in 38 simulated inference requests including planning and synthesis. It then verifies that reopening the completed goal sends no further request. No cloud key or model download is required for this test.

For a graphical smoke test, open the window, run exercise A, ask a follow-up in **Terminal**, return with `/quit` and inspect **Télémétrie**, **Contexte** and **Traces**. Try `mission`, `progress` and `advance` under **Commandes**. Test a real model separately on non-sensitive examples. Check its citations and diff against the source before trusting it with longer work. The reproducible test verifies integration and guardrails. Model quality, real billing and unattended reliability require separate evaluation.
