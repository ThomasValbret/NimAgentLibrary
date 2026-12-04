## Calculator Tool - Recursive Descent Arithmetic Evaluator
## Supports +, -, *, /, %, ^ (right-associative), unary +/-, and nested parentheses.

import ../../utils/async_compat
import ../../utils/json_compat
import ../registry
import std/[math, strutils]

type
  CalcParser = object
    src: string
    pos: int

proc skipSpaces(p: var CalcParser) =
  while p.pos < p.src.len and p.src[p.pos] in {' ', '\t', '\r', '\n'}:
    inc p.pos

proc parseExpr(p: var CalcParser): float

proc parsePrimary(p: var CalcParser): float =
  p.skipSpaces()
  if p.pos >= p.src.len:
    raise newException(ValueError, "Unexpected end of expression")

  let ch = p.src[p.pos]
  if ch == '(':
    inc p.pos
    result = p.parseExpr()
    p.skipSpaces()
    if p.pos >= p.src.len or p.src[p.pos] != ')':
      raise newException(ValueError, "Missing closing parenthesis ')'")
    inc p.pos
    return result

  if ch in {'0' .. '9', '.'}:
    let start = p.pos
    var dotCount = 0
    while p.pos < p.src.len and p.src[p.pos] in {'0' .. '9', '.'}:
      if p.src[p.pos] == '.':
        inc dotCount
        if dotCount > 1:
          raise newException(ValueError, "Invalid numeric literal")
      inc p.pos
    let slice = p.src[start ..< p.pos]
    if slice == ".":
      raise newException(ValueError, "Invalid numeric literal '.'")
    return parseFloat(slice)

  raise newException(ValueError, "Unexpected character '" & $ch & "' at position " & $p.pos)

proc parseUnary(p: var CalcParser): float
proc parsePower(p: var CalcParser): float =
  let baseVal = p.parsePrimary()
  p.skipSpaces()
  if p.pos < p.src.len and p.src[p.pos] == '^':
    inc p.pos
    let expVal = p.parseUnary() # Right-associative: 2^3^2 == 2^(3^2) == 512
    return pow(baseVal, expVal)
  return baseVal

proc parseUnary(p: var CalcParser): float =
  p.skipSpaces()
  if p.pos < p.src.len and p.src[p.pos] == '+':
    inc p.pos
    return p.parseUnary()
  if p.pos < p.src.len and p.src[p.pos] == '-':
    inc p.pos
    return -p.parseUnary()
  return p.parsePower()

proc parseTerm(p: var CalcParser): float =
  result = p.parseUnary()
  while true:
    p.skipSpaces()
    if p.pos >= p.src.len:
      break
    let op = p.src[p.pos]
    if op == '*':
      inc p.pos
      result = result * p.parseUnary()
    elif op == '/':
      inc p.pos
      let denom = p.parseUnary()
      if denom == 0.0:
        raise newException(DivByZeroDefect, "Division by zero")
      result = result / denom
    elif op == '%':
      inc p.pos
      let denom = p.parseUnary()
      if denom == 0.0:
        raise newException(DivByZeroDefect, "Modulo by zero")
      result = result mod denom
    else:
      break

proc parseExpr(p: var CalcParser): float =
  result = p.parseTerm()
  while true:
    p.skipSpaces()
    if p.pos >= p.src.len:
      break
    let op = p.src[p.pos]
    if op == '+':
      inc p.pos
      result = result + p.parseTerm()
    elif op == '-':
      inc p.pos
      result = result - p.parseTerm()
    else:
      break

proc evaluateArithmetic*(expression: string): float =
  ## Evaluates a mathematical expression respecting operator precedence and parentheses.
  if expression.strip().len == 0:
    raise newException(ValueError, "Empty expression")
  var parser = CalcParser(src: expression, pos: 0)
  result = parser.parseExpr()
  parser.skipSpaces()
  if parser.pos < parser.src.len:
    raise newException(ValueError, "Unexpected trailing character '" & $parser.src[parser.pos] & "'")

llmTool "Perform arithmetic calculations safely with full operator precedence (+, -, *, /, %, ^), unary minus, and nested parentheses. Returns the numerical result as a string.", {tpSafe, tpReadOnly, tpNoNetwork}:
  proc calculator*(expression: string): Future[string] {.async.} =
    try:
      let val = evaluateArithmetic(expression)
      # Format cleanly if exact integer, otherwise float representation
      if classify(val) in {fcNan, fcInf, fcNegInf}:
        return "Error: Non-finite arithmetic result"
      return $val
    except DivByZeroDefect:
      return "Error: Division by zero"
    except CatchableError as e:
      return "Error: " & e.msg
