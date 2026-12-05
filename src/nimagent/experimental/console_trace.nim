## Optional read-only adapter. Does not import control or the HTTP server.
import std/json
import ./console_contract
import ../runtime/trace_feed
export console_contract

proc traceConsoleEndpoint*(id,label:string,feed:TraceFeed,
    maxBatchBytes=262144):ConsoleEndpoint =
  if feed==nil or maxBatchBytes notin 512..1_048_576:
    raise newException(ValueError,"Invalid trace console configuration")
  ConsoleEndpoint(id:id,label:label,kind:"trace",
    invoke:proc(action:string,payload:JsonNode):JsonNode =
      if action!="read": raise newException(ValueError,"Trace endpoint is read-only")
      feed.readTrace(consoleInteger(payload,"after"),limit=16,maxBatchBytes=maxBatchBytes))
