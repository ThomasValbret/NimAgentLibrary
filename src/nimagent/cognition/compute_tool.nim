## Model-facing typed computation adapter. No new loop, I/O or evidence grant.
import std/[json, options]
from std/unicode import validateUtf8
import ../utils/async_compat
import ../tools/registry
import ../core/security
import ./[catalog, procedures]

const MaxCognitiveResultBytes* = 256 * 1024

proc fields(n: JsonNode, required: openArray[string]) =
  if n == nil or n.kind != JObject or n.len != required.len:
    raise newException(ValueError,"Expected exact cognitive object fields")
  for key in required:
    if not n.hasKey(key): raise newException(ValueError,"Missing cognitive field: " & key)

proc atom(n: JsonNode): string =
  if n == nil or n.kind != JString or n.getStr.len > MaxCognitiveAtomBytes or
      validateUtf8(n.getStr) != -1:
    raise newException(ValueError,"Expected bounded string")
  n.getStr

proc boolean(n: JsonNode): bool =
  if n == nil or n.kind != JBool: raise newException(ValueError,"Expected Boolean")
  n.getBool

proc integer(n: JsonNode): int =
  if n == nil or n.kind != JInt: raise newException(ValueError,"Expected exact integer")
  let value = n.getBiggestInt
  if value < BiggestInt(low(int)) or value > BiggestInt(high(int)):
    raise newException(ValueError,"Integer outside native range")
  int(value)

proc boundedRows(n: JsonNode): seq[JsonNode] =
  if n == nil or n.kind != JArray or n.len > MaxCognitiveItems:
    raise newException(ValueError,"Expected bounded array")
  n.getElems

proc strings(n: JsonNode): seq[string] =
  for item in boundedRows(n): result.add(atom(item))

proc criterion(n: JsonNode): CognitiveCriterion =
  fields(n,["id","expected","observed","evidence_ref","available"])
  CognitiveCriterion(id:atom(n["id"]),expected:atom(n["expected"]),
    observed:atom(n["observed"]),evidenceRef:atom(n["evidence_ref"]),
    available:boolean(n["available"]))

proc decodeCognitiveProcedure*(kind: CognitiveMethod, input: JsonNode): CognitiveProcedure =
  ## Exact shape and scalar types before the existing typed builders enforce
  ## identifiers, semantic invariants, nested collection and total byte bounds.
  if input == nil or input.kind != JObject:
    raise newException(ValueError,"Expected structured cognitive input")
  case kind
  of cgmDeduction:
    fields(input,["facts","rules","query"])
    var rules:seq[DeductionRule]
    for row in boundedRows(input["rules"]):
      fields(row,["id","premises","conclusion"])
      rules.add(DeductionRule(id:atom(row["id"]),premises:strings(row["premises"]),
        conclusion:atom(row["conclusion"])))
    deductionProcedure(strings(input["facts"]),rules,atom(input["query"]))
  of cgmDecomposition:
    fields(input,["items"])
    var dependencies:seq[DependencyItem]
    for row in boundedRows(input["items"]):
      fields(row,["id","requires"])
      dependencies.add(DependencyItem(id:atom(row["id"]),requires:strings(row["requires"])))
    decompositionProcedure(dependencies)
  of cgmAbduction:
    fields(input,["observations","hypotheses"])
    var observations:seq[CognitiveObservation]
    var hypotheses:seq[CognitiveHypothesis]
    for row in boundedRows(input["observations"]):
      fields(row,["id","value","evidence_ref"])
      observations.add(CognitiveObservation(id:atom(row["id"]),value:atom(row["value"]),
        evidenceRef:atom(row["evidence_ref"])))
    for row in boundedRows(input["hypotheses"]):
      fields(row,["id","predictions"])
      var predictions:seq[CognitivePrediction]
      for prediction in boundedRows(row["predictions"]):
        fields(prediction,["observation_id","value"])
        predictions.add(CognitivePrediction(observationId:atom(prediction["observation_id"]),
          value:atom(prediction["value"])))
      hypotheses.add(CognitiveHypothesis(id:atom(row["id"]),predictions:predictions))
    abductionProcedure(observations,hypotheses)
  of cgmInduction:
    fields(input,["cases","min_observed"])
    var cases:seq[InductionCase]
    for row in boundedRows(input["cases"]):
      fields(row,["id","group","value","evidence_ref"])
      let value = if row["value"].kind == JNull: none(bool) else: some(boolean(row["value"]))
      cases.add(InductionCase(id:atom(row["id"]),group:atom(row["group"]),
        value:value,evidenceRef:atom(row["evidence_ref"])))
    inductionProcedure(cases,integer(input["min_observed"]))
  of cgmAnalogy:
    fields(input,["source_case","target_case","features"])
    var features:seq[AnalogyFeature]
    for row in boundedRows(input["features"]):
      fields(row,["id","source","target","target_known","critical","evidence_ref"])
      features.add(AnalogyFeature(id:atom(row["id"]),sourceValue:atom(row["source"]),
        targetValue:atom(row["target"]),targetKnown:boolean(row["target_known"]),
        critical:boolean(row["critical"]),evidenceRef:atom(row["evidence_ref"])))
    analogyProcedure(atom(input["source_case"]),atom(input["target_case"]),features)
  of cgmExploration:
    fields(input,["criteria","options"])
    var criteria:seq[ExplorationCriterion]
    var candidates:seq[ExplorationOption]
    for row in boundedRows(input["criteria"]):
      fields(row,["id","minimum"])
      criteria.add(ExplorationCriterion(id:atom(row["id"]),minimum:integer(row["minimum"])))
    for row in boundedRows(input["options"]):
      fields(row,["id","scores"])
      var scores:seq[ExplorationScore]
      for score in boundedRows(row["scores"]):
        fields(score,["criterion","value","evidence_ref"])
        scores.add(ExplorationScore(criterionId:atom(score["criterion"]),
          value:integer(score["value"]),evidenceRef:atom(score["evidence_ref"])))
      candidates.add(ExplorationOption(id:atom(row["id"]),scores:scores))
    explorationProcedure(criteria,candidates)
  of cgmCritique:
    fields(input,["findings"])
    var findings:seq[CritiqueFinding]
    for row in boundedRows(input["findings"]):
      fields(row,["criterion","repair"])
      findings.add(CritiqueFinding(criterion:criterion(row["criterion"]),repair:atom(row["repair"])))
    critiqueProcedure(findings)
  of cgmSynthesis:
    fields(input,["topics","findings"])
    var findings:seq[SynthesisFinding]
    for row in boundedRows(input["findings"]):
      fields(row,["id","topic","value","evidence_ref"])
      findings.add(SynthesisFinding(id:atom(row["id"]),topic:atom(row["topic"]),
        value:atom(row["value"]),evidenceRef:atom(row["evidence_ref"])))
    synthesisProcedure(strings(input["topics"]),findings)
  of cgmVerification:
    fields(input,["criteria"])
    var criteria:seq[CognitiveCriterion]
    for row in boundedRows(input["criteria"]): criteria.add(criterion(row))
    verificationProcedure(criteria)
  else: raise newException(ValueError,"Method has no structured computation")

proc parseMethod(name: string): CognitiveMethod =
  for kind in executableCognitiveMethods():
    if $kind == name: return kind
  raise newException(ValueError,"Unknown structured method")

proc computeCognitiveCall*(allowed: set[CognitiveMethod], args: JsonNode): JsonNode =
  ## Host primitive: a bounded, atomic computation. References and values
  ## supplied by the caller are unverified labels, not authenticated evidence.
  try:
    fields(args,["method","input"])
    let kind = parseMethod(atom(args["method"]))
    if kind notin allowed:
      return %*{"status":"denied","reason":"method_not_allowed"}
    let spec = decodeCognitiveProcedure(kind,args["input"])
    result = computeCognitiveResult(spec)
    result["status"] = %"computed"
    result["premise_trust"] = %"caller_supplied_unverified"
    result["independent_verification"] = %false
    if ($result).len > MaxCognitiveResultBytes:
      return %*{"status":"result_limit","method": $kind}
  except ValueError as err:
    return %*{"status":"invalid_input","reason":err.msg}

proc inputShape(kind: CognitiveMethod): string =
  case kind
  of cgmDeduction: "{facts:[string],rules:[{id,premises:[string],conclusion}],query}"
  of cgmDecomposition: "{items:[{id,requires:[string]}]}"
  of cgmAbduction: "{observations:[{id,value,evidence_ref}],hypotheses:[{id,predictions:[{observation_id,value}]}]}"
  of cgmInduction: "{cases:[{id,group,value:bool|null,evidence_ref}],min_observed:int}"
  of cgmAnalogy: "{source_case,target_case,features:[{id,source,target,target_known:bool,critical:bool,evidence_ref}]}"
  of cgmExploration: "{criteria:[{id,minimum:int}],options:[{id,scores:[{criterion,value:int,evidence_ref}]}]}"
  of cgmCritique: "{findings:[{criterion:{id,expected,observed,evidence_ref,available:bool},repair}]}"
  of cgmSynthesis: "{topics:[string],findings:[{id,topic,value,evidence_ref}]}"
  of cgmVerification: "{criteria:[{id,expected,observed,evidence_ref,available:bool}]}"
  else: ""

proc cognitiveComputeTool*(allowed: set[CognitiveMethod]): Tool =
  let methods = allowed * executableCognitiveMethods()
  if methods == {}: raise newException(ValueError,"No executable cognitive method")
  var names:seq[string]
  var description = "Run a finite cognitive calculation on structured inputs. All fields required, strings unless typed below. Use only supplied premises; references are unverified labels, not proof. No source acquisition or repair execution. Empty strings for unavailable observations/evidence or absent repair. Shapes by method:"
  for kind in methods:
    names.add($kind)
    description.add("\n" & $kind & ": " & inputShape(kind))
  Tool(name:CognitiveComputeToolName,owner:CognitiveComputeOwner,description:description,
    schema: %*{"type":"object","additionalProperties":false,"required":["method","input"],
      "properties":{"method":{"type":"string","enum":names},"input":{"type":"object"}}},
    securityLevel:secNone,permissions:{tpReadOnly,tpNoNetwork},
    action:proc(args:JsonNode):Future[string] {.async.} =
      return $computeCognitiveCall(methods,args))
