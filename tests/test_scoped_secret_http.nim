## Real loopback HTTP qualification. No Python, paid inference, or credentials.
import std/[asyncdispatch, asynchttpserver, httpcore, json, os, strutils, unittest,
    options, tempfiles]
import nimagent
import nimagent/controls/declarations
import nimagent/providers/scoped_openai
import nimagent/secrets/[broker, envelope, encrypted_enrollment, scoped_http]
import nimagent/utils/http_compat
import nimagent/runtime/errors

const canary = "synthetic-bearer-canary-729"
const keyBytes = "0123456789abcdef0123456789abcdef"

proc keys(): string = keyBytes

suite "Scoped secret HTTP integration":
  test "enrollment, encrypted file, real header, scope, accounting and no durable leak":
    let dir = createTempDir("nimagent-scoped-http-", "")
    defer: removeDir(dir)
    let storage = newFileStorageBackend(dir / "state", "scoped-session")
    var storageClosed = false
    defer:
      if not storageClosed: storage.close()
    let session = newSession(storage=storage)
    let server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    defer: server.close()
    let root = "http://127.0.0.1:" & $server.getPort().int
    let chatScope = SecretScope(sessionId:session.sessionId, provider:ScopedOpenAIFamily,
      operation:"chat",destination:root & "/v1/chat/completions")
    let embeddingScope = SecretScope(sessionId:session.sessionId,provider:ScopedOpenAIFamily,
      operation:"embedding",destination:root & "/v1/embeddings")
    let cipher = newSecretCipher()
    let chatRef = secretRef("secret://chat")
    let embRef = secretRef("secret://embedding")
    let path = dir / "chat.enc"
    let embPath = dir / "embedding.enc"
    var config = defaultConfig()
    config.enableTracing = false
    config.maxProviderPosts = 8
    config.diagnosticJsonlPath = dir / "trace.jsonl"
    let module = encryptedSecretModule(cipher,@[
      EncryptedEnrollment(name:"CHAT",reference:chatRef,scope:chatScope,keySource:keys,
        writer:proc(encoded:string):bool =
          writeFile(path,encoded)
          true),
      EncryptedEnrollment(name:"EMBED",reference:embRef,scope:embeddingScope,keySource:keys,
        writer:proc(encoded:string):bool =
          writeFile(embPath,encoded)
          true)])
    config.control = some(ControlPolicy(modes:{cmInteractive},modules: @[module]))
    let broker = newSecretBroker()
    var resolutions = 0
    let chatSource = cipher.envelopeSource(chatRef,chatScope,keys,proc():string =
      inc resolutions
      readFile(path))
    let chat = newScopedSecretHttp(broker,chatRef,chatScope,60,10,chatSource,
      allowLoopbackHttp=true)
    let embedding = newScopedSecretHttp(broker,embRef,embeddingScope,60,2,
      cipher.envelopeSource(embRef,embeddingScope,keys,proc():string = readFile(embPath)),
      allowLoopbackHttp=true)
    let p = newScopedOpenAIProvider(chat,"fixture",8192,embedding,embeddingModel="embedding-fixture")
    let a = newAgent("scoped",p,config=config,session=session,storage=storage,executionMode=emDirect)
    let reader: SecureInputReader = proc(value:var string):SecureInputStatus =
      value=canary
      sisAccepted
    check a.invokeSecureControl("secret","CHAT",reader) == "Secret accepted by host"
    check a.invokeSecureControl("secret","EMBED",reader) == "Secret accepted by host"
    check canary notin readFile(path)
    check canary notin readFile(embPath)
    var posts, redirected, captures: int
    var mode = 0
    var headerOk = true
    var bodyOk = true
    proc handle(req: Request) {.async, gcsafe.} =
      if req.url.path == "/redirected":
        inc redirected
        await req.respond(Http400,"unexpected")
        return
      inc posts
      headerOk = headerOk and $req.headers.getOrDefault("Authorization") == "Bearer " & canary
      bodyOk = bodyOk and canary notin req.body and "secret://" notin req.body
      if req.url.path == "/v1/embeddings":
        await req.respond(Http200,"{\"data\":[{\"embedding\":[0.25,0.5]}]}")
      elif mode == 1:
        await req.respond(Http307,canary,newHttpHeaders([("Location","/redirected")]))
      elif mode == 2:
        await req.respond(Http503,canary)
      elif mode == 3:
        # JSON-escaped credential in a success response. No raw literal in body.
        let escaped = "\\u0073" & canary[1..^1]
        await req.respond(Http200,"{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"" &
          escaped & "\"},\"finish_reason\":\"stop\"}]}")
      else:
        await req.respond(Http200,"{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"qualified\"}," &
          "\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":8,\"completion_tokens\":1,\"total_tokens\":9}}")
    proc accept() {.async.} =
      while true: await server.acceptRequest(handle)
    let serving = accept()
    setProviderExchangeCapture(proc(id,req,resp:string,code:int,outcome:ExchangeCaptureOutcome) =
      inc captures)
    defer: clearProviderExchangeCapture()
    # Agent stamps the session from its own session state.
    let first = a.runSync("fixture question")
    check first.status == rsCompleted
    check first.text == "qualified"
    check first.usage.totalTokens == 9
    check posts == 1 and resolutions == 1 and headerOk and bodyOk
    check reservedCount(a.session.providerPosts) == 1
    var opts = a.sessionRequestOptions()
    let vec = waitFor p.getEmbedding("fixture input",opts)
    check vec == @[0.25,0.5]
    check posts == 2 and reservedCount(a.session.providerPosts) == 2
    opts.hostSessionId = "foreign-session"
    expect ValueError: discard waitFor p.generate(@[userMsg("foreign")],nil,false,opts)
    opts.hostSessionId = session.sessionId
    opts.maxRetries = 1
    expect ValueError: discard waitFor p.generate(@[userMsg("retry")],nil,false,opts)
    opts.maxRetries = 0
    expect SecretHttpError:
      discard waitFor chat.postScopedJson(session.sessionId,ScopedOpenAIFamily,"chat",
        root & "/redirected","{}")
    expect ValueError: p.setBaseUrl(root & "/redirected")
    expect ValueError: p.setApiKey("literal")
    check not p.supportsProgressiveTransmission()
    check posts == 2 and resolutions == 1
    for badMode in 1..3:
      mode = badMode
      let failure = a.runSync("fixture failure")
      check failure.status != rsCompleted
      check canary notin failure.message and canary notin failure.text
    check posts == 5 and resolutions == 4 and redirected == 0
    check reservedCount(a.session.providerPosts) == 5
    check captures == 0
    check headerOk and bodyOk
    broker.revokeSecret(chatRef)
    expect SecretHttpError:
      discard waitFor p.generate(@[userMsg("revoked")],nil,false,opts)
    check posts == 5
    for entry in a.session.entries:
      check canary notin entry.message.content
    for event in a.journal.events:
      check canary notin event.message
      check canary notin $event.attributes
    # Win32 holds an exclusive kernel byte-range lock on its writer guard.
    # POSIX also requires that readers not reopen a live writer lock inode.
    # Finish all effects and release the writer before inspecting every file.
    a.journal.flushSinks()
    a.journal.closeSinks()
    storage.close()
    storageClosed = true
    check fileExists(path)
    check fileExists(embPath)
    check fileExists(config.diagnosticJsonlPath)
    for file in walkDirRec(dir):
      check canary notin readFile(file)
    discard serving

  test "network mode and unsafe endpoint refusal occur before secret resolution":
    let b = newSecretBroker()
    let reference = secretRef("secret://unsafe")
    var resolved = false
    let source: SecretSource = proc(): string =
      resolved = true
      canary
    for endpoint in ["http://example.invalid/v1","http://127.0.0.1:1/v1",
        "https://user@example.invalid/v1","https://example.invalid/v1?token=x",
        "https://example.invalid/v1#fragment"]:
      let scope = SecretScope(sessionId:"s",provider:"p",operation:"post",destination:endpoint)
      expect SecretHttpError:
        discard newScopedSecretHttp(b,reference,scope,60,1,source)
    check not resolved
