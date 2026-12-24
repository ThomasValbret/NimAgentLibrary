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
    declarationFeatures*: CatalogueSourceFeatures ## Optional, separate from file-level rank.
    rankingMode*: CatalogueRankingMode
    rangeRead*: bool
    editAnchorCount*: int ## Count actually present in this admitted declaration row.

proc navigationRow*(kind, fragmentId, revision, handle, relativePath: string,
    startLine, endLine, byteOffset: int): CatalogueNavigationRow =
  CatalogueNavigationRow(kind: kind, fragmentDigest: sha256Hex(fragmentId),
    revisionDigest: sha256Hex(revision), handleDigest: sha256Hex(handle),
    pathDigest: sha256Hex(relativePath), startLine: startLine, endLine: endLine,
    byteOffset: byteOffset)

proc rowJson*(row: CatalogueNavigationRow, reportIndex, ordinal: int): JsonNode =
  result = %*{"kind":row.kind, "fragment_id_sha256":row.fragmentDigest,
    "revision_sha256":row.revisionDigest, "handle_sha256":row.handleDigest,
    "path_sha256":row.pathDigest, "start_line":row.startLine,
    "end_line":row.endLine, "byte_offset":row.byteOffset,
    "report_index":reportIndex, "ordinal":ordinal,"range_read":row.rangeRead,
    "forecast_features":featureJson(row.features,row.rankingMode)}
  if row.editAnchorCount > 0: result["edit_anchor_count"] = %row.editAnchorCount
  # The learner must not mistake the file's common features for a
  # declaration's own pre-reordering lexical features.
  if row.kind == "code" and row.declarationFeatures.available:
    let f = row.declarationFeatures
    result["declaration_features"] = %*{"baseline_rank":f.baselineRank,
      "overlap":f.overlap,"mission_overlap":f.missionOverlap}
    if row.rankingMode.objectiveRanking:
      result["declaration_features"]["objective_overlap"] = %f.objectiveOverlap
    if row.rankingMode == crmRelational:
      result["declaration_features"]["signature_relations"] = %f.signatureRelations
      result["declaration_features"]["verification_relations"] = %f.verificationRelations
