## Repro minimale — deadlock du test "authorized local transport".
## Points de contrôle pour identifier l'await qui gèle.
import std/[asyncdispatch, asynchttpserver, httpclient, json, strutils]
import nimagent

proc exercise() {.async.} =
  echo "A: démarrage"
  let server = newAsyncHttpServer()
  server.listen(Port(0), "127.0.0.1")
  defer: server.close()
  let base = "http://127.0.0.1:" & $server.getPort.uint16
  echo "B: serveur sur ", base
  var seen: seq[string]
  proc receive(req: Request) {.async, gcsafe.} =
    echo "R: requête reçue ", req.url.path
    seen.add(req.url.path)
    case req.url.path
    of "/allowed": await req.respond(Http200, "witness")
    of "/redirect": await req.respond(Http302, "", newHttpHeaders({"Location": base & "/forbidden"}))
    else: await req.respond(Http404, "")
  let fetch = httpFetchTool(allowPrivateNetworks = true)
  for path in ["/allowed", "/redirect"]:
    echo "C: itération ", path
    let accepted = server.acceptRequest(receive)
    var code = ""
    var status = 0
    var output = ""
    try:
      echo "D: fetch ", path, " en cours…"
      output = await fetch.action(%*{"url": base & path})
      echo "E: fetch ", path, " OK: ", output[0 ..< min(40, output.len)]
    except CatchableError as error:
      echo "F: fetch ", path, " a levé ", error.name, ": ", error.msg[0 ..< min(80, error.msg.len)]
      code = error.msg
    echo "G: avant await accepted (", path, ") — seen=", seen.repr
    await accepted
    echo "H: accept complété (", path, ")"
  echo "I: fin, seen=", seen.repr

waitFor exercise()
