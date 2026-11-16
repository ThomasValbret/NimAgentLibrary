## Read-only public recovery after the real campaign; no provider is constructed.
import std/[os, json]
import nimagent
let store = newFileStorageBackend(paramStr(1), "local-campaign")
let agent = newAgent(offline = true, storage = store, config = AgentConfig(enableTracing: false))
var tools = newJArray()
for message in agent.memory.messages:
  if message.role == Role.Tool: tools.add(%*{"name": message.toolName, "result": message.content})
echo $(%*{"session_id": agent.session.sessionId,
  "reserved_posts": agent.session.providerPosts.reservedCount,
  "post_ceiling": agent.config.maxProviderPosts,
  "reserved_inferences": agent.session.providerSends.reservedCount,
  "inference_ceiling": agent.config.maxProviderSends,
  "tool_actions": agent.journal.actions.len,
  "tool_results": tools,
  "known_prompt_tokens": agent.totalUsage.promptTokens,
  "known_completion_tokens": agent.totalUsage.completionTokens})
store.close()
