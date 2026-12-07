## Optional workspace OCR using the existing bounded native binary reader and
## provenance-aware PNG decoder. No default process runner or implicit grant.
import std/[os, json, strutils, sequtils, options, tempfiles]
import ../workspace/[candidate, types, runner]
import ../context/[ocr_chain, store_contract]
import ../utils/async_compat
import ../core/security
import ../tools/[registry, permissions]

type
  WorkspaceOcrAuthorization* = proc(relativePath:string):bool {.closure.}
  PdfPageRenderer* = proc(pdfBytes:string,page:int):string {.closure.}
    ## Host-selected bounded renderer; return PNG bytes for the requested page.
  PdfCommandApproval* = proc(inputPath:string,page:int):tuple[mandate:WorkspaceMandate,commandId:string] {.closure.}

proc approvedPdfPageRenderer*(approve:PdfCommandApproval,executable="pdftoppm",
    maxSide=3000,timeoutMs=30_000,maxOutputBytes=DefaultOcrMaxBytes):PdfPageRenderer =
  ## Trusted host approval binds a single page, fixed raster bound and exact
  ## staged input to the existing approved-command runner. No model shell.
  if approve==nil or executable.len==0 or maxSide notin 1..4000 or
      timeoutMs<=0 or maxOutputBytes notin 1..16_777_216:
    raise newException(ValueError,"Explicit bounded PDF renderer approval required")
  result=proc(pdfBytes:string,page:int):string =
    if page notin 1..1000 or pdfBytes.len notin 1..16_777_216 or
        not pdfBytes.startsWith("%PDF-"):
      raise newException(ValueError,"Invalid PDF source or page")
    let dir=createTempDir("nimagent-pdf-page-","")
    defer: removeDir(dir)
    let input=dir / "input.pdf"
    writeFile(input,pdfBytes)
    let args = @["-f",$page,"-l",$page,"-singlefile","-scale-to",$maxSide,"-png",input]
    let approved=approve(input,page)
    let found=findApprovedCommand(approved.mandate,approved.commandId)
    if found.isNone: raise newException(ValueError,"PDF renderer command not approved")
    let cmd=found.get()
    if cmd.executable!=executable or cmd.args!=args or cmd.timeoutMs<=0 or cmd.timeoutMs>timeoutMs:
      raise newException(ValueError,"PDF approval must bind exact page, scale, executable and input")
    let outcome=executeApprovedCommand(approved.mandate,approved.commandId,
      separateOutput=true,maxOutputBytes=maxOutputBytes)
    if outcome.launchFailed or outcome.timedOut or outcome.outputLimitExceeded or
        outcome.exitCode!=0 or not outcome.worktreeExclusiveVerified:
      raise newException(ValueError,"Approved PDF page rendering failed")
    return outcome.stdout

proc workspaceOcrTool*(root:string,authorize:WorkspaceOcrAuthorization,
    engine:OcrEngine,language="eng",engineId="tesseract",
    maxBytes=DefaultOcrMaxBytes,maxPixels=DefaultOcrMaxPixels,
    maxTextBytes=DefaultOcrTextBytes,pdfRenderer:PdfPageRenderer=nil,
    rendererId="",maxPdfPage=100):Tool =
  ## Fixed root, language and engine. The model supplies only a relative path.
  ## The trusted host authorizes exact file reads and provides the OCR engine.
  if authorize==nil or not root.isAbsolute or not dirExists(root) or
      symlinkExists(root) or maxBytes notin 1..16_777_216 or
      maxTextBytes notin 1..262144 or maxPdfPage notin 1..1000 or
      (pdfRenderer!=nil and (rendererId.strip().len==0 or rendererId.len>128)):
    raise newException(ValueError,"Explicit bounded workspace OCR policy required")
  let fixedRoot=expandFilename(root)
  let rootIdentity=getFileInfo(fixedRoot).id
  let decode=pngOcrDecoder(engine,language,engineId,maxBytes,maxPixels,maxTextBytes)
  proc action(args:JsonNode):Future[string] {.async.} =
    let path=args{"path"}.getStr()
    let isPdf=path.toLowerAscii().endsWith(".pdf")
    let page=args{"page"}.getInt(1)
    if path.len notin 1..4095 or (not path.toLowerAscii().endsWith(".png") and not isPdf) or
        (isPdf and pdfRenderer==nil):
      return $(%*{"status":"unsupported_format","detail":"PNG supported; PDF requires an explicit host renderer."})
    if page notin 1..maxPdfPage or (not isPdf and page!=1):
      return $(%*{"status":"denied","detail":"Page outside configured policy."})
    if path.isAbsolute or path.contains({'\\','\0','\r','\n','\t',':'}) or
        path.split('/').anyIt(it.len==0 or it.startsWith(".")):
      return $(%*{"status":"denied","detail":"Use an authorized workspace-relative PNG path."})
    try:
      if not authorize(path):
        return $(%*{"status":"denied","detail":"Workspace source not authorized."})
      if symlinkExists(fixedRoot) or getFileInfo(fixedRoot).id!=rootIdentity:
        return $(%*{"status":"denied","detail":"Workspace root identity changed."})
      let bytes=readWorkspaceBinary(fixedRoot,path,maxBytes)
      var raster=bytes
      if isPdf:
        if not bytes.startsWith("%PDF-"):
          return $(%*{"status":"failure","detail":"Invalid PDF header."})
        raster=pdfRenderer(bytes,page)
      let decoded=decode((if isPdf:path & ".png" else:path),raster)
      let newline=decoded.find('\n')
      if newline<0: raise newException(ValueError,"Missing OCR provenance")
      let metadata=parseJson(decoded["OCR_METADATA ".len..<newline])
      if isPdf:
        metadata["rasterSha256"]=metadata["sourceSha256"]
        metadata["sourceSha256"] = %computeContentSha256(bytes)
        metadata["path"] = %path
        metadata["page"] = %page
        metadata["renderer"] = %rendererId
      return $(%*{"status":"ok","text":decoded[newline+2..^1],
        "provenance":metadata,"verifiedTranscription":false})
    except CatchableError:
      return $(%*{"status":"failure","detail":"Authorized source could not be read or decoded within policy."})
  Tool(name:"ocrRead",owner:"workspace_ocr",
    description:"Read an authorized workspace-relative PNG page or PDF page if a host renderer is configured. Returns transcription and source digest, not a verified factual conclusion.",
    schema: %*{"type":"object","required":["path"],"additionalProperties":false,
      "properties":{"path":{"type":"string","maxLength":4095,"description":"Workspace-relative PNG or supported PDF path"},
        "page":{"type":"integer","minimum":1,"maximum":maxPdfPage}}},
    securityLevel:secStandard,
    permissions:{tpSafe,tpNoNetwork,tpReadOnly,tpWorkspaceOnly},
    action:action)
