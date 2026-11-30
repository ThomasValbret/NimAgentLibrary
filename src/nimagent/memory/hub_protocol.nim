## Neutral protocol for a remote memory hub (ex: Synaptex-DeepHub grammar).
## Separates protocol from HTTP transport and sync scheduling.
## Origine hub_backend.nim carried HTTP + health cache; those remain out of SDK
## (network client + operational residue → nimblue / host adapter).
import std/json

type
  HubActionRecord* = object
    timestamp*: float
    tool*: string
    target*: string
    args*: string
    resultSummary*: string
    objective*: string

  HubMemoryProtocol* = ref object of RootObj
    ## Transport-agnostic hub contract. No sockets here.

  HubHealthStatus* = enum
    hhsUnknown
    hhsAvailable
    hhsUnavailable

method hubHealth*(p: HubMemoryProtocol): HubHealthStatus {.base.} =
  hhsUnknown

method hubLogAction*(p: HubMemoryProtocol, rec: HubActionRecord) {.base.} =
  discard

method hubHasBeenDone*(p: HubMemoryProtocol, tool, target, args: string): bool {.base.} =
  false

method hubRecall*(p: HubMemoryProtocol, objective: string, limit: int = 5): seq[string] {.base.} =
  @[]

method hubSync*(p: HubMemoryProtocol) {.base.} =
  discard

method hubSaveMessages*(p: HubMemoryProtocol, agentName: string, data: JsonNode) {.base.} =
  discard

method hubLoadMessages*(p: HubMemoryProtocol, agentName: string): JsonNode {.base.} =
  newJNull()

## Postgres/pgvector and live HTTP hub sync are suspended (external deps):
## - postgres_vector needs db_connector + running PostgreSQL/pgvector
## - hub_backend needs HTTP client + reachable service
## Operational adapters belong outside this SDK package (nimblue / host).
const
  PostgresVectorSuspendedReason* =
    "postgres_vector requires db_connector + PostgreSQL/pgvector; not in Nim stdlib SDK"
  HubHttpSuspendedReason* =
    "hub HTTP transport/sync is host/nimblue operational residue; protocol only in SDK"
