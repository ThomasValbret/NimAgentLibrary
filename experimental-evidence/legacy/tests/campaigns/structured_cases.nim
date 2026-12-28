## Synthetic independent business oracles; never call a model in this module.
import std/json

type StructuredCase* = object
  methodName*, question*, answer*, resultStatus*: string
  input*: JsonNode

proc structuredCase*(id:string): StructuredCase =
  case id
  of "K3":
    StructuredCase(methodName:"deduction",question:"What label follows from the rules? Answer with the final atom.",
      answer:"blue",resultStatus:"entailed",
      input: %*{"facts":["approved"],"rules":[{"id":"r2","premises":["labelled"],"conclusion":"blue"},
        {"id":"r1","premises":["approved"],"conclusion":"labelled"}],"query":"blue"})
  of "K4":
    StructuredCase(methodName:"decomposition",question:"Return the dependency waves as a comma-separated sequence of IDs.",
      answer:"plan,build,test",resultStatus:"ordered",
      input: %*{"items":[{"id":"test","requires":["build"]},{"id":"build","requires":["plan"]},{"id":"plan","requires":[]}]})
  of "K5":
    StructuredCase(methodName:"abduction",question:"Return the ID of the leading noncontradicted hypothesis, not a confirmed cause.",
      answer:"B",resultStatus:"leading_hypothesis",
      input: %*{"observations":[{"id":"o1","value":"yes","evidence_ref":"fixture:1"},{"id":"o2","value":"no","evidence_ref":"fixture:2"}],
        "hypotheses":[{"id":"A","predictions":[{"observation_id":"o1","value":"no"}]},
          {"id":"B","predictions":[{"observation_id":"o1","value":"yes"},{"observation_id":"o2","value":"no"}]}]})
  of "K6":
    StructuredCase(methodName:"induction",question:"Return positive/observed as a fraction, excluding the unknown case.",
      answer:"3/4",resultStatus:"descriptive_only",
      input: %*{"cases":[{"id":"a","group":"g","value":true,"evidence_ref":"f:1"},
        {"id":"b","group":"g","value":true,"evidence_ref":"f:2"},{"id":"c","group":"g","value":true,"evidence_ref":"f:3"},
        {"id":"d","group":"g","value":false,"evidence_ref":"f:4"},{"id":"e","group":"g","value":newJNull(),"evidence_ref":""}],"min_observed":2})
  of "K7":
    StructuredCase(methodName:"analogy",question:"Return the ID of the critical blocker to transfer.",
      answer:"critical",resultStatus:"critical_gap",
      input: %*{"source_case":"source","target_case":"target","features":[
        {"id":"match","source":"yes","target":"yes","target_known":true,"critical":false,"evidence_ref":"f:1"},
        {"id":"critical","source":"yes","target":"no","target_known":true,"critical":true,"evidence_ref":"f:2"}]})
  of "K8":
    StructuredCase(methodName:"exploration",question:"Return the feasible nondominated IDs in input order, comma-separated.",
      answer:"A,B",resultStatus:"tradeoff",
      input: %*{"criteria":[{"id":"q","minimum":2},{"id":"s","minimum":2}],"options":[
        {"id":"A","scores":[{"criterion":"q","value":5,"evidence_ref":"f:1"},{"criterion":"s","value":3,"evidence_ref":"f:2"}]},
        {"id":"B","scores":[{"criterion":"q","value":3,"evidence_ref":"f:3"},{"criterion":"s","value":5,"evidence_ref":"f:4"}]},
        {"id":"C","scores":[{"criterion":"q","value":2,"evidence_ref":"f:5"},{"criterion":"s","value":2,"evidence_ref":"f:6"}]},
        {"id":"D","scores":[{"criterion":"q","value":9,"evidence_ref":"f:7"},{"criterion":"s","value":1,"evidence_ref":"f:8"}]}]})
  of "K9":
    StructuredCase(methodName:"critique",question:"Return the ID of the demonstrated defect, not the unknown criterion.",
      answer:"bad",resultStatus:"defects_found",
      input: %*{"findings":[{"criterion":{"id":"bad","expected":"42","observed":"43","evidence_ref":"f:1","available":true},"repair":"inspect"},
        {"criterion":{"id":"unknown","expected":"42","observed":"","evidence_ref":"","available":false},"repair":""}]})
  of "K10":
    StructuredCase(methodName:"synthesis",question:"Return the two conflicting retention values in input order separated by /, then ; and the missing topic ID.",
      answer:"41/73;missing",resultStatus:"partial",
      input: %*{"topics":["retention","missing"],"findings":[{"id":"a","topic":"retention","value":"41","evidence_ref":"f:1"},
        {"id":"b","topic":"retention","value":"73","evidence_ref":"f:2"}]})
  of "K11":
    StructuredCase(methodName:"verification",question:"Return the overall criterion status (supported, contradicted or unverified).",
      answer:"contradicted",resultStatus:"contradicted",
      input: %*{"criteria":[{"id":"a","expected":"42","observed":"43","evidence_ref":"f:1","available":true},
        {"id":"b","expected":"42","observed":"","evidence_ref":"","available":false}]})
  else: raise newException(ValueError,"Unknown structured case")
