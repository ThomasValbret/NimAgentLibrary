## Time Tool - Timestamp Utility
## Provides accurate local and UTC timestamps for logs, reports, and scheduling.

import ../../utils/async_compat
import ../../utils/json_compat
import ../registry
import std/times

llmTool "Get the current date and time. Supported formats: ISO8601 (default), RFC2822 (UTC/GMT), Unix, Date, Time.", {tpSafe, tpReadOnly, tpNoNetwork}:
  proc timeNow*(format: string = "ISO8601"): Future[string] {.async.} =
    let current = now()
    case format
    of "ISO8601":
      return current.format("yyyy-MM-dd'T'HH:mm:sszzz")
    of "RFC2822":
      return current.utc.format("ddd, dd MMM yyyy HH:mm:ss 'GMT'")
    of "Unix":
      return $current.toTime().toUnix()
    of "Date":
      return current.format("yyyy-MM-dd")
    of "Time":
      return current.format("HH:mm:ss")
    else:
      return current.format("yyyy-MM-dd HH:mm:ss")
