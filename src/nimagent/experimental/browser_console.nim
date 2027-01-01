## Optional single-loop, IPv4 loopback-only browser console.
## No automatic capability assembly, no imported control/trace/crypto adapter.
import ../core/features
when NimAgentNoNetwork:
  {.error: "Browser console is unavailable under the no-network profile".}
import std/[asyncdispatch, asynchttpserver, httpcore, net, json, strutils, sysrand, os]
import ./console_contract
export console_contract

const
  MaxConsoleRequestBytes* = 32768
  MaxConsoleResponseBytes = 2_097_152
  Html = staticRead(currentSourcePath().parentDir / "console/index.html")
  Css = staticRead(currentSourcePath().parentDir / "console/style.css")
  Js = staticRead(currentSourcePath().parentDir / "console/app.js")

type ConsoleAssets* = object
  html*, css*, js*: string

type BrowserConsole* = ref object
  assets: ConsoleAssets
  server: AsyncHttpServer
  endpoints: seq[ConsoleEndpoint]
  origin, authority, token: string
  closed: bool
  serving, clock: Future[void]

proc consoleUrl*(c:BrowserConsole):string = c.origin
proc accessToken*(c:BrowserConsole):string =
  ## Trusted local host only; never included in URL, HTML or API output.
  if c==nil or c.closed: raise newException(ValueError,"Console closed")
  c.token

proc oneHeader(req:Request,key:string):string =
  if not req.headers.hasKey(key): return ""
  let values=req.headers[key]
  if seq[string](values).len!=1: return ""
  seq[string](values)[0]

proc securityHeaders(contentType:string):HttpHeaders =
  newHttpHeaders([("Content-Type",contentType),
    ("Cache-Control","no-store"),("Connection","close"),("X-Content-Type-Options","nosniff"),
    ("X-Frame-Options","DENY"),("Referrer-Policy","no-referrer"),
    ("Cross-Origin-Resource-Policy","same-origin"),
    ("Content-Security-Policy","default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")])

proc send(req:Request,code:HttpCode,body:string,contentType="application/json"):Future[void] {.async.} =
  await req.respond(code,body,securityHeaders(contentType))

proc reject(req:Request,code:HttpCode):Future[void] {.async.} =
  await req.send(code,"{\"error\":\"request refused\"}")

proc handle(c:BrowserConsole,req:Request):Future[void] {.async.} =
  if c.closed or req.oneHeader("Host")!=c.authority or
      req.url.scheme.len>0 or req.url.hostname.len>0 or req.url.query.len>0 or
      (req.headers.hasKey("Origin") and req.oneHeader("Origin")!=c.origin):
    await req.reject(Http403)
    return
  if req.reqMethod==HttpGet:
    case req.url.path
    of "/": await req.send(Http200,c.assets.html,"text/html; charset=utf-8")
    of "/style.css": await req.send(Http200,c.assets.css,"text/css; charset=utf-8")
    of "/app.js": await req.send(Http200,c.assets.js,"text/javascript; charset=utf-8")
    else: await req.reject(Http404)
    return
  if req.reqMethod!=HttpPost or req.url.path!="/api":
    await req.reject(Http405)
    return
  if req.oneHeader("Origin")!=c.origin or
      not tokenEquals(req.oneHeader("Authorization"),"Bearer " & c.token):
    await req.reject(Http403)
    return
  if req.oneHeader("Content-Type")!="application/json" or
      req.body.len notin 1..MaxConsoleRequestBytes or not shallowJson(req.body):
    await req.reject(Http400)
    return
  var output:JsonNode
  try:
    let n=parseJson(req.body)
    if n.kind!=JObject or n{"action"}==nil or n["action"].kind!=JString:
      raise newException(ValueError,"Invalid request")
    let action=n["action"].getStr()
    if action=="catalog":
      if n.len!=1: raise newException(ValueError,"Unexpected catalog fields")
      output = %*{"version":1,"endpoints":[]}
      for e in c.endpoints:
        var row = %*{"id":e.id,"label":e.label,"kind":e.kind}
        if e.agentId.len>0:
          row["agent"] = %e.agentId
          row["transport"] = %e.transport
        output["endpoints"].add(row)
    else:
      if n.len!=3 or n{"endpoint"}==nil or n["endpoint"].kind!=JString or
          n{"payload"}==nil or n["payload"].kind!=JObject:
        raise newException(ValueError,"Invalid endpoint request")
      var found=false
      for e in c.endpoints:
        if e.id==n["endpoint"].getStr():
          found=true
          if e.invokeAsync!=nil: output=await e.invokeAsync(action,n["payload"])
          else: output=e.invoke(action,n["payload"])
          break
      if not found: raise newException(ValueError,"Unknown endpoint")
    let encoded = $output
    if encoded.len>MaxConsoleResponseBytes:
      await req.reject(Http413)
      return
    await req.send(Http200,encoded)
  except CatchableError:
    # Never echo exception strings or request contents.
    await req.reject(Http400)

proc tickLoop(c:BrowserConsole):Future[void] {.async.} =
  while not c.closed:
    for e in c.endpoints:
      if e.tick!=nil: e.tick()
    await sleepAsync(250)

proc acceptLoop(c:BrowserConsole):Future[void] {.async.} =
  proc callback(req:Request):Future[void] {.async,gcsafe.} =
    # All endpoints are trusted host closures on this one dispatcher.
    {.cast(gcsafe).}:
      await c.handle(req)
  while not c.closed:
    try: await c.server.acceptRequest(callback)
    except CatchableError:
      if not c.closed: raise

proc startBrowserConsole*(endpoints:openArray[ConsoleEndpoint],port=Port(0),
    assets = ConsoleAssets(html: Html, css: Css, js: Js)):BrowserConsole =
  ## Explicit call, no automatic browser launch or public listener.
  if endpoints.len notin 1..32: raise newException(ValueError,"Explicit endpoints required")
  var ids:seq[string]
  var groups:seq[(string,string,int)]
  for e in endpoints:
    let group = if e.agentId.len>0: e.agentId else: e.id
    if group.len>64 or not group.allCharsInSet(IdentChars + {'-'}) or e.routeIndex notin 0..3 or (group,e.kind,e.routeIndex) in groups:
      raise newException(ValueError,"Ambiguous agent capability")
    groups.add((group,e.kind,e.routeIndex))
    if e.id.len notin 1..64 or e.label.len notin 1..128 or e.kind notin ["trace","control"] or
        (e.invoke==nil)==(e.invokeAsync==nil) or e.id in ids:
      raise newException(ValueError,"Invalid console endpoint")
    for ch in e.id:
      if ch notin {'a'..'z','A'..'Z','0'..'9','-','_'}:
        raise newException(ValueError,"Invalid console endpoint id")
    ids.add(e.id)
  var random:array[32,byte]
  if not urandom(random): raise newException(ValueError,"Console entropy unavailable")
  let c=BrowserConsole(assets: assets, endpoints: @endpoints,server:newAsyncHttpServer(maxBody=MaxConsoleRequestBytes))
  for b in random: c.token.add(toHex(int(b),2).toLowerAscii())
  try:
    for e in endpoints:
      if e.start != nil: e.start()
    c.server.listen(port,"127.0.0.1")
  except CatchableError:
    for e in endpoints:
      if e.start != nil and e.detach != nil: e.detach()
    raise
  c.authority="127.0.0.1:" & $c.server.getPort().int
  c.origin="http://" & c.authority
  c.serving=c.acceptLoop()
  c.clock=c.tickLoop()
  c

proc close*(c:BrowserConsole) =
  if c==nil or c.closed: return
  c.closed=true
  c.server.close()
  for e in c.endpoints:
    if e.detach!=nil: e.detach()
  for i in 0..<c.token.len: c.token[i]='\0'
  c.token.setLen(0)

proc waitClosed*(c:BrowserConsole):Future[void] {.async.} =
  ## Stops accepting only after close; agent drain belongs to the host.
  if c==nil or not c.closed: raise newException(ValueError,"Close console before joining")
  await c.clock
  await c.serving
