## Compiled only into a controller built with --relay.
import std/[asyncdispatch, json, os, strutils, options, monotimes, times]
import ../providers/base
import ../utils/http_compat
const
  nimagentRelayProviders {.strdefine.} = "openai,allmodels,anthropic,gemini,ollama,lmstudio,llamacpp"
  Families = nimagentRelayProviders.split(',')
  Native = "anthropic" in Families or "gemini" in Families
  Compatible = "openai" in Families or "allmodels" in Families or
    "lmstudio" in Families or "llamacpp" in Families
when Native: import ../providers/scoped_native
when Compatible: import ../providers/openai_compatible
when "ollama" in Families: import ../providers/ollama
import ../secrets/[broker, envelope, scoped_http]
import ../storage/posix_perms
import ../memory/session
import ../messages
import ./transport

type
  Profile = object
    name, family, model, keyName, path: string
    scope: SecretScope
    reference: SecretRef
    local: bool
    cap, context: int
  Relay = ref object
    profiles: seq[Profile]
    active, proposed: string
    deadline: MonoTime
    cipher: SecretCipher
    busy: bool
    listener: Listener

proc refuse() {.noreturn.} = raise newException(ValueError, "Relay refused")

proc master(): string =
  let key = getEnv("NIMAGENT_RELAY_MASTER_KEY")
  if key.len != 64 or not key.allCharsInSet(HexDigits): refuse()
  parseHexStr(key)

proc source(r: Relay, profile: Profile): SecretSource =
  r.cipher.envelopeSource(profile.reference, profile.scope, master, proc(): string =
    if symlinkExists(profile.path) or getFileSize(profile.path) > MaxEnvelopeBytes: refuse()
    readFile(profile.path))

proc binding(r: Relay, profile: Profile): ScopedSecretHttp =
  let auth = case profile.family
    of "anthropic": sakAnthropic
    of "gemini": sakGemini
    else: sakBearer
  newScopedSecretHttp(newSecretBroker(), profile.reference, profile.scope, 180, 1,
    r.source(profile), allowLoopbackHttp = profile.local, authKind = auth)

proc named(value: string): string =
  if value.len notin 1..48 or not value.allCharsInSet(IdentChars + {'-'}): refuse()
  value

proc profile(r: Relay, name: string): Profile =
  for p in r.profiles:
    if p.name == name: return p
  refuse()

proc describe(r: Relay): JsonNode =
  result = %*{"active": r.active, "busy": r.busy, "providers": []}
  for p in r.profiles:
    result["providers"].add(%*{"name": p.name, "family": p.family, "model": p.model, "keyName": p.keyName,
      "destination": p.scope.destination, "stored": fileExists(p.path) and not symlinkExists(p.path)})

proc manage(r: Relay, action: string, data: JsonNode): JsonNode =
  if action == "relay-info" and data.len == 0: return r.describe()
  if r.busy: refuse()
  if action == "relay-stop" and data.len == 0:
    r.active = ""
    r.proposed = ""
  else:
    let p = r.profile(data{"name"}.getStr)
    if action in ["relay-prepare", "relay-enable"] and data.len == 1:
      # Verify the envelope and binding before accepting any agent request.
      if p.keyName.len > 0:
        var value = r.source(p)()
        for i in 0..<value.len: value[i] = '\0'
      if action == "relay-prepare":
        # Permit a metadata check only. Keep the current generation route on rejection.
        r.proposed = p.name
        r.deadline = getMonoTime() + initDuration(seconds = 30)
      else:
        r.active = p.name
        r.proposed = ""
    elif action == "relay-store" and data.len == 2 and r.active.len == 0 and p.keyName.len > 0:
      var secret = data{"secret"}.getStr()
      data["secret"] = newJNull()
      defer:
        for i in 0..<secret.len: secret[i] = '\0'
      if secret.len notin 1..MaxSecretBytes or not secret.allCharsInSet(
          IdentChars + {'-', '.', '~', '+', '/', '='}): refuse()
      let sealed = r.cipher.sealSecret(p.reference, p.scope, master, secret)
      let tmp = p.path & "." & newProviderSendId("new")
      if symlinkExists(p.path) or symlinkExists(tmp) or fileExists(tmp): refuse()
      writeDurableFile(tmp, sealed, sspFsync)
      moveFile(tmp, p.path)
    else: refuse()
  r.describe()

proc inference(r: Relay, action: string, payload: JsonNode): Future[JsonNode] {.async.} =
  if r.busy: refuse()
  if action == "profile":
    let p = r.profile(payload{"name"}.getStr)
    if p.name != r.active and (p.name != r.proposed or getMonoTime() > r.deadline): refuse()
    return %*{"name": p.name, "family": p.family, "model": p.model,
      "maxTokens": p.cap, "contextTokens": p.context}
  if action != "generate" or r.active.len == 0: refuse()
  let p = r.profile(r.active)
  if payload.hasKey("profile") or payload.hasKey("family"):
    if payload{"profile"}.getStr != p.name or payload{"family"}.getStr != p.family: refuse()
  for key in payload.keys:
    if key notin ["profile", "family", "model", "messages", "tools", "schema", "schemaName", "forceJson", "maxTokens",
        "timeoutMs", "temperature", "topP", "stop", "completionLimit"]: refuse()
  if payload{"model"}.getStr != p.model or payload{"messages"} == nil or
      payload["messages"].kind != JArray or payload["messages"].len notin 1..1024: refuse()
  var messages: seq[Message]
  for m in payload["messages"]:
    if m.kind != JObject or m{"role"}.getStr notin ["User","Assistant","System","Tool"]: refuse()
    messages.add(messageFromJson(m))
  var opts = defaultGenerationOptions()
  opts.maxRetries = 0
  opts.hostSessionId = p.scope.sessionId
  let limit = payload.consoleInteger("maxTokens")
  let timeout = payload.consoleInteger("timeoutMs")
  if limit notin 1'i64..p.cap.int64 or timeout notin 1'i64..120000'i64: refuse()
  opts.maxTokens = some(limit.int)
  opts.timeoutMs = timeout.int
  for key in ["temperature", "topP"]:
    let value = payload{key}
    if value == nil or value.kind == JNull: continue
    if value.kind notin {JInt, JFloat}: refuse()
    let x = value.getFloat()
    if key == "temperature":
      if not (x >= 0 and x <= 2): refuse()
      opts.temperature = some(x)
    else:
      if not (x > 0 and x <= 1): refuse()
      opts.topP = some(x)
  if payload.hasKey("stop"):
    if payload["stop"].kind != JArray or payload["stop"].len > 16: refuse()
    for item in payload["stop"]:
      if item.kind != JString: refuse()
      opts.stop.add(item.getStr)
  if payload.hasKey("schema") and payload["schema"].kind != JNull:
    if payload["schema"].kind != JObject: refuse()
    opts.responseSchema = payload["schema"]
    opts.schemaName = payload{"schemaName"}.getStr()
  opts.useMaxCompletionTokens = payload{"completionLimit"}.getBool()
  var tools = payload{"tools"}
  if tools != nil and tools.kind == JNull: tools = nil
  if tools != nil and tools.kind != JArray: refuse()
  r.busy = true
  defer: r.busy = false
  let forceJson = payload{"forceJson"}.getBool()
  when Native:
    if p.family in ["anthropic", "gemini"]:
      let provider = if p.family == "anthropic": newScopedAnthropicProvider(r.binding(p), p.model, p.context)
                     else: newScopedGeminiProvider(r.binding(p), p.model, p.context)
      return messageToJson(await provider.generate(messages, tools, forceJson, opts))
  var body: JsonNode
  when "ollama" in Families:
    if p.family == "ollama":
      body = buildOllamaChatRequestBody(p.model, messages, tools, forceJson, numCtx = p.context, opts = opts)
  when Compatible:
    if body == nil:
      body = buildOpenAIRequestBody(p.model, messages, tools, forceJson, stream = false, opts = opts)
      if p.family == "allmodels": body["provider"] = allModelsRoutingJson(defaultAllModelsRouting())
  if body == nil: refuse()
  var response: JsonNode
  if p.keyName.len > 0:
    response = await r.binding(p).postScopedJson(p.scope.sessionId, p.scope.provider, "chat",
      p.scope.destination, $body, timeoutMs = opts.timeoutMs)
  else:
    # Explicit, literal loopback for local servers without authentication.
    let client = newHttpCompatClient(followRedirects = false)
    defer: client.close()
    let reply = await client.postWithRetry(p.scope.destination, $body, timeoutMs = opts.timeoutMs,
      maxRetries = 0, captureExchange = false)
    if not reply.is2xx or not shallowJson(reply.body): refuse()
    response = parseJson(reply.body)
  when "ollama" in Families:
    if p.family == "ollama": return messageToJson(parseOllamaChatResponse(response))
  when Compatible:
    var msg = parseOpenAIChatResponse(response)
    if p.family == "allmodels": msg.servedProvider = response{"provider"}.getStr
    return messageToJson(msg)
  else: refuse()

proc withRelay*(endpoint: ConsoleEndpoint, spec: JsonNode, peer: RemotePeer): ConsoleEndpoint =
  let r = Relay(cipher: newSecretCipher())
  let vault = spec{"vault"}.getStr()
  if vault.len > 0 and (not vault.isAbsolute or not dirExists(vault) or symlinkExists(vault) or expandFilename(vault) != vault):
    refuse()
  if spec{"providers"} == nil or spec["providers"].kind != JArray or spec["providers"].len notin 1..16: refuse()
  for row in spec["providers"]:
    if row.kind != JObject: refuse()
    for key in row.keys:
      if key notin ["name","family","model","keyName","destination","allowLoopbackHttp","maxTokens","contextTokens"]: refuse()
    let name = named(row{"name"}.getStr)
    let family = row{"family"}.getStr("openai")
    if family notin Families: refuse()
    let keyName = if row.hasKey("keyName"): named(row["keyName"].getStr) else: ""
    if keyName.len == 0:
      if family notin ["ollama", "llamacpp", "lmstudio", "openai"] or
          not row{"allowLoopbackHttp"}.getBool or not row{"destination"}.getStr.startsWith("http://127.0.0.1:"):
        refuse()
    elif vault.len == 0: refuse()
    for existing in r.profiles:
      if existing.name == name or (keyName.len > 0 and existing.keyName == keyName): refuse()
    let model = row{"model"}.getStr
    validateModelId(model)
    let scopeFamily = case family
      of "anthropic": "AnthropicScoped"
      of "gemini": "GeminiScoped"
      else: family
    let scope = SecretScope(sessionId: "relay-" & endpoint.agentId & "-" & name,
      provider: scopeFamily, operation: "chat", destination: row{"destination"}.getStr)
    let profile = Profile(name: name, family: family, model: model, keyName: keyName,
      reference: secretRef("secret://relay/" & endpoint.agentId & "/" & keyName), scope: scope,
      path: vault / (endpoint.agentId & "." & keyName & ".nae"), local: row{"allowLoopbackHttp"}.getBool,
      cap: row{"maxTokens"}.getInt(2048), context: row{"contextTokens"}.getInt(8192))
    if profile.cap notin 1..profile.context: refuse()
    let binding = r.binding(profile)
    when Native:
      if family == "anthropic": discard newScopedAnthropicProvider(binding, model, profile.context)
      if family == "gemini": discard newScopedGeminiProvider(binding, model, profile.context)
    if family == "ollama" and not scope.destination.endsWith("/api/chat"): refuse()
    if family in ["openai","allmodels","lmstudio","llamacpp"] and not scope.destination.endsWith("/chat/completions"):
      refuse()
    r.profiles.add(profile)
  result = endpoint
  result.start = proc() =
    endpoint.start()
    r.listener = listenForInference(peer,
      proc(action: string, payload: JsonNode): Future[JsonNode] = r.inference(action, payload))
  result.detach = proc() =
    r.active = ""
    r.proposed = ""
    if r.listener != nil: r.listener.close()
    endpoint.detach()
  result.invokeAsync = proc(action: string, payload: JsonNode): Future[JsonNode] {.async.} =
    if action.startsWith("relay-"): return r.manage(action, payload)
    result = await endpoint.invokeAsync(action, payload)
    if action in ["network", "status"]: result["relay"] = %true
