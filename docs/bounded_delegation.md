# Delegate a bounded read or analysis mission

Use `import nimagent` and the optional `import nimagent/delegation`.
The common first-agent import does not load this extension. There is no additional
Nim package, process service, MCP server or vector database dependency.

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
