## nimagent - Standalone HTTP Transport for `usage_costs`
## ======================================================
## Opt-in module (`import nimagent/runtime/usage_costs_http`), modeled after
## `nimagent/runtime/journal_http`.
## NOT imported by `nimagent/runtime/usage_costs` or `nimagent` by default, so
## agents and POSIX subprocess code that do not import this module never link
## `httpclient` (avoiding `signal` symbol clashes).
##
## Respects `-d:nimagentNoNetwork` and `-d:nimagentMinimal`: when either flag is
## defined, `std/httpclient` and `std/net` are omitted at compile time so offline
## and minimal builds never pull in network or SSL units.


import ../core/features
import std/strutils
when not NimAgentNoNetwork and not defined(nimagentMinimal):
  import std/[httpclient, net]
import ./usage_costs

export usage_costs

proc httpUsageCostsTransport*(
  url: string,
  headers: seq[(string, string)],
  body: string,
  timeoutMs: int
): tuple[code: int, body: string] =
  when NimAgentNoNetwork or defined(nimagentMinimal):
    discard url
    discard headers
    discard body
    discard timeoutMs
    return (
      0,
      "usage_costs HTTP transport disabled at compile time (-d:nimagentNoNetwork or -d:nimagentMinimal)"
    )
  else:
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

proc drainUsageCostsQueueHttp*(
  queueDir: string,
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000
): tuple[sent: int, acked: int, failed: int, diagnostics: seq[string]] =
  drainUsageCostsQueue(
    queueDir,
    endpoint = endpoint,
    writeToken = writeToken,
    timeoutMs = timeoutMs,
    transport = httpUsageCostsTransport
  )

proc drainUsageCostsQueueHttpCli*(queueDir: string = "", endpoint: string = ""): int =
  let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultUsageCostsQueueDir()
  let (sent, acked, failed, diagnostics) = drainUsageCostsQueueHttp(q, endpoint = endpoint)
  echo "usage_costs drain: queue=" & q & " sent=" & $sent & " acked=" & $acked & " failed=" & $failed
  for d in diagnostics:
    echo "  diag: " & d
  if failed > 0:
    return 1
  return 0
