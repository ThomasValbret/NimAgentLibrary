## Async Compatibility Layer - Migration asyncdispatch → Chronos
## =============================================================================
##
## The maintained backend is the Nim 2.4 standard dispatcher.
import ../core/features

when defined(useChronos):
  {.fatal: "NimAgent: useChronos is unavailable (Chronos 4.4.1 callback effect contracts). Build without -d:useChronos for the supported standard backend.".}

elif NimAgentNoNetwork:
  ## Pure local/autonomous mode without HTTP client or network socket imports
  import std/[asyncdispatch, asyncfutures]
  export asyncdispatch, asyncfutures

else:
  ## asyncdispatch mode (legacy, during migration)
  import std/[asyncdispatch, asyncnet, httpclient, net]
  export asyncdispatch, asyncnet, httpclient, net

# Common exports
export Future, async, await

## =============================================================================
## Network Error Handling
## =============================================================================

type
  NetworkError* = object of CatchableError
    ## Uniform network error

proc raiseNetworkError*(msg: string) {.noreturn.} =
  ## Raises network error
  raise newException(NetworkError, msg)

## =============================================================================
## Compatibility tests
## =============================================================================

when isMainModule:
  echo "Async compat module loaded"
  echo "Mode: asyncdispatch"
