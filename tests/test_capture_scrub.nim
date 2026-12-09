## Red/green regression for production capture scrubber (no network, fake secrets only).
import std/[json, strutils, unittest]
import ../examples/capture_scrub

suite "capture scrub body":
  test "scrubs two sk- tokens and preserves neighboring text":
    let raw = """prefix sk-fakeAAA111tokenBBB mid sk-fakeCCC222tokenDDD suffix"""
    let scrubbed = scrubCaptureBody(raw)
    check scrubbed.find("sk-fakeAAA111tokenBBB") < 0
    check scrubbed.find("sk-fakeCCC222tokenDDD") < 0
    check scrubbed.startsWith("prefix ")
    check scrubbed.endsWith(" suffix")
    check " mid " in scrubbed
    check scrubbed.count("sk-<redacted>") == 2

  test "scrubs two Authorization lines with different cases":
    let raw = "Authorization: Bearer sk-fakeAUTH111\n" &
      "authorization: bearer sk-fakeAUTH222\n" &
      "Content-Type: application/json\n"
    let scrubbed = scrubCaptureBody(raw)
    check scrubbed.find("sk-fakeAUTH111") < 0
    check scrubbed.find("sk-fakeAUTH222") < 0
    check scrubbed.find("Bearer sk-fake") < 0
    check scrubbed.find("bearer sk-fake") < 0
    # Neighboring non-secret header intact.
    check "Content-Type: application/json" in scrubbed
    check scrubbed.count("Authorization: <redacted>") == 2

  test "body without patterns is unchanged":
    let raw = """{"model":"fixture-model","ok":true,"n":2}"""
    check scrubCaptureBody(raw) == raw


  test "ordinary task words and redaction markers survive":
    let text="task-decision task-specific task-specification sk-<redacted>"
    check scrubCaptureBody(text)==text
    check not hasUnredactedSkToken(text)
    check hasUnredactedSkToken("value=sk-fakeABC")
    check scrubCaptureBody("sk-fakeABC\\\"quoted")=="sk-<redacted>\\\"quoted"

  test "structured capture preserves JSON and embedded escaped arguments":
    let raw = %*{"arguments": $(%*{"id":"task-specification","value":"sk-fakeABC"}),
      "Authorization":"Bearer arbitrary-token","other":"intact"}
    let clean = parseJson(scrubCaptureBody(pretty(raw)))
    check clean["Authorization"].getStr=="<redacted>"
    let args=parseJson(clean["arguments"].getStr)
    check args["id"].getStr=="task-specification"
    check args["value"].getStr=="sk-<redacted>"
    check clean["other"].getStr=="intact"
    check not hasUnredactedSkToken($clean)
    check scrubCaptureNode(clean)==clean
