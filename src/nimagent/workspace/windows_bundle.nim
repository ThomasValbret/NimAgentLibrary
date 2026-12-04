## Portable, bounded full-tree transfer for a Windows candidate.
## Digest binds bytes, not authorship, authority or a successful verifier.
import std/[algorithm, base64, json, sets, strutils, tables]
import ../utils/digest

const WindowsBundleMaxBytes* = 16*1024*1024
const WindowsBundleMaxEncoded* = 24*1024*1024

type
  WindowsSeedFile* = object
    path*: string
    content*: string
  WindowsCandidateBundle* = object
    baseCommit*: string
    files*: seq[WindowsSeedFile]

proc validateWindowsSeeds*(seeds:openArray[WindowsSeedFile],maxBytes:int) =
  ## Deliberately conservative portable relative names. No NT streams,
  ## DOS device aliases, .git, trailing dots/spaces or case collisions.
  if maxBytes<0 or seeds.len>4096:
    raise newException(ValueError,"Invalid Windows seed budget")
  var used=0
  var files,dirs=initHashSet[string]()
  var spellings=initTable[string,string]()
  for seed in seeds:
    if seed.content.len>maxBytes-used:
      raise newException(ValueError,"Windows seed bytes exceed bound")
    used+=seed.content.len
    if seed.path.len==0 or seed.path.len>240 or '\\' in seed.path:
      raise newException(ValueError,"Invalid relative Windows seed path")
    let parts=seed.path.split('/')
    var prefix = ""
    var spelling = ""
    for i,part in parts:
      let lower=part.toLowerAscii
      let stem=lower.split('.')[0]
      if part.len==0 or part.len>80 or part in [".",".."] or
          part.endsWith(".") or lower==".git" or
          not part.allCharsInSet({'a'..'z','A'..'Z','0'..'9','-','_','.'}) or
          stem in ["con","prn","aux","nul","conin$","conout$"] or
          (stem.len==4 and (stem.startsWith("com") or stem.startsWith("lpt")) and
            stem[3] in {'0'..'9'}):
        raise newException(ValueError,"Unsafe Windows seed name: " & seed.path)
      prefix.add((if prefix.len==0: "" else: "/") & lower)
      spelling.add((if spelling.len==0: "" else: "/") & part)
      if prefix in spellings and spellings[prefix]!=spelling:
        raise newException(ValueError,"Inconsistent case in Windows seed path")
      spellings[prefix]=spelling
      if i==parts.high:
        if prefix in files or prefix in dirs:
          raise newException(ValueError,"Duplicate or conflicting Windows seed path")
        files.incl(prefix)
      else:
        if prefix in files: raise newException(ValueError,"Windows seed parent is a file")
        dirs.incl(prefix)


proc validateWindowsBundle*(bundle:WindowsCandidateBundle) =
  if bundle.baseCommit.len notin [40,64] or
      not bundle.baseCommit.allCharsInSet({'0'..'9','a'..'f'}):
    raise newException(ValueError,"Bundle requires exact Git base commit")
  validateWindowsSeeds(bundle.files,WindowsBundleMaxBytes)

proc encodeWindowsBundle*(bundle:WindowsCandidateBundle):string =
  validateWindowsBundle(bundle)
  var files:seq[WindowsSeedFile]
  for file in bundle.files: files.add(file)
  files.sort(proc(a,b:WindowsSeedFile):int = cmp(a.path,b.path))
  var rows=newJArray()
  for file in files:
    rows.add(%*{"path":file.path,"bytes":base64.encode(file.content)})
  result = $(%*{"version":1,"base":bundle.baseCommit,"files":rows})
  if result.len>WindowsBundleMaxEncoded:
    raise newException(ValueError,"Encoded Windows bundle exceeds bound")

proc windowsBundleDigest*(bundle:WindowsCandidateBundle):string =
  sha256Hex(encodeWindowsBundle(bundle))

proc decodeWindowsBundle*(encoded,expectedDigest:string):WindowsCandidateBundle =
  ## The digest must come from the trusted host's chosen transfer receipt.
  ## Even a matching digest does not grant any write or publication mandate.
  if encoded.len>WindowsBundleMaxEncoded or expectedDigest.len!=64 or
      sha256Hex(encoded)!=expectedDigest:
    raise newException(ValueError,"Windows bundle size or digest differs")
  let node=parseJson(encoded)
  if node.kind!=JObject or node{"version"}.getInt!=1 or
      node{"files"}.isNil or node["files"].kind!=JArray or node["files"].len>4096:
    raise newException(ValueError,"Invalid Windows bundle schema")
  result.baseCommit=node{"base"}.getStr
  var remaining=WindowsBundleMaxBytes
  for row in node["files"]:
    if row.kind!=JObject or row{"path"}.isNil or row["path"].kind!=JString or
        row{"bytes"}.isNil or row["bytes"].kind!=JString:
      raise newException(ValueError,"Invalid Windows bundle entry")
    let bytes=base64.decode(row["bytes"].getStr)
    if bytes.len>remaining: raise newException(ValueError,"Windows bundle exceeds byte bound")
    remaining-=bytes.len
    result.files.add(WindowsSeedFile(path:row["path"].getStr,content:bytes))
  validateWindowsBundle(result)
  if encodeWindowsBundle(result)!=encoded:
    raise newException(ValueError,"Noncanonical Windows bundle")
