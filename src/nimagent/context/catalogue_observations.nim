## Host-only navigation observations. Never change selection, scope or model text.
import std/json
import ../utils/digest
import ./catalogue_forecast

type
  CatalogueNavigationRow* = object
    kind*: string
    fragmentDigest*, revisionDigest*, handleDigest*, pathDigest*: string
    startLine*, endLine*, byteOffset*: int
    features*: CatalogueSourceFeatures
    rankingMode*: CatalogueRankingMode
    rangeRead*: bool

proc navigationRow*(kind, fragmentId, revision, handle, relativePath: string,
    startLine, endLine, byteOffset: int): CatalogueNavigationRow =
  CatalogueNavigationRow(kind: kind, fragmentDigest: sha256Hex(fragmentId),
    revisionDigest: sha256Hex(revision), handleDigest: sha256Hex(handle),
    pathDigest: sha256Hex(relativePath), startLine: startLine, endLine: endLine,
    byteOffset: byteOffset)

proc rowJson*(row: CatalogueNavigationRow, reportIndex, ordinal: int): JsonNode =
  %*{"kind":row.kind, "fragment_id_sha256":row.fragmentDigest,
    "revision_sha256":row.revisionDigest, "handle_sha256":row.handleDigest,
    "path_sha256":row.pathDigest, "start_line":row.startLine,
    "end_line":row.endLine, "byte_offset":row.byteOffset,
    "report_index":reportIndex, "ordinal":ordinal,"range_read":row.rangeRead,
    "forecast_features":featureJson(row.features,row.rankingMode)}
