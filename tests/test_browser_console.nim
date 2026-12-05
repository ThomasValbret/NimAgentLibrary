## Real HTTP loopback; no paid model, external service, or crypto backend.
import std/[asyncdispatch, httpclient, httpcore, json, options, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/experimental/[browser_console, console_control, console_trace, operator_link]
import nimagent/runtime/trace_feed

type Reply=tuple[code:HttpCode,body:string,headers:HttpHeaders]

proc request(url,token,origin,body:string,verb=HttpPost,host=""):Future[Reply] {.async.} =
  let client=newAsyncHttpClient(maxRedirects=0)
  defer: client.close()
  var h=newHttpHeaders([("Content-Type","application/json")])
  if token.len>0: h["Authorization"]="Bearer " & token
  if origin.len>0: h["Origin"]=origin
  if host.len>0: h["Host"]=host
  let response=await client.request(url,httpMethod=verb,body=body,headers=h)
  return (response.code,await response.body,response.headers)

proc api(c:BrowserConsole,action,endpoint:string,payload:JsonNode):Reply =
  waitFor request(c.consoleUrl() & "/api",c.accessToken(),c.consoleUrl(),
    $(%*{"action":action,"endpoint":endpoint,"payload":payload}))

suite "Independent loopback console":
  test "trace-only, origin/token/host rejection, no control endpoints":
    let a=newAgent("local-trace",offline=true)
    check not a.allowsControl(cmRemote)
    let f=newTraceFeed(a.journal,a.session.sessionId,fullKinds={jekRunStarted})
    defer: f.close()
    let c=startBrowserConsole([traceConsoleEndpoint("trace","Local trace",f)])
    defer: c.close()
    let root=c.consoleUrl()
    let secret=c.accessToken()
    check root.startsWith("http://127.0.0.1:")
    check secret.len==64 and secret notin root
    let page=waitFor request(root,"","","",HttpGet)
    check page.code==Http200 and secret notin page.body
    check "default-src 'none'" in $page.headers["Content-Security-Policy"]
    check $page.headers["Cache-Control"]=="no-store"
    let script=waitFor request(root & "/app.js","","","",HttpGet)
    check script.code==Http200 and ".textContent" in script.body
    check "innerHTML" notin script.body and "localStorage" notin script.body
    let catalog="{\"action\":\"catalog\"}"
    check (waitFor request(root & "/api","",root,catalog)).code==Http403
    check (waitFor request(root & "/api",secret,"https://evil.invalid",catalog)).code==Http403
    check (waitFor request(root & "/api",secret,"",catalog)).code==Http403
    check (waitFor request(root & "/api",secret,root,catalog,host="evil.invalid")).code==Http403
    check (waitFor request(root & "/api?token=x",secret,root,catalog)).code==Http403
    check (waitFor request(root & "/api",secret,root,"{")).code==Http400
    check (waitFor request(root & "/api",secret,root,repeat("[",40) & repeat("]",40))).code==Http400
    let good=waitFor request(root & "/api",secret,root,catalog)
    check good.code==Http200
    check parseJson(good.body)["endpoints"].len==1
    check parseJson(good.body)["endpoints"][0]["kind"].getStr()=="trace"
    discard a.journal.emitEvent(jekRunStarted,message="<img src=x onerror=alert(1)>")
    let trace=c.api("read","trace",%*{"after":0})
    check trace.code==Http200
    check "<img src=x onerror=alert(1)>" in parseJson(trace.body)["records"][0]["event"]["message"].getStr()
    check c.api("connect","trace",newJObject()).code==Http400
    check c.api("submit","trace",newJObject()).code==Http400
    c.close()
    # The host owns the feed, and console shutdown does not stop capture.
    discard a.journal.emitEvent(jekRunStarted,message="after console closed")
    check f.readTrace(0)["records"].len==2

  test "control-only, replay and expired lease; trace can be independently attached":
    var invoked=0
    let cmd=declareCommand("inspect","Fixture",{cmRemote},
      proc(a:Agent,ch:ControlMode):Future[string] {.async.} =
        inc invoked
        return "fixture output")
    let a=newAgent("remote",offline=true,config=AgentConfig(control:some(
      ControlPolicy(modes:{cmRemote},commands: @[cmd]))))
    let l=newOperatorLink(a,OperatorGrant(controls: @["inspect"],allowText:true))
    defer: l.close()
    let c=startBrowserConsole([controlConsoleEndpoint("operator","Controller",l,leaseMs=1000)])
    defer: c.close()
    let cat=waitFor request(c.consoleUrl() & "/api",c.accessToken(),c.consoleUrl(),"{\"action\":\"catalog\"}")
    check parseJson(cat.body)["endpoints"].len==1
    check c.api("read","operator",%*{"after":0}).code==Http400
    let hello=parseJson(c.api("connect","operator",newJObject()).body)
    let conn=hello["connection"]
    let frame = %*{"version":1,"session":hello["session"],"connection":conn,
      "request":hello["nextRequest"],"kind":"control","control":"inspect","text":""}
    let payload = %*{"connection":conn,"frame":frame}
    let ack=parseJson(c.api("submit","operator",payload).body)
    check ack["kind"].getStr()=="ack"
    waitFor l.waitIdle()
    check invoked==1
    check parseJson(c.api("submit","operator",payload).body)["kind"].getStr()=="reject"
    let polled=parseJson(c.api("poll","operator",%*{"connection":conn,"after":0}).body)
    check polled["lastReceipt"]["text"].getStr()=="fixture output"
    for ev in polled["events"]: check ev["kind"].getStr()!="observation"
    waitFor sleepAsync(1500)
    check c.api("poll","operator",%*{"connection":conn,"after":0}).code==Http400
    let next=parseJson(c.api("connect","operator",newJObject()).body)
    check next["connection"]!=conn
    check c.api("submit","operator",payload).code==Http400
    c.close()
    let f=newTraceFeed(a.journal,a.session.sessionId)
    defer: f.close()
    let both=startBrowserConsole([controlConsoleEndpoint("control","Control",l),
      traceConsoleEndpoint("trace","Trace",f)])
    defer: both.close()
    let two=waitFor request(both.consoleUrl() & "/api",both.accessToken(),both.consoleUrl(),"{\"action\":\"catalog\"}")
    check parseJson(two.body)["endpoints"].len==2
    let newHello=parseJson(both.api("connect","control",newJObject()).body)
    discard a.journal.emitEvent(jekRunStarted,message="not part of control")
    check both.api("read","trace",%*{"after":0}).code==Http200
    check both.api("poll","control",%*{"connection":newHello["connection"],"after":0}).code==Http200
    both.close()
