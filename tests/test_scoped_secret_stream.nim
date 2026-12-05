## Real loopback SSE / native JSON tests with synthetic credentials only.
import std/[asyncdispatch, asynchttpserver, httpcore, json, strutils, unittest]
import nimagent
import nimagent/providers/[scoped_openai, scoped_native]
import nimagent/secrets/[broker, scoped_http]
import nimagent/utils/http_compat

const canary = "synthetic-stream-secret-729"
proc source(): string = canary

suite "Scoped stream and native protocols":
  test "SSE releases safe text but refuses reconstructed credential and tool arguments":
    let server = newAsyncHttpServer()
    server.listen(Port(0),"127.0.0.1")
    defer: server.close()
    let root = "http://127.0.0.1:" & $server.getPort().int
    let scope = SecretScope(sessionId:"stream-session",provider:ScopedOpenAIFamily,
      operation:"chat",destination:root & "/v1/chat/completions")
    let b = newSecretBroker()
    let refId = secretRef("secret://stream")
    let binding = newScopedSecretHttp(b,refId,scope,60,8,source,allowLoopbackHttp=true)
    let p = newScopedOpenAIProvider(binding,"fixture",8192)
    var opts = p.options
    opts.hostSessionId = scope.sessionId
    opts.sendRegistry = newProviderSendRegistry(8)
    var mode, posts, redirects, captures: int
    var wireOk = true
    proc handle(req: Request) {.async,gcsafe.} =
      if req.url.path == "/forward":
        inc redirects
        await req.respond(Http400,"unexpected")
        return
      inc posts
      wireOk = wireOk and $req.headers.getOrDefault("Authorization") == "Bearer " & canary and
        canary notin req.body and parseJson(req.body){"stream"}.getBool()
      if mode == 4:
        await req.respond(Http307,canary,newHttpHeaders([("Location","/forward")]))
        return
      var events: seq[JsonNode]
      case mode
      of 0:
        events.add(%*{"choices":[{"index":0,"delta":{"content":"ordinary "}}]})
        events.add(%*{"choices":[{"index":0,"delta":{"content":"answer"}}]})
      of 1:
        events.add(%*{"choices":[{"index":0,"delta":{"content":"ordinary " & canary[0..<10]}}]})
        events.add(%*{"choices":[{"index":0,"delta":{"content":canary[10..^1]}}]})
      of 2:
        let first = "{\"key\":\"" & canary[0..<10]
        let last = canary[10..^1] & "\"}"
        events.add(%*{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"t",
          "function":{"name":"fixture","arguments":first}}]}}]})
        events.add(%*{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,
          "function":{"arguments":last}}]}}]})
      of 3:
        events.add(%*{"choices":[{"index":0,"delta":{"content":"partial " & canary[0..<10]}}]})
      of 5:
        # Escape the first byte of the credential inside reconstructed tool JSON.
        let first = "{\"key\":\"\\u0073" & canary[1..<10]
        let last = canary[10..^1] & "\"}"
        events.add(%*{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"t",
          "function":{"name":"fixture","arguments":first}}]}}]})
        events.add(%*{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,
          "function":{"arguments":last}}]}}]})
      else: discard
      if mode != 3:
        events.add(%*{"choices":[{"index":0,"delta":{},"finish_reason":
          (if mode in [2,5]: "tool_calls" else: "stop")}]})
      var data = ""
      for e in events: data.add("data: " & $e & "\n\n")
      if mode != 3: data.add("data: [DONE]\n\n")
      await req.respond(Http200,data,newHttpHeaders([("Content-Type","text/event-stream")]))
    proc accept() {.async.} =
      while true: await server.acceptRequest(handle)
    let serving = accept()
    setProviderExchangeCapture(proc(id,req,resp:string,code:int,outcome:ExchangeCaptureOutcome) =
      inc captures)
    defer: clearProviderExchangeCapture()
    var shown = ""
    let cb: StreamCallback = proc(chunk:string):Future[void] {.async.} =
      shown.add(chunk)
    let ok = waitFor p.generateStream(@[userMsg("fixture")],cb,nil,false,opts)
    check ok.content == "ordinary answer" and shown == ok.content
    check ok.finishReason == "stop"
    for badMode in [1,2,4,5]:
      mode = badMode
      shown = ""
      expect SecretHttpError:
        discard waitFor p.generateStream(@[userMsg("fixture")],cb,nil,false,opts)
      check canary notin shown
      check canary[0..<10] notin shown
    mode = 3
    shown = ""
    let incomplete = waitFor p.generateStream(@[userMsg("fixture")],cb,nil,false,opts)
    check incomplete.protocol == "openai_sse_incomplete"
    check shown == "partial "
    check incomplete.content == shown and incomplete.toolCalls.len == 0
    check posts == 6 and redirects == 0 and captures == 0 and wireOk
    check reservedCount(opts.sendRegistry) == 6
    b.revokeSecret(refId)
    expect SecretHttpError:
      discard waitFor p.generateStream(@[userMsg("fixture")],cb,nil,false,opts)
    check posts == 6
    discard serving

  test "Anthropic and Gemini send only the native authentication header":
    let server = newAsyncHttpServer()
    server.listen(Port(0),"127.0.0.1")
    defer: server.close()
    let root = "http://127.0.0.1:" & $server.getPort().int
    let b = newSecretBroker()
    var posts = 0
    var wireOk = true
    proc handle(req:Request) {.async,gcsafe.} =
      inc posts
      wireOk = wireOk and canary notin req.body and not req.headers.hasKey("Authorization")
      if req.url.path == "/v1/messages":
        wireOk = wireOk and $req.headers.getOrDefault("x-api-key") == canary and
          $req.headers.getOrDefault("anthropic-version") == "2023-06-01" and
          not req.headers.hasKey("x-goog-api-key")
        await req.respond(Http200,"{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"anthropic ok\"}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":2,\"output_tokens\":2}}")
      else:
        wireOk = wireOk and req.url.path == "/v1beta/models/fixture:generateContent" and
          $req.headers.getOrDefault("x-goog-api-key") == canary and not req.headers.hasKey("x-api-key")
        await req.respond(Http200,"{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"gemini ok\"}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":2,\"candidatesTokenCount\":2,\"totalTokenCount\":4}}")
    proc accept() {.async.} =
      while true: await server.acceptRequest(handle)
    let serving = accept()
    for kind in [sakAnthropic,sakGemini]:
      let family = if kind == sakAnthropic: ScopedAnthropicFamily else: ScopedGeminiFamily
      let endpoint = if kind == sakAnthropic: "/v1/messages" else: "/v1beta/models/fixture:generateContent"
      let scope = SecretScope(sessionId:"native-session",provider:family,
        operation:"chat",destination:root & endpoint)
      let binding = newScopedSecretHttp(b,secretRef("secret://" & family),scope,60,2,source,
        allowLoopbackHttp=true,authKind=kind)
      let p = if kind == sakAnthropic: newScopedAnthropicProvider(binding,"fixture",8192)
              else: newScopedGeminiProvider(binding,"fixture",8192)
      var opts = p.options
      opts.hostSessionId = scope.sessionId
      opts.sendRegistry = newProviderSendRegistry(1)
      let answer = waitFor p.generate(@[userMsg("fixture")],nil,false,opts)
      check answer.content == (if kind == sakAnthropic: "anthropic ok" else: "gemini ok")
      check reservedCount(opts.sendRegistry) == 1
      check not p.supportsProgressiveTransmission()
      opts.hostSessionId = "foreign"
      expect ValueError: discard waitFor p.generate(@[userMsg("fixture")],nil,false,opts)
    check posts == 2 and wireOk
    discard serving
