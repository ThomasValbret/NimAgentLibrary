## Produce encoder inputs from the actual SDK extractor (never use gold labels).
import std/[json, os]
import nimagent/discovery/symbols
import nimagent/retrieval/hybrid

let root = if paramCount() == 1: paramStr(1) else: "."
let benchmark = parseFile(root / "tests/consumers/retrieval/questions.json")
var rows = newJArray()
for module in benchmark["corpus"]:
  let path = module.getStr
  # Match the frozen comparison population in ranking.nim.
  let adapter = nimSymbolAdapter(false)
  for item in adapter.extract(path, readFile(root / path)):
    let text = item.signatureText & (if item.docText.len > 0: "\n" & item.docText else: "")
    rows.add(%*{"file": path, "symbol": item.qualifiedName, "start": item.range.startLine,
      "end": max(item.range.endLine, item.docEndLine), "text": "passage: " & semanticText(item.qualifiedName, text)})
echo rows
