## DEM-6: stdlib Markdown/text document reader (no pandoc).
import std/[os, json, strutils, unittest, asyncdispatch]
import ../src/nimagent/tools/registry
import ../src/nimagent/optional_tools

suite "Optional doc reader (DEM-6)":
  let fixtureRoot = "tests/fixtures/optional_tools/docs"

  test "reads Markdown fixture":
    let raw = readDocumentText(fixtureRoot / "sample.md")
    let node = parseJson(raw)
    check node["status"].getStr == "ok"
    check "Hello from DEM-6" in node["payload"].getStr

  test "empty document yields empty_result":
    let raw = readDocumentText(fixtureRoot / "empty.txt")
    check parseJson(raw)["status"].getStr == "empty_result"

  test "unsupported PDF path is denied without calling pandoc":
    let raw = readDocumentText(fixtureRoot / "report.pdf")
    let node = parseJson(raw)
    check node["status"].getStr == "denied"
    check "pandoc" in node["detail"].getStr.toLowerAscii

  test "tool registration and invoke":
    let reg = newToolRegistry()
    reg.register(readAnyDocumentTool())
    let outp = waitFor reg.invokeToolRaw("readAnyDocument",
      $(%*{"path": fixtureRoot / "sample.md"}))
    check parseJson(outp)["status"].getStr == "ok"
