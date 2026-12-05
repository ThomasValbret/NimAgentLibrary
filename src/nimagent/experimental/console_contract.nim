## Transport-neutral registration contract for independently assembled console capabilities.
import std/json

type
  ConsoleEndpoint* = object
    id*, label*, kind*: string
    invoke*: proc(action:string, payload:JsonNode):JsonNode {.closure.}
    tick*: proc() {.closure.}
    detach*: proc() {.closure.}

proc consoleInteger*(n:JsonNode,key:string):int64 =
  if n==nil or n.kind!=JObject or n{key}==nil or n[key].kind!=JInt:
    raise newException(ValueError,"Invalid console integer")
  result=n[key].getBiggestInt()
  if result<0 or result>9_007_199_254_740_991'i64:
    raise newException(ValueError,"Invalid console integer range")
