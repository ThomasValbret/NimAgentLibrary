## Compiled only into a controller built with --relay.
import std/[asyncdispatch, json, os, strutils, options, monotimes, times]
import ../providers/base
import ../utils/[http_compat, digest]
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
  Profile = ref object
    name, family, model, keyName, path: string
    scope: SecretScope
    reference: SecretRef
    local: bool
    cap, context: int
    entry: JsonNode  # Public fields of a profile added at the operator console.
    temporary: string
  Destination = object
    family, origin, url: string
    local: bool
  Relay = ref object
    profiles: seq[Profile]
    destinations: seq[Destination]
    agent, vault, temporaryKey: string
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

proc record(path: string): JsonNode =
  if symlinkExists(path) or not fileExists(path) or getFileSize(path) notin 1..16_384: refuse()
  let raw = readFile(path)
  if not shallowJson(raw): refuse()
  result = parseJson(raw)
  if result.kind != JObject or result.len != 2 or not result.hasKey("entry") or
      not result.hasKey("sealed") or result["entry"].kind != JObject or result["sealed"].kind != JString: refuse()

proc keySource(r: Relay): EnvelopeKeySource =
  if r.vault.len > 0: return master
  return proc(): string = r.temporaryKey

proc source(r: Relay, profile: Profile): SecretSource =
  r.cipher.envelopeSource(profile.reference, profile.scope, r.keySource(), proc(): string =
    if profile.path.len == 0: return profile.temporary
    if profile.entry != nil:
      let data = record(profile.path)
      if data["entry"] != profile.entry: refuse()
      return data["sealed"].getStr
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

proc checkedProfile(r: Relay, row: JsonNode, entry: JsonNode = nil): Profile =
  ## The fleet loader and interactive enrollment use the same protocol and scope checks.
  if row.kind != JObject or r.profiles.len >= 16: refuse()
  for key, value in row:
    case key
    of "name", "family", "model", "keyName", "destination":
      if value.kind != JString: refuse()
    of "allowLoopbackHttp":
      if value.kind != JBool: refuse()
    of "maxTokens", "contextTokens":
      if row.consoleInteger(key) notin 1..high(int32).int64: refuse()
    else: refuse()
  let name = named(row{"name"}.getStr)
  let family = row{"family"}.getStr("openai")
  if family notin Families: refuse()
  let keyName = if row.hasKey("keyName"): named(row["keyName"].getStr) else: ""
  let destination = row{"destination"}.getStr
  let local = row{"allowLoopbackHttp"}.getBool
  if keyName.len == 0:
    if family notin ["ollama", "llamacpp", "lmstudio", "openai"] or not local or
        not destination.startsWith("http://127.0.0.1:"): refuse()
  elif r.vault.len == 0 and entry == nil: refuse()
  for existing in r.profiles:
    if existing.name == name or (keyName.len > 0 and existing.keyName == keyName): refuse()
  let model = row{"model"}.getStr
  validateModelId(model)
  let scopeFamily = case family
    of "anthropic": "AnthropicScoped"
    of "gemini": "GeminiScoped"
    else: family
  var session = "relay-" & r.agent & "-" & name
  if entry != nil:
    session = "enrolled-" & sha256Hex($(%*[r.agent, name, model, family, keyName]))
  let scope = SecretScope(sessionId: session, provider: scopeFamily, operation: "chat", destination: destination)
  let path = if r.vault.len == 0: ""
             elif entry != nil: r.vault / (r.agent & ".profile." & name & ".json")
             else: r.vault / (r.agent & "." & keyName & ".nae")
  result = Profile(name: name, family: family, model: model, keyName: keyName, scope: scope,
    reference: secretRef("secret://relay/" & r.agent & "/" & keyName), path: path, entry: entry,
    local: local, cap: row{"maxTokens"}.getInt(2048), context: row{"contextTokens"}.getInt(8192))
  if result.cap notin 1..result.context: refuse()
  let binding = r.binding(result)
  when Native:
    if family == "anthropic": discard newScopedAnthropicProvider(binding, model, result.context)
    if family == "gemini": discard newScopedGeminiProvider(binding, model, result.context)
  if family == "ollama" and not destination.endsWith("/api/chat"): refuse()
  if family in ["openai","allmodels","lmstudio","llamacpp"] and not destination.endsWith("/chat/completions"):
    refuse()

proc initDestinations(r: Relay) =
  # Never take an arbitrary service URL from a browser, a command or a model.
  for family in Families:
    let url = case family
      of "openai": "https://api.openai.com/v1/chat/completions"
      of "allmodels": "https://api.allmodels.io/oai/chat/completions"
      of "anthropic": "https://api.anthropic.com/v1/messages"
      of "gemini": "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
      of "ollama": "http://127.0.0.1:11434/api/chat"
      of "lmstudio": "http://127.0.0.1:1234/v1/chat/completions"
      of "llamacpp": "http://127.0.0.1:8080/v1/chat/completions"
      else: refuse()
    r.destinations.add(Destination(family: family, origin: "sdk", url: url, local: url.startsWith("http://")))
  for p in r.profiles:
    var url = p.scope.destination
    if p.family == "gemini":
      url = url[0 ..< url.len - (p.model & ":generateContent").len] & "{model}:generateContent"
    r.destinations.add(Destination(family: p.family, origin: "fleet/" & p.name, url: url, local: p.local))

proc newProfile(r: Relay, entry: JsonNode): Profile =
  if entry.kind != JObject: refuse()
  for k in entry.keys:
    if k notin ["name", "family", "model", "keyName", "origin", "maxTokens", "contextTokens"]: refuse()
  let model = entry{"model"}.getStr
  if model.len notin 1..256: refuse()
  for target in r.destinations:
    if entry{"family"}.getStr != target.family or entry{"origin"}.getStr != target.origin: continue
    let row = entry.copy()
    row.delete("origin")
    row["destination"] = %(if target.family == "gemini": target.url.replace("{model}", model) else: target.url)
    row["allowLoopbackHttp"] = %target.local
    return r.checkedProfile(row, entry)
  refuse()

proc save(r: Relay, p: Profile, secret: string, create: bool) =
  var sealed: string
  if p.keyName.len > 0:
    if secret.len notin 1..MaxSecretBytes or not secret.allCharsInSet(
        IdentChars + {'-', '.', '~', '+', '/', '='}): refuse()
    if secret in [p.name, p.keyName, p.model]: refuse()
    sealed = r.cipher.sealSecret(p.reference, p.scope, r.keySource(), secret)
  elif secret.len > 0: refuse()
  if p.path.len == 0:
    p.temporary = sealed
    return
  let tmp = p.path & "." & newProviderSendId("new")
  if symlinkExists(p.path) or symlinkExists(tmp) or fileExists(tmp) or
      (create and fileExists(p.path)): refuse()
  let content = if p.entry == nil: sealed else: $(%*{"entry": p.entry, "sealed": sealed})
  try:
    writeDurableFile(tmp, content, sspFsync)
    if create:
      # Publish the metadata and the envelope together, without replacing an existing entry.
      createHardlink(tmp, p.path)
    else: moveFile(tmp, p.path)
  finally:
    if fileExists(tmp): removeFile(tmp)

proc describe(r: Relay): JsonNode =
  result = %*{"active": r.active, "busy": r.busy, "providers": [], "destinations": [],
    "persistent": r.vault.len > 0, "limit": 16}
  for target in r.destinations:
    result["destinations"].add(%*{"family": target.family, "origin": target.origin,
      "url": target.url, "local": target.local})
  for p in r.profiles:
    let stored = p.keyName.len > 0 and (p.temporary.len > 0 or
      (p.path.len > 0 and fileExists(p.path) and not symlinkExists(p.path)))
    result["providers"].add(%*{"name": p.name, "family": p.family, "model": p.model, "keyName": p.keyName,
      "destination": p.scope.destination, "stored": stored, "custom": p.entry != nil})

proc manage(r: Relay, action: string, data: JsonNode): JsonNode =
  if action == "relay-info" and data.len == 0: return r.describe()
  if r.busy: refuse()
  if action == "relay-stop" and data.len == 0:
    r.active = ""
    r.proposed = ""
  elif action in ["relay-create", "relay-store"]:
    var secret: string
    if data.hasKey("secret"):
      if data["secret"].kind != JString: refuse()
      secret = data["secret"].getStr()
      data.delete("secret")
    defer:
      for i in 0..<secret.len: secret[i] = '\0'
    if action == "relay-create":
      let p = r.newProfile(data)
      r.save(p, secret, true)
      r.profiles.add(p)
    else:
      let p = r.profile(data{"name"}.getStr)
      if data.len != 1 or r.active.len > 0 or p.keyName.len == 0: refuse()
      r.save(p, secret, false)
  elif action in ["relay-prepare", "relay-enable"] and data.len == 1:
    let p = r.profile(data{"name"}.getStr)
    if p.keyName.len > 0:
      var value = r.source(p)()
      for i in 0..<value.len: value[i] = '\0'
    if action == "relay-prepare":
      r.proposed = p.name
      r.deadline = getMonoTime() + initDuration(seconds = 30)
    else:
      r.active = p.name
      r.proposed = ""
  else: refuse()
  r.describe()

proc inference(r: Relay, action: string, payload: JsonNode): Future[JsonNode] {.async.} =
  if r.busy: refuse()
  if action == "profile":
    let p = r.profile(payload{"name"}.getStr)
    if p.name != r.active and (p.name != r.proposed or getMonoTime() > r.deadline): refuse()
    var publicRates = false
    for target in r.destinations:
      if target.origin == "sdk" and target.family == p.family and
          target.url.replace("{model}", p.model) == p.scope.destination:
        publicRates = true
    return %*{"name": p.name, "family": p.family, "model": p.model, "publicRates": publicRates,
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
  if spec.hasKey("vault") and (spec["vault"].kind != JString or spec["vault"].getStr.len == 0): refuse()
  let r = Relay(cipher: newSecretCipher(), agent: endpoint.agentId,
    vault: spec{"vault"}.getStr(getEnv("NIMAGENT_RELAY_VAULT")))
  if r.vault.len > 0:
    if not r.vault.isAbsolute or not dirExists(r.vault) or symlinkExists(r.vault) or
        expandFilename(r.vault) != r.vault: refuse()
  else: r.temporaryKey = generateSecretKey()
  if spec.hasKey("providers"):
    if spec["providers"].kind != JArray or spec["providers"].len > 16: refuse()
    for row in spec["providers"]: r.profiles.add(r.checkedProfile(row))
  r.initDestinations()
  if r.vault.len > 0:
    for kind, path in walkDir(r.vault):
      let file = extractFilename(path)
      if not file.startsWith(r.agent & ".profile.") or not file.endsWith(".json"): continue
      if kind != pcFile: refuse()
      let data = record(path)
      let added = r.newProfile(data["entry"])
      if added.path != path or (added.keyName.len > 0) != (data["sealed"].getStr.len > 0): refuse()
      r.profiles.add(added)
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
