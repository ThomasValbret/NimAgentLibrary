## Explicit optional diagnostic, not part of the SDK facade or runtime.
import std/[os,json]
import nimagent/diagnostics/neural_catalogue

if paramCount() != 2:
  quit("Usage: neural_catalogue_credit DATASET PROFILE_SHA256",2)
try:
  let file = paramStr(1)
  if getFileSize(file) notin 1'i64..8_388_608'i64:
    raise newException(ValueError,"Dataset size exceeds bound")
  echo pretty(reportJson(evaluateCredit(loadCreditDataset(readFile(file),paramStr(2)))))
except CatchableError as err:
  quit(err.msg,2)
