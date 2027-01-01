## Transport-neutral registration contract for independently assembled console capabilities.
import std/[json, asyncdispatch]

type
  ConsoleEndpoint* = object
    id*, label*, kind*: string
    agentId*, transport*: string
    routeIndex*: int
    invokeAsync*: proc(action:string, payload:JsonNode):Future[JsonNode] {.closure.}
    invoke*: proc(action:string, payload:JsonNode):JsonNode {.closure.}
    start*: proc() {.closure.}
    tick*: proc() {.closure.}
    detach*: proc() {.closure.}

proc consoleInteger*(n:JsonNode,key:string):int64 =
  if n==nil or n.kind!=JObject or n{key}==nil or n[key].kind!=JInt:
    raise newException(ValueError,"Invalid console integer")
  result=n[key].getBiggestInt()
  if result<0 or result>9_007_199_254_740_991'i64:
    raise newException(ValueError,"Invalid console integer range")

proc tokenEquals*(a,b:string):bool =
  if a.len!=b.len: return false
  var diff=0
  for i in 0..<a.len: diff=diff or (ord(a[i]) xor ord(b[i]))
  diff==0

proc shallowJson*(body:string):bool =
  ## Bound nesting before recursive JSON parsing. The parser checks syntax.
  var depth=0
  var quoted,escaped=false
  for ch in body:
    if quoted:
      if escaped: escaped=false
      elif ch=='\\': escaped=true
      elif ch=='"': quoted=false
    elif ch=='"': quoted=true
    elif ch in {'{','['}:
      inc depth
      if depth>32: return false
    elif ch in {'}',']'}:
      dec depth
      if depth<0: return false
  depth==0 and not quoted
