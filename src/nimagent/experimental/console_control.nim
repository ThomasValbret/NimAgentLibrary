## Optional control adapter. Does not import trace or the HTTP server.
import std/[json, monotimes, times]
import ./[console_contract, operator_link]
export console_contract

proc controlConsoleEndpoint*(id,label:string,link:OperatorLink,
    leaseMs=30_000):ConsoleEndpoint =
  if link==nil or leaseMs notin 1000..300_000:
    raise newException(ValueError,"Invalid control console configuration")
  var epoch:int64
  var deadline:MonoTime
  proc detach() =
    if epoch>0:
      link.disconnect(epoch)
      epoch=0
  proc tick() =
    if epoch>0 and getMonoTime()>=deadline: detach()
  proc renew() =
    deadline=getMonoTime()+initDuration(milliseconds=leaseMs)
  proc invoke(action:string,payload:JsonNode):JsonNode =
    tick()
    if action=="status": return %*{"occupied":epoch>0}
    if action=="connect":
      result=link.connect()
      epoch=result.consoleInteger("connection")
      renew()
      return
    if epoch==0 or payload.consoleInteger("connection")!=epoch:
      raise newException(ValueError,"Control connection expired")
    case action
    of "poll":
      result=link.poll(epoch,payload.consoleInteger("after"),limit=32)
      renew()
    of "submit":
      let frame=payload{"frame"}
      if frame==nil or frame.kind!=JObject or frame.consoleInteger("connection")!=epoch:
        raise newException(ValueError,"Invalid control frame")
      result=link.submit($frame)
      renew()
    of "disconnect":
      detach()
      result = %*{"disconnected":true}
    else: raise newException(ValueError,"Unknown control action")
  ConsoleEndpoint(id:id,label:label,kind:"control",invoke:invoke,tick:tick,detach:detach)
