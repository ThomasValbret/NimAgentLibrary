## Opt-in HTTPS transport for Chiasme recipe-costs batches.
## Kept separate from `chiasme_costs` so Code Zero / posix subprocess code never
## links `httpclient` (avoids `signal` symbol clashes), matching `journal_http`.

import std/[httpclient, net, strutils]
import ./chiasme_costs

export chiasme_costs

proc httpCostsTransport*(
  url: string,
  headers: seq[(string, string)],
  body: string,
  timeoutMs: int
): tuple[code: int, body: string] =
  when defined(ssl):
    var sslCtx: SslContext = nil
    if url.toLowerAscii().startsWith("https://"):
      sslCtx = newContext()
    defer:
      if sslCtx != nil:
        sslCtx.destroyContext()
    let client = newHttpClient(timeout = max(100, timeoutMs), sslContext = sslCtx)
  else:
    let client = newHttpClient(timeout = max(100, timeoutMs))
  defer: client.close()
  var httpHeaders = newHttpHeaders()
  for (k, v) in headers:
    httpHeaders[k] = v
  let resp = client.request(url, httpMethod = HttpPost, body = body, headers = httpHeaders)
  return (int(resp.code), resp.body)

proc drainCostsQueueHttp*(
  queueDir: string,
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000
): tuple[sent: int, acked: int, failed: int] =
  drainCostsQueue(
    queueDir,
    endpoint = endpoint,
    writeToken = writeToken,
    timeoutMs = timeoutMs,
    transport = httpCostsTransport
  )

proc drainCostsQueueHttpCli*(queueDir: string = ""): int =
  let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultCostsQueueDir()
  let (sent, acked, failed) = drainCostsQueueHttp(q)
  echo "chiasme_costs drain: queue=" & q & " sent=" & $sent & " acked=" & $acked & " failed=" & $failed
  if failed > 0:
    return 1
  return 0
