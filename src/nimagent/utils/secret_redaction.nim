## Shared bounded-pattern scrubber for diagnostic capture and trace inspection.
## Not a comprehensive secret detector. Preserve valid JSON by redacting values.
import std/[json, strutils]

const SkRedactionMarker* = "sk-<redacted>"
const tokenChars = {'a'..'z','A'..'Z','0'..'9','_','-'}
const wordChars = {'a'..'z','A'..'Z','0'..'9','_'}

proc nextSkSpan(text:string, start:int):tuple[first,last:int] =
  var cursor=start
  while cursor<text.len:
    let i=text.find("sk-",cursor)
    if i<0: break
    cursor=i+3
    if i>0 and text[i-1] in wordChars: continue
    var stop=i+3
    while stop<text.len and text[stop] in tokenChars: inc stop
    if stop>i+3: return (i,stop)
  (-1,-1)

proc hasUnredactedSkToken*(text:string):bool =
  nextSkSpan(text,0).first>=0

proc redactSkTokens*(text:string):string =
  var cursor=0
  while cursor<text.len:
    let span=nextSkSpan(text,cursor)
    if span.first<0:
      result.add(text[cursor..<text.len])
      break
    result.add(text[cursor..<span.first])
    result.add(SkRedactionMarker)
    cursor=span.last

proc scrubCaptureText*(text:string):string =
  result=redactSkTokens(text)
  var cursor=0
  while cursor<result.len:
    let i=result.toLowerAscii.find("authorization",cursor)
    if i<0: break
    cursor=i+"authorization".len
    if i>0 and result[i-1] in wordChars: continue
    var colon=cursor
    while colon<result.len and result[colon] in {' ','\t'}: inc colon
    if colon>=result.len or result[colon] notin {':','='}: continue
    var stop=colon+1
    while stop<result.len and result[stop] notin {'\n','\r'}: inc stop
    const replacement="Authorization: <redacted>"
    result=result[0..<i] & replacement & result[stop..<result.len]
    cursor=i+replacement.len

proc scrubCaptureNode*(node:JsonNode, embeddedDepth=0):JsonNode =
  if node==nil: return newJNull()
  case node.kind
  of JString:
    let value=node.getStr
    let stripped=value.strip
    if embeddedDepth<4 and stripped.len>0 and stripped[0] in {'{','['}:
      try:
        let parsed=parseJson(value)
        let clean=scrubCaptureNode(parsed,embeddedDepth+1)
        if clean!=parsed: return %($clean)
        return %value
      except JsonParsingError: discard
    result = %scrubCaptureText(value)
  of JObject:
    result=newJObject()
    for key,value in node:
      let cleanKey=redactSkTokens(key)
      if result.hasKey(cleanKey):
        raise newException(ValueError,"Redacted diagnostic keys collide")
      result[cleanKey]=if key.toLowerAscii=="authorization": %"<redacted>"
                       else: scrubCaptureNode(value,embeddedDepth)
  of JArray:
    result=newJArray()
    for value in node: result.add(scrubCaptureNode(value,embeddedDepth))
  else: result=node.copy()

proc scrubCaptureBody*(text:string):string =
  ## JSON is processed before serialization; raw bodies retain the legacy
  ## header/token treatment without crossing a quote or escape boundary.
  let stripped=text.strip
  if stripped.len>0 and stripped[0] in {'{','['}:
    try:
      let parsed=parseJson(text)
      let clean=scrubCaptureNode(parsed)
      if clean==parsed: return text
      return $clean
    except JsonParsingError: discard
  scrubCaptureText(text)
