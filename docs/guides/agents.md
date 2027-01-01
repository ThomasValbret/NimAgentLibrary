# Agents, providers and configuration

[Start without a model](sdk.md) · [Tester sans modèle](sdk.fr.md)

## Construction choices

| API | Use |
|---|---|
| `newAgent` | Compatibility/convenience constructor; optional provider, tools, config, hooks, storage/session/journal |
| `buildAgent(name, AgentOptions(...))` | Explicit provider or offline mode; strict tool permission declarations by default |
| `newAgent(offline = true)` | Provider-free application |
| `attachContributor`, module-specific attachment APIs | Compose capabilities on an idle agent |

Do not introduce a constructor per role. `roleConfig` and role profiles configure the same runtime; they do not grant rights. Compile-time availability, instance selection and runtime controls are separate decisions. [Composition](../agent_composition.md) · [French](../agent_composition.fr.md) · [Compiled agents](../compiled_agents.md).

## Inference

Pick a local or hosted provider explicitly for new applications. The compatibility default is Ollama in a profile that includes it. OpenAI-compatible, Anthropic, Gemini, Ollama, LM Studio and llama.cpp adapters are selected through the compiled profile and configuration. Exact remote models, features and credentials depend on the provider. [Provider setup](../provider_setup.md).

Use `runSync` outside an event loop; `await agent.runResult(...)` in asynchronous code. Inspect `RunResult.status`, `code`, `runId`, `manifestId`, `checkpointId` and usage. `rsCompleted` denotes a final answer, not independent verification. See [execution guide](execution.md).

## Operator controls

Compile the CLI when needed or attach `nimagent/cli/interactive` explicitly. Controls, roles, settings and provider locks belong to the host. A model cannot expand its own permissions through a role change. See [compiled controls](../compiled_control.md), [runtime composition](../runtime_composition.md), [hooks](../runtime_hooks.md), [explicit execution](../explicit_execution.md) and [platform/profile reference](../reference/platforms.md).


[Interactive terminal (TUI)](tui.md) describes the optional richer terminal presentation and cooperative operator intervention.
