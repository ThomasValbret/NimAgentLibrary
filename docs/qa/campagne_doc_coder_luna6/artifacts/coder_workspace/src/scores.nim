import std/[json, os, strutils]

const ScoreFile* = "scores.json"

proc loadScores*(): seq[int] =
  if not fileExists(ScoreFile): return @[]
  try:
    let node = parseFile(ScoreFile)
    for item in node:
      result.add(item.getInt)
  except CatchableError:
    result = @[]

proc saveScore*(score: int) =
  var scores = loadScores()
  scores.add(score)
  scores.sort(proc(a, b: int): int = cmp(b, a))
  if scores.len > 10: scores.setLen(10)
  var node = newJArray()
  for value in scores: node.add(%value)
  writeFile(ScoreFile, $node & "\n")

proc highScores*(): seq[int] = loadScores()
