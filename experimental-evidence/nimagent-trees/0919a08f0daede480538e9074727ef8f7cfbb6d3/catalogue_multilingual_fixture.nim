## Independent Nim fixture generator; no provider, process or SDK imports.
import std/strutils

const MultiRepairCases* = [
  "catalogue-code-repair-python-affine", "catalogue-code-repair-python-clamp",
  "catalogue-code-repair-python-floor", "catalogue-code-repair-python-divide",
  "catalogue-code-repair-python-modulo", "catalogue-code-repair-python-threshold",
  "catalogue-code-repair-typescript-affine", "catalogue-code-repair-javascript-affine",
  "catalogue-code-repair-rust-affine", "catalogue-code-repair-c-affine",
  "catalogue-code-repair-sql-affine", "catalogue-code-repair-python-clamp-mission",
  "catalogue-code-repair-javascript-affine-mission",
  "catalogue-code-repair-python-clamp-mission-report",
  "catalogue-code-repair-javascript-affine-mission-report",
  "catalogue-code-repair-python-clamp-mission-report-shell",
  "catalogue-code-repair-javascript-affine-mission-report-shell",
  "catalogue-code-repair-python-clamp-mission-report-delegate",
  "catalogue-code-repair-javascript-affine-mission-report-delegate",
  "catalogue-code-repair-python-clamp-mission-report-delegate-guided",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-guided",
  "catalogue-code-repair-python-clamp-mission-report-delegate-roomy",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-roomy",
  "catalogue-code-repair-python-clamp-mission-report-delegate-extended",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-extended",
  "catalogue-code-repair-python-threshold-mission-report"]
const MissionRepairCases* = ["catalogue-code-repair-python-clamp-mission",
  "catalogue-code-repair-javascript-affine-mission",
  "catalogue-code-repair-python-clamp-mission-report",
  "catalogue-code-repair-javascript-affine-mission-report",
  "catalogue-code-repair-python-clamp-mission-report-shell",
  "catalogue-code-repair-javascript-affine-mission-report-shell",
  "catalogue-code-repair-python-clamp-mission-report-delegate",
  "catalogue-code-repair-javascript-affine-mission-report-delegate",
  "catalogue-code-repair-python-clamp-mission-report-delegate-guided",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-guided",
  "catalogue-code-repair-python-clamp-mission-report-delegate-roomy",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-roomy",
  "catalogue-code-repair-python-clamp-mission-report-delegate-extended",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-extended",
  "catalogue-code-repair-python-threshold-mission-report"]
const ShellRepairCases* = ["catalogue-code-repair-python-clamp-mission-report-shell",
  "catalogue-code-repair-javascript-affine-mission-report-shell"]
const DelegateRepairCases* = ["catalogue-code-repair-python-clamp-mission-report-delegate",
  "catalogue-code-repair-javascript-affine-mission-report-delegate",
  "catalogue-code-repair-python-clamp-mission-report-delegate-guided",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-guided",
  "catalogue-code-repair-python-clamp-mission-report-delegate-roomy",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-roomy",
  "catalogue-code-repair-python-clamp-mission-report-delegate-extended",
  "catalogue-code-repair-javascript-affine-mission-report-delegate-extended"]
proc delegationProfile*(caseId: string): string =
  if caseId.endsWith("-delegate-guided"): "guided"
  elif caseId.endsWith("-delegate-roomy"): "roomy"
  elif caseId.endsWith("-delegate-extended"): "extended"
  else: ""

const MultiSubjects = ["amber", "birch", "cobalt", "dune", "elm", "frost",
  "garnet", "harbor", "iris", "juniper", "kite", "linden"]

proc multiVariant(caseId: string): tuple[lang,mode:string] =
  if caseId notin MultiRepairCases: raise newException(ValueError,"Unknown multilingual case")
  let parts = caseId["catalogue-code-repair-".len..^1].split('-')
  (parts[0],parts[1])

proc multiExtension*(caseId: string): string =
  case multiVariant(caseId).lang
  of "python": ".py"
  of "typescript": ".ts"
  of "javascript": ".js"
  of "rust": ".rs"
  of "c": ".c"
  of "sql": ".sql"
  else: raise newException(ValueError,"Unknown source language")

proc multiBody(lang,name,expr: string): string =
  case lang
  of "python": "def " & name & "(quantity: int) -> int:\n    return " & expr & "\n"
  of "typescript": "export function " & name & "(quantity: number): number {\n  return " & expr & ";\n}\n"
  of "javascript": "function " & name & "(quantity) {\n  return " & expr & ";\n}\n"
  of "rust": "pub fn " & name & "(quantity: i64) -> i64 {\n    " & expr & "\n}\n"
  of "c": "int " & name & "(int quantity) {\n  return " & expr & ";\n}\n"
  of "sql": "CREATE VIEW " & name & " AS\nSELECT quantity, " & expr & " AS result FROM inputs;\n"
  else: raise newException(ValueError,"Unknown source language")

proc multiExpression(mode: string,a,b,c:int): string =
  let x = "quantity * " & $a & " + " & $b
  case mode
  of "affine": x
  of "clamp": "min(" & x & ", " & $c & ")"
  of "floor": "max(" & x & ", " & $c & ")"
  of "divide": "(" & x & ") // " & $c
  of "modulo": "(" & x & ") % " & $c
  of "threshold": x & " if quantity >= " & $c & " else quantity"
  else: raise newException(ValueError,"Unknown repair operation")

proc multiValue(mode: string,q,a,b,c:int): int =
  let x = q*a+b
  case mode
  of "affine": x
  of "clamp": min(x,c)
  of "floor": max(x,c)
  of "divide": x div c
  of "modulo": x mod c
  of "threshold": (if q >= c: x else: q)
  else: raise newException(ValueError,"Unknown repair operation")

proc multiRule(mode,subject:string,a,b,c:int): string =
  result = subject & ": multiply by " & $a & ", then add " & $b
  result.add(case mode
  of "affine": "."
  of "clamp": ", capped at " & $c & "."
  of "floor": ", floored at " & $c & "."
  of "divide": ", then floor-divide by " & $c & "."
  of "modulo": ", then take remainder modulo " & $c & "."
  of "threshold": " when quantity >= " & $c & "; otherwise return quantity."
  else: raise newException(ValueError,"Unknown repair operation"))

proc checkExpr(lang:string,n:int): string =
  case lang
  of "python": "int(quantity == " & $n & ")"
  of "typescript","javascript": "quantity === " & $n & " ? 1 : 0"
  of "rust": "if quantity == " & $n & " { 1 } else { 0 }"
  of "sql": "quantity = " & $n
  of "c": "quantity == " & $n
  else: raise newException(ValueError,"Unknown source language")

proc multiRepairName*(caseId:string,index,repetition:int): string =
  let multiplier = if repetition mod 2 == 1: 7 else: 13
  "record_" & align($((multiplier*index + 17*(repetition-1)) mod 60),2,'0') & multiExtension(caseId)

proc multiRepairTargets*(caseId: string, repetition: int): seq[int] =
  let slots = if caseId in MissionRepairCases: @[7,2,5,9] else: @[7,2]
  for slot in slots: result.add((slot+5*((repetition-1) mod MultiSubjects.len)) mod MultiSubjects.len)

proc multiRepairFixture*(caseId:string,repetition:int,fixed=false): seq[tuple[name,body:string]] =
  let (lang,mode) = multiVariant(caseId)
  let targets = multiRepairTargets(caseId,repetition)
  var rules = "Dispatch policy (quantity is a nonnegative integer).\n"
  var checks = ""
  for i,subject in MultiSubjects:
    let (a,b,c) = (2+(i+repetition) mod 7,1+(i*3+repetition) mod 13,30+(i*7+repetition) mod 41)
    let buggy = not fixed and i in targets
    let expr = multiExpression(mode,a+ord(buggy),b+2*ord(buggy),c)
    result.add((multiRepairName(caseId,i,repetition),multiBody(lang,subject & "Dispatch",expr)))
    rules.add(multiRule(mode,subject,a,b,c) & "\n")
    checks.add(multiBody(lang,"check" & subject.capitalizeAscii & "Dispatch",checkExpr(lang,multiValue(mode,3,a,b,c))))
  for i in 0..<48:
    result.add((multiRepairName(caseId,i+MultiSubjects.len,repetition),multiBody(lang,"warehouseInventory" & align($i,2,'0'),$i)))
  result.add(("policy.txt",rules))
  result.add(("test_dispatch_contracts" & multiExtension(caseId),checks))
