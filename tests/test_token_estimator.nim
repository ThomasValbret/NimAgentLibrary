## Lot C2: TokenEstimator — order of magnitude and monotonicity only.

import std/[unittest, strutils]
import ../src/nimagent/utils/token_estimator
import ../src/nimagent/messages

suite "TokenEstimator (C2)":
  let est = defaultTokenEstimator()

  test "default id is content-class-v2 and empty string is zero":
    check est.id == ContentClassEstimatorId
    check est.id == "content-class-v2"
    check est.estimateString("") == 0
    check est.estimateMessage(userMsg("")) == 4

  test "order of magnitude: non-empty ASCII sits between len/8 and len":
    let samples = @[
      "hello world",
      "proc add(a, b: int): int = a + b",
      "The quick brown fox jumps over the lazy dog.",
      "x".repeat(64),
      """{"name":"search","path":"/tmp/file.nim"}"""
    ]
    for s in samples:
      let n = est.estimateString(s)
      check n >= max(1, s.len div 8)
      check n <= s.len

  test "monotonicity: more content never lowers the estimate":
    var prefix = ""
    var prev = 0
    for chunk in ["alpha ", "beta_", "42 ", "\"lit\" ", "(){}; ", "CamelCaseId ", "more prose words here"]:
      prefix.add(chunk)
      let n = est.estimateString(prefix)
      check n >= prev
      prev = n
    let shortMsg = est.estimateMessage(userMsg("hi"))
    let longMsg = est.estimateMessage(userMsg("hi " & "word ".repeat(40)))
    check longMsg >= shortMsg

  test "named legacy fallback remains available and is not the default":
    let legacy = newLegacyCharDiv4TokenEstimator()
    check legacy.id == LegacyCharDiv4EstimatorId
    check defaultTokenEstimator().id != legacy.id
    check legacy.estimateString("abcdefgh") == 2

  test "external injection wraps a host proc without becoming default":
    var calls = 0
    let ext = newExternalTokenEstimator("host-stub", proc(text: string): int =
      inc calls
      text.len
    )
    check ext.id == "external:host-stub"
    check ext.estimateString("abcd") == 4
    check calls == 1
    check defaultTokenEstimator().id == ContentClassEstimatorId
