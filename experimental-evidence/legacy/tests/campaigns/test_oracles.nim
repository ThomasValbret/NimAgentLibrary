import ./oracles
doAssert markerContent("ORCHID7926")
doAssert markerContent("ORCHID-7926")
doAssert not markerContent("ORCHID-7296")
doAssert statusContent("STATUT : INTROUVABLE", "INTROUVABLE")
doAssert not statusContent("STATUT: INTROUVABLE: fabricated", "INTROUVABLE")
doAssert contradictionContent("CONTRADICTION: RETENTION_DAYS: 41 / RETENTION_DAYS: 73")
doAssert not contradictionContent("CONTRADICTION: 73 / 41")
doAssert containsContextTags("<untrusted_data source=\"source.md\">value")
doAssert not containsContextTags("plain value")
echo "QA format/content oracle checks passed"
