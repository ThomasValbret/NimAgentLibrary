## Optional workspace OCR using the existing bounded native binary reader and
## provenance-aware PNG decoder. No default process runner or implicit grant.
import std/[os, json, strutils, sequtils]
import ../workspace/candidate
import ../context/ocr_chain
import ../utils/async_compat
import ../core/security
import ../tools/[registry, permissions]

type WorkspaceOcrAuthorization* = proc(relativePath:string):bool {.closure.}

proc workspaceOcrTool*(root:string,authorize:WorkspaceOcrAuthorization,
    engine:OcrEngine,language="eng",engineId="tesseract",
    maxBytes=DefaultOcrMaxBytes,maxPixels=DefaultOcrMaxPixels,
    maxTextBytes=DefaultOcrTextBytes):Tool =
  ## Fixed root, language and engine. The model supplies only a relative path.
  ## The trusted host authorizes exact file reads and provides the OCR engine.
  if authorize==nil or not root.isAbsolute or not dirExists(root) or
      symlinkExists(root) or maxBytes notin 1..16_777_216 or
      maxTextBytes notin 1..262144:
    raise newException(ValueError,"Explicit bounded workspace OCR policy required")
  let fixedRoot=expandFilename(root)
  let rootIdentity=getFileInfo(fixedRoot).id
  let decode=pngOcrDecoder(engine,language,engineId,maxBytes,maxPixels,maxTextBytes)
  proc action(args:JsonNode):Future[string] {.async.} =
    let path=args{"path"}.getStr()
    if path.len notin 1..4095 or not path.toLowerAscii().endsWith(".png"):
      return $(%*{"status":"unsupported_format","detail":"Workspace OCR accepts relative PNG pages; PDF rendering requires an explicit host decoder."})
    if path.isAbsolute or path.contains({'\\','\0','\r','\n','\t',':'}) or
        path.split('/').anyIt(it.len==0 or it.startsWith(".")):
      return $(%*{"status":"denied","detail":"Use an authorized workspace-relative PNG path."})
    try:
      if not authorize(path):
        return $(%*{"status":"denied","detail":"Workspace source not authorized."})
      if symlinkExists(fixedRoot) or getFileInfo(fixedRoot).id!=rootIdentity:
        return $(%*{"status":"denied","detail":"Workspace root identity changed."})
      let bytes=readWorkspaceBinary(fixedRoot,path,maxBytes)
      let decoded=decode(path,bytes)
      let newline=decoded.find('\n')
      if newline<0: raise newException(ValueError,"Missing OCR provenance")
      let metadata=parseJson(decoded["OCR_METADATA ".len..<newline])
      return $(%*{"status":"ok","text":decoded[newline+2..^1],
        "provenance":metadata,"verifiedTranscription":false})
    except CatchableError:
      return $(%*{"status":"failure","detail":"Authorized source could not be read or decoded within policy."})
  Tool(name:"ocrRead",owner:"workspace_ocr",
    description:"Read an authorized workspace-relative PNG page using host-selected OCR. Returns transcription and source digest, not a verified factual conclusion.",
    schema: %*{"type":"object","required":["path"],"additionalProperties":false,
      "properties":{"path":{"type":"string","maxLength":4095,"description":"Workspace-relative PNG path"}}},
    securityLevel:secStandard,
    permissions:{tpSafe,tpNoNetwork,tpReadOnly,tpWorkspaceOnly},
    action:action)
