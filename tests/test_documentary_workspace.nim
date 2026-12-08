## No real model, no network other than the Linux loopback witness.
import std/[json, os, strutils, tempfiles, unittest, base64, options]
import nimagent
import nimagent/optional_tools/workspace_ocr
import nimagent/context/[ocr_chain, store_contract]
import nimagent/workspace/types
import nimagent/tools/web_search
import nimagent/utils/[async_compat, platform]

const pngFixture = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR+QAAAAASUVORK5CYII="

suite "Workspace documentary acquisition":
  test "relative PNG and selected PDF page preserve original source provenance":
    let dir=createTempDir("nimagent-documentary-","")
    defer: removeDir(dir)
    let root=dir/"workspace"
    createDir(root/"scans")
    let png=base64.decode(pngFixture)
    let pdf="%PDF-1.4\nsynthetic renderer fixture A"
    writeFile(root/"scans"/"badge.png",png)
    writeFile(root/"scans"/"badge.pdf",pdf)
    writeFile(root/"scans"/"oversized.png",repeat("X",512))
    writeFile(root/"scans"/"denied.png",png)
    writeFile(dir/"outside.png",png)
    var engineCalls,renderCalls=0
    let engine:OcrEngine=proc(path,bytes,lang:string):string =
      inc engineCalls
      check bytes==png and lang=="fra"
      "Badge: SYNTHETIC-123"
    let renderer:PdfPageRenderer=proc(bytes:string,page:int):string =
      inc renderCalls
      check bytes.startsWith("%PDF-1.4")
      check page==2
      png
    let authorize:WorkspaceOcrAuthorization=proc(path:string):bool =
      path!="scans/denied.png"
    let tool=workspaceOcrTool(root,authorize,engine,language="fra",engineId="fixture",
      maxBytes=256,pdfRenderer=renderer,rendererId="synthetic-renderer",maxPdfPage=3)
    let reg=newToolRegistry(requireExplicitPermissions=true)
    reg.register(tool)
    proc read(path:string,page=1):JsonNode =
      parseJson(waitFor reg.invokeToolRaw("ocrRead",$(%*{"path":path,"page":page})))
    let image=read("scans/badge.png")
    check image["status"].getStr()=="ok"
    check image["provenance"]["path"].getStr()=="scans/badge.png"
    check image["provenance"]["sourceSha256"].getStr()==computeContentSha256(png)
    check image["provenance"]["page"].getInt()==1
    check image["provenance"]["language"].getStr()=="fra"
    check not image["verifiedTranscription"].getBool()
    let page=read("scans/badge.pdf",2)
    check page["status"].getStr()=="ok"
    check page["text"].getStr()==image["text"].getStr()
    check page["provenance"]["path"].getStr()=="scans/badge.pdf"
    check page["provenance"]["page"].getInt()==2
    check page["provenance"]["sourceSha256"].getStr()==computeContentSha256(pdf)
    check page["provenance"]["rasterSha256"].getStr()==computeContentSha256(png)
    check page["provenance"]["renderer"].getStr()=="synthetic-renderer"
    writeFile(root/"scans"/"badge.pdf",pdf & " revised")
    let revised=read("scans/badge.pdf",2)
    check revised["text"]==page["text"]
    check revised["provenance"]["sourceSha256"]!=page["provenance"]["sourceSha256"]
    check revised["provenance"]["rasterSha256"]==page["provenance"]["rasterSha256"]
    let calls=engineCalls
    check read("scans/denied.png")["status"].getStr()=="denied"
    check read("../outside.png")["status"].getStr()=="denied"
    check read(dir/"outside.png")["status"].getStr()=="denied"
    check read("scans/oversized.png")["status"].getStr()=="failure"
    check read("scans/missing.png")["status"].getStr()=="failure"
    check read("scans/badge.png",2)["status"].getStr()=="denied"
    when NimAgentPlatformPosix:
      createSymlink(dir/"outside.png",root/"scans"/"link.png")
      check read("scans/link.png")["status"].getStr()=="failure"
    check engineCalls==calls and renderCalls==2
    let pngOnly=workspaceOcrTool(root,authorize,engine,maxBytes=256)
    let unsupported=parseJson(waitFor pngOnly.action(%*{"path":"scans/badge.pdf"}))
    check unsupported["status"].getStr()=="unsupported_format"
    check engineCalls==calls

  test "PDF process approval cannot substitute a different page or command":
    let renderer=approvedPdfPageRenderer(proc(inputPath:string,page:int):
        tuple[mandate:WorkspaceMandate,commandId:string] =
      # No authorized command; the runner must never launch.
      (WorkspaceMandate(), "missing"))
    expect ValueError: discard renderer("%PDF-1.4\nfixture",2)

when NimAgentCapWebTransport:
  import std/asynchttpserver

  suite "Actual remote-only source receipt":
    test "exact loopback source through governed dispatch; no local mirror":
      proc exercise() {.async.} =
        let dir=createTempDir("nimagent-remote-witness-","")
        defer: removeDir(dir)
        let server=newAsyncHttpServer()
        server.listen(Port(0),"127.0.0.1")
        defer: server.close()
        let root="http://127.0.0.1:" & $server.getPort().int
        let url=root & "/profile"
        let remoteBody="REMOTE_ONLY_FIELD=" & $nowUnixMs()
        var received=0
        proc receive(req:Request) {.async,gcsafe.} =
          inc received
          if req.url.path=="/profile": await req.respond(Http200,remoteBody)
          else: await req.respond(Http404,"not authorized")
        let backend=fixedHttpWebAcquireBackend(url,maxBytes=4096,timeoutMs=3000,
          allowLoopbackHttp=true)
        let store=newAutonomousContextStore()
        let tool=webAcquireTool(backend,store,proc():int64=nowUnixMs(),"documentary")
        var cfg=defaultConfig()
        cfg.enableTracing=false
        let a=newAgent("documentary-witness",offline=true,tools=[tool],config=cfg,
          confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
            return name=="webAcquire")
        a.setWorkspace(dir)
        let denied=await a.dispatchToolCall(ToolCall(id:"wrong",name:"webAcquire",
          arguments: $(%*{"url":root & "/other"})),"Fill remote field","doc-run")
        check denied.state==asFailed
        check store.latestRevision(root & "/other").isNone
        check received==0
        let accepted=server.acceptRequest(receive)
        let reply=await a.dispatchToolCall(ToolCall(id:"read",name:"webAcquire",
          arguments: $(%*{"url":url})),"Fill remote field","doc-run")
        check reply.state==asCompleted
        if reply.state!=asCompleted: return
        await accepted
        check received==1
        let receipt=parseJson(reply.rawOutput)
        check receipt["source"].getStr()==url
        check receipt["provenance"].getStr()==CitableSnapshotProducerPrefix & ":web:httpFetch"
        check receipt["excerpt"].getStr()==remoteBody
        check receipt["contentSha256"].getStr()==computeContentSha256(remoteBody)
        let rev=store.latestRevision(url)
        check rev.isSome
        if rev.isSome:
          let got=store.getFragment(snapshotFragmentId(url),rev.get(),@["documentary"])
          check got.status==frsOk and remoteBody in got.content
        var localEntries=0
        for kind,path in walkDir(dir): inc localEntries
        check localEntries==0 # No local mirror in the actual agent workspace.
        check a.journal.indeterminateActions.len==0
      waitFor exercise()

    test "loopback exception cannot authorize a different network":
      expect ValueError:
        discard fixedHttpWebAcquireBackend("http://10.0.0.1/profile",allowLoopbackHttp=true)
      expect ValueError:
        discard fixedHttpWebAcquireBackend("http://127.0.0.1/profile?token=x",allowLoopbackHttp=true)
