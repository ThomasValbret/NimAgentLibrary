## Independent installed readback, not a provider decision or source mutation.
import std/[options, os, strutils]
import nimagent/memory
let scope = projectMemoryScope("usage-corpus")
let notes = openMemory(paramStr(1) / "memory", @[scope])
let card = notes.readMemory(scope, "finding").get()
doAssert card.state == mcsCurrent and "Retention is 7 days [authority]" in card.text
doAssert card.revision != paramStr(2) and card.provenance.len == 1
let historical = notes.readMemory(scope, "finding", paramStr(2)).get()
doAssert not historical.isCurrentRevision and historical.text == "Retention is 30 days [authority]."
doAssert historical.provenance[0].requiredRevision != card.provenance[0].requiredRevision
let unrelated = openMemory(paramStr(1) / "memory", @[missionMemoryScope("unrelated")])
doAssert unrelated.searchMemory().len == 0
echo "PASS persisted finding, new provenance, old immutable revision, ungranted scope excluded"
