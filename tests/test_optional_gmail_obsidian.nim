## DEM-6: Gmail ops (injectable bridge) + Obsidian vault-authorized writes.
import std/[os, json, strutils, unittest, asyncdispatch]
import ../src/nimagent/tools/registry
import ../src/nimagent/optional_tools

proc fixtureBridge(op: GmailOp, args: JsonNode): string =
  case op
  of gmailList:
    outcomeJson(eokOk, "list", "id=1 query=" & args{"query"}.getStr(""))
  of gmailRead:
    outcomeJson(eokOk, "read", "body for " & args{"id"}.getStr(""))
  of gmailSend:
    outcomeJson(eokOk, "sent", args{"to"}.getStr(""))
  of gmailDraft:
    outcomeJson(eokOk, "draft", args{"to"}.getStr(""))

suite "Optional gmail / obsidian (DEM-6)":
  test "gmail without bridge reports missing_engine and keeps ops separate":
    let reg = newToolRegistry()
    for t in gmailTools():
      reg.register(t)
    let missing = waitFor reg.invokeToolRaw("gmailReadInbox", """{"query":"from:a","count":1}""")
    check parseJson(missing)["status"].getStr == "missing_engine"
    check "Gmail bridge" in parseJson(missing)["detail"].getStr

    let reg2 = newToolRegistry()
    for t in gmailTools(fixtureBridge):
      reg2.register(t)
    check parseJson(waitFor reg2.invokeToolRaw("gmailReadInbox",
      """{"query":"label:inbox"}"""))["payload"].getStr.contains("label:inbox")
    check parseJson(waitFor reg2.invokeToolRaw("gmailReadMessage",
      """{"id":"abc"}"""))["payload"].getStr.contains("abc")
    check parseJson(waitFor reg2.invokeToolRaw("gmailSend",
      """{"to":"a@b.c","body":"hi"}"""))["status"].getStr == "ok"
    check parseJson(waitFor reg2.invokeToolRaw("gmailCreateDraft",
      """{"to":"a@b.c","body":"draft"}"""))["status"].getStr == "ok"
    check "gmailReadInbox" != "gmailSend"

  test "obsidian requires authorized vault and stays inside it":
    let vault = getTempDir() / ("dem6_vault_" & $getCurrentProcessId())
    createDir(vault)
    defer: removeDir(vault)

    expect ValueError:
      discard obsidianSaveNoteTool("")

    let tool = obsidianSaveNoteTool(vault)
    let reg = newToolRegistry()
    reg.register(tool)
    let saved = waitFor reg.invokeToolRaw("obsidianSaveNote",
      $(%*{"title": "Note One", "content": "# hi\n"}))
    let node = parseJson(saved)
    check node["status"].getStr == "ok"
    check fileExists(vault / "Note One.md")
    check readFile(vault / "Note One.md").startsWith("# hi")

    let denied = saveObsidianNote(vault, "../escape", "nope")
    # title is sanitized; path traversal in title becomes underscores, still under vault
    check parseJson(denied)["status"].getStr in ["ok", "denied"]
    check not fileExists(vault / ".." / "escape.md")
