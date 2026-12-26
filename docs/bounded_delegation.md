# Delegate a bounded read or analysis mission

Use `import nimagent` and the optional `import nimagent/delegation`.
The common first-agent import does not load this extension. There is no additional
Nim package, process service, MCP server or vector database dependency.

## Let a host consult a subagent

```nim
let controller = newDelegator(parent, maxToolCalls = 6)
let evidence = store.contextRequest("", 3072, 256, allowedScopes = @["project:notes"])
let reader = controller.newSubagent("consultNotes", evidence, replyBytes = 512)
reader.installTool("Answer a focused question about the project notes.")
```

The ordinary ReAct host can now call `consultNotes` with a unique `requestId` and a
`question`. A headless Nim caller can instead use `await reader.ask("retention-1",
"How long are backups kept?")`. An empty lexical query uses the assignment question
to select evidence within the configured scopes.

The default constructor uses the current parent provider at assignment time and reserves
one inference and one POST. To choose another model on that provider, pass
`model = "model-id"` to the constructor. The adapter must support `copyWithModel`.
To choose another endpoint, pass a configured `provider = secondary`. The parent
keeps its own selection. The standard child has zero tools. The overload taking
an ordinary `DelegationChildSpec` supports explicit local read tools, their limits,
and fixed host guidance in `spec.prompt`.

The caller receives the child status, stop state, code, UTF-8 reply prefix,
original byte count and truncation flag. `replyBytes` bounds the text within
the tool's JSON envelope. The host tool accepts up to 4096 UTF-8 bytes per
question. The child sees the supplied question, scoped evidence and its own
history. The parent model receives the compact reply. Each assignment gets
a fresh child session. To inspect the full result, trusted host code uses
`reader.resume("retention-1").snapshot()`. With file-backed sessions this
also works after reopening the host. Reusing the request ID to start work
again is rejected before a second model call.

For an asynchronous host use `reader.start(id, question)`. It returns the
ordinary handle for observation, cancellation and confirmed drain. A parent
cancellation also reaches the child. For model-initiated assignments the
ordinary tool dispatch writes the receipt. Direct API callers choose where
to use the return value. The module works without a CLI.

## Launch a bounded batch

The [short runnable fixture](../examples/example_bounded_delegation.nim) projects
two separate document scopes into two independent child sessions. The usual shape
with a configured budget-aware provider is:

```nim
let parent = newAgent(provider = provider, config = AgentConfig(
  maxProviderSends: 8, maxProviderPosts: 8))
let delegator = newDelegator(parent, maxToolCalls = 4)
let handle = delegator.startDelegation("verify-retention", [
  DelegationChildSpec(id: "verify", prompt: "Check RETENTION_DAYS", provider: provider,
    context: store.contextRequest("RETENTION_DAYS", 2048, 128,
      allowedScopes = @["project:example"]),
    maxInferences: 2, maxPosts: 2, maxToolCalls: 0)])
let result = waitFor handle.awaitStopped()
doAssert result.status == rsCompleted
```

For read tools, register the tool in the parent, then name it in `toolNames` and
allocate a positive `maxToolCalls`. Only explicitly local read-only tools are
accepted. The child retains the parent mandate and any narrower `toolCheck`; no
write workspace is shared. Parent technical validation and confirmation apply;
`secCognitif` tools are refused in this version rather than substituting another
approval model. Never label a mutating host callback as read-only.

All three parent ceilings must be finite. Whole child inference/POST/tool quotas
are reserved before launch and never refunded. Continuing to run the parent uses
the same ceiling; a child's unused allocation is not free parent allowance.
These are operation-count ceilings, not an exact token or monetary budget.
Custom providers must honour `GenerationOptions.sendRegistry`, as the existing
first-party adapters do. The example provider is a fixture, not a real model call.

To bound how long the caller waits:

```nim
let observed = waitFor handle.awaitDelegation(timeoutMs = 100)
if observed.status == rsSuspended:
  handle.requestCancellation() # request, not a claim that an effect stopped
let ended = waitFor handle.awaitStopped() # confirms after actual Futures drain
```

A child's own `timeoutMs` also requests cancellation. New tool/inference starts
are refused after the request. Already running host reads/providers are allowed
to drain; arbitrary callbacks that ignore deadlines cannot be force-killed safely
inside a shared process. The result control state makes this limitation explicit.
There are no implicit retries or nested children.

For durable resume, give the parent an existing `FileStorageBackend`. Child
sessions use independent storage/session locks under the same base directory.
After reopening the parent in another process, attach its original finite
ceilings, construct `newDelegator` again and call
`resumeDelegation("verify-retention").snapshot()`. This reads journal results only. Supply both bindings so the existing constructor
rehydrates the durable journal as well as the session:

```nim
let backend = newFileStorageBackend("/data/project", "parent")
let parent = newAgent(provider = provider, storage = backend,
  session = recoverSession(backend),
  config = AgentConfig(maxProviderSends: 8, maxProviderPosts: 8))
let controller = newDelegator(parent, maxToolCalls = 4)
let previous = controller.resumeDelegation("verify-retention").snapshot()
```

A completed child is not rerun; an interrupted child's unknown result/usage remains
indeterminate until the host reconciles it. Calling `startDelegation` again with
the same id is refused. Source-store persistence and evidence retention remain
under their existing contracts; delegation does not silently copy all sources.

`tests/test_bounded_delegation.nim` has six behavioural cases: concurrent children
with isolated contexts and cumulative parent ceilings; failed/partial results;
permission intersection and rejected writes; deadline request versus confirmed
drain (including an in-flight read); concurrent launches under one allowance;
and real process interruption/completed reopen without replay. Decisions are
simulated. Process exit, file persistence, read callbacks and budgets are real
local effects, not proof of reasoning quality with a model.

The [v1 contract](contracts/delegation.md) records exact guarantees and limits.

## Declare the subagent at host construction

The standard and CLI profiles expose delegation through the single
`import nimagent`; stripped/provider-only profiles can explicitly select
`-d:withDelegation`. This does not install any delegation tool by default.
Given a trusted, explicitly scoped `evidence` request and configured `provider`:

```nim
import nimagent

let reader = subagentModule(
  DelegationChildSpec(id: "consultNotes", context: evidence,
    maxInferences: 1, maxPosts: 1, maxSteps: 1, maxToolCalls: 0),
  "Answer a focused question about the project notes.",
  maxToolCalls = 6)
let agent = newAgent(provider = provider, config = AgentConfig(
  maxProviderSends: 8, maxProviderPosts: 8,
  control: some(ControlPolicy(modes: {cmEmbedded}, modules: @[reader]))))
```

The same module declaration can be reused for another host; each attachment
constructs a controller bound to that host's session. Finite shared inference,
POST and tool ceilings are mandatory. The child remains a bounded, single-level
delegation, not an unrestricted workspace editor.
