## Durable, host-owned receipts over the existing scoped immutable source store.
## Included after both qualified compiler variants. No raw inputs, callbacks,
## model history, new database, automatic restoration or runtime authority.

const CompilationReceiptPrefix = "compiled-qualification-"
const CompilationReceiptSchema = "nimagent.compilation_qualification/1"

proc openCompilationRegistry*(dir:string,scope:MemoryScope):CompilationRegistry =
  ## Explicit opt-in; the directory may be separate from procedural memory.
  CompilationRegistry(memory:openMemory(dir,@[scope]),scope:scope)

proc digestValid(s:string):bool =
  s.len==64 and s.allCharsInSet(HexDigits)

proc receiptRefValid(s:string):bool =
  s.startsWith(CompilationReceiptPrefix) and
    s.len==CompilationReceiptPrefix.len+64 and
    digestValid(s[CompilationReceiptPrefix.len..^1])

proc receiptUri(r:CompilationRegistry,reference:string):string =
  if r==nil or not receiptRefValid(reference):
    raise newException(ValueError,"Invalid compilation receipt reference")
  "memory://" & memoryScopeName(r.scope) & "/source/" & reference

proc readReceipt(r:CompilationRegistry,reference:string):Option[string] =
  let uri=r.receiptUri(reference)
  let view=r.memory.memorySourceContextStore(r.scope)
  let rd=view.getFragment("memory-source:" & sha256Hex(uri),
    allowedScopes= @[memoryScopeName(r.scope)])
  if rd.status!=frsOk: return none(string)
  if rd.meta.sourceUri!=uri or rd.returnedRange.hasMore or rd.content.len notin 1..65536 or
      reference!=CompilationReceiptPrefix & sha256Hex(rd.content):
    raise newException(ValueError,"Compilation receipt integrity mismatch")
  some(rd.content)

proc receiptCurrent(b:CompilationReceiptBinding):bool =
  if b.registry==nil: return b.reference.len==0 # legacy ephemeral qualification
  try: b.registry.readReceipt(b.reference).isSome
  except CatchableError: false

proc qualificationReference*(q:QualifiedCompiledProcedure):string =
  if q==nil: raise newException(ValueError,"Missing compilation qualification")
  q.binding.reference

proc qualificationReference*(q:QualifiedCompiledFlow):string =
  if q==nil: raise newException(ValueError,"Missing flow qualification")
  q.binding.reference

proc ensureScope(r:CompilationRegistry,c:CompiledProcedureCandidate) =
  if r==nil or c==nil or memoryScopeName(r.scope)!=proceduralScopeName(c.memory):
    raise newException(ValueError,"Compilation receipt scope mismatch")

proc ensureSource(c:CompiledProcedureCandidate) =
  let p=c.memory.inspectProcedure(c.skill.id)
  if p.isNone or p.get().state!=psPromoted or p.get().revision!=c.skill.revision:
    raise newException(ValueError,"Compiled source is no longer current")

proc witnessJson(w:CompilationCaseWitness):JsonNode =
  %*{"case":w.caseDigest,"status": $w.status,"actions":w.actions,"inferences":w.inferences,
    "baselineActions":w.baselineActions,"baselineInferences":w.baselineInferences,
    "baselinePassed":w.baselinePassed,"baselineProof":w.baselineProofDigest,
    "finalProof":w.finalProofDigest,"transitions":w.transitions,"stopCode":w.stopCode}

proc receiptBody(r:CompilationRegistry,c:CompiledProcedureCandidate,kind,fingerprint:string,
    witnesses:seq[CompilationCaseWitness]):string =
  ensureScope(r,c)
  var rows=newJArray()
  for w in witnesses: rows.add(witnessJson(w))
  $(%*{"schema":CompilationReceiptSchema,"kind":kind,
    "scope":memoryScopeName(r.scope),"sourceId":c.skill.id,
    "sourceRevision":c.skill.revision,"contractId":c.contract.id,
    "fingerprint":fingerprint,"cases":rows})

proc readInt(n:JsonNode,key:string,lo,hi:int):int =
  if n{key}==nil or n[key].kind!=JInt or
      n[key].getBiggestInt() notin lo.int64..hi.int64:
    raise newException(ValueError,"Invalid qualification count")
  n[key].getInt()

proc readString(n:JsonNode,key:string):string =
  if n{key}==nil or n[key].kind!=JString:
    raise newException(ValueError,"Missing qualification string")
  n[key].getStr()

proc decodeWitness(n:JsonNode,ceiling:int):CompilationCaseWitness =
  if n.kind!=JObject or n.len!=11:
    raise newException(ValueError,"Malformed compilation case")
  result.caseDigest=readString(n,"case")
  if not digestValid(result.caseDigest): raise newException(ValueError,"Invalid case digest")
  case readString(n,"status")
  of "crCompleted": result.status=crCompleted
  of "crRefused": result.status=crRefused
  of "crStopped": result.status=crStopped
  else: raise newException(ValueError,"Invalid compilation case status")
  result.actions=readInt(n,"actions",0,ceiling)
  result.inferences=readInt(n,"inferences",0,0)
  result.baselineActions=readInt(n,"baselineActions",-1,1000000)
  result.baselineInferences=readInt(n,"baselineInferences",-1,1000000)
  if n{"baselinePassed"}==nil or n["baselinePassed"].kind!=JBool:
    raise newException(ValueError,"Invalid baseline verdict")
  result.baselinePassed=n["baselinePassed"].getBool()
  result.baselineProofDigest=readString(n,"baselineProof")
  result.finalProofDigest=readString(n,"finalProof")
  result.stopCode=readString(n,"stopCode")
  if result.stopCode.len>128 or n{"transitions"}==nil or n["transitions"].kind!=JArray or
      n["transitions"].len>ceiling:
    raise newException(ValueError,"Invalid qualification trace")
  for edge in n["transitions"]:
    if edge.kind!=JString or not validLabel(edge.getStr()):
      raise newException(ValueError,"Invalid transition witness")
    result.transitions.add(edge.getStr())
  if result.status==crCompleted:
    if result.actions==0 or result.stopCode.len!=0 or
        not digestValid(result.baselineProofDigest) or not digestValid(result.finalProofDigest):
      raise newException(ValueError,"Incomplete successful qualification case")
  else:
    if result.baselineActions!= -1 or result.baselineInferences!= -1 or result.baselinePassed or
        result.baselineProofDigest.len>0 or result.finalProofDigest.len>0:
      raise newException(ValueError,"Non-success has no comparable baseline")
    if result.status==crRefused and (result.actions!=0 or result.transitions.len!=0):
      raise newException(ValueError,"Refused case performed work")

proc decodeReceipt(r:CompilationRegistry,c:CompiledProcedureCandidate,kind,fingerprint,raw:string,
    ceiling:int):seq[CompilationCaseWitness] =
  ensureScope(r,c)
  let n=parseStrictObject(raw)
  if n.len!=8 or readString(n,"schema")!=CompilationReceiptSchema or
      readString(n,"kind")!=kind or readString(n,"scope")!=memoryScopeName(r.scope) or
      readString(n,"sourceId")!=c.skill.id or readString(n,"sourceRevision")!=c.skill.revision or
      readString(n,"contractId")!=c.contract.id or readString(n,"fingerprint")!=fingerprint or
      n{"cases"}==nil or n["cases"].kind!=JArray or n["cases"].len notin 3..16:
    raise newException(ValueError,"Compilation receipt identity or schema mismatch")
  var ids,proofs:seq[string]
  for row in n["cases"]:
    let w=decodeWitness(row,ceiling)
    if w.caseDigest in ids: raise newException(ValueError,"Duplicate qualification case")
    ids.add(w.caseDigest)
    if w.status==crCompleted:
      for proof in [w.baselineProofDigest,w.finalProofDigest]:
        if proof in proofs: raise newException(ValueError,"Reused qualification proof")
        proofs.add(proof)
    result.add(w)

proc gain(w:CompilationCaseWitness):bool =
  if w.baselineActions>=0 and w.actions>w.baselineActions:
    raise newException(ValueError,"Qualification action regression")
  not w.baselinePassed or (w.baselineActions>=0 and w.actions<w.baselineActions) or
    w.baselineInferences>0

proc linearReport(c:CompiledProcedureCandidate,
    witnesses:seq[CompilationCaseWitness]):CompilationQualificationReport =
  result.fingerprint=c.fingerprint
  for w in witnesses:
    if w.transitions.len!=0 or w.stopCode.len!=0 or w.status==crStopped:
      raise newException(ValueError,"Invalid linear qualification witness")
    if w.status==crRefused: inc result.negativeCases
    else:
      if w.actions!=c.steps.len: raise newException(ValueError,"Unexpected linear action count")
      inc result.positiveCases
      inc result.completed
      if gain(w): inc result.improved
      if w.baselineInferences>=0:
        inc result.baselineInferenceSamples
        result.baselineInferences+=w.baselineInferences
      result.compiledInferences+=w.inferences
  if result.completed<2 or result.negativeCases<1 or result.improved<1:
    raise newException(ValueError,"Insufficient linear qualification")

proc restoredFlowReport(c:CompiledFlowCandidate,
    witnesses:seq[CompilationCaseWitness]):FlowQualificationReport =
  result.fingerprint=c.fingerprint
  for w in witnesses:
    # Validate that the actual recorded edge sequence is a connected path.
    var node=c.spec.entry
    for edgeId in w.transitions:
      var found=false
      for edge in c.spec.edges:
        if edge.id==edgeId and edge.source==node:
          node=edge.target
          found=true
          break
      if not found: raise newException(ValueError,"Disconnected flow qualification path")
    if w.transitions.len>w.actions: raise newException(ValueError,"Excess flow transitions")
    case w.status
    of crRefused:
      if w.stopCode!="compiled_admission_refused":
        raise newException(ValueError,"Invalid flow refusal")
      inc result.refused
    of crStopped:
      if w.stopCode.len==0: raise newException(ValueError,"Missing flow stop")
      inc result.stopped
    of crCompleted:
      if node!=0 or w.transitions.len!=w.actions:
        raise newException(ValueError,"Incomplete successful flow path")
      inc result.completed
      if gain(w): inc result.improved
      for edge in w.transitions:
        if edge notin result.coveredTransitions: result.coveredTransitions.add(edge)
  if result.completed<2 or result.refused<1 or result.stopped<1 or result.improved<1:
    raise newException(ValueError,"Insufficient flow qualification")
  for edge in c.spec.edges:
    if edge.id notin result.coveredTransitions:
      raise newException(ValueError,"Unqualified flow edge")
  result.coveredTransitions.sort()

proc publishReceipt(r:CompilationRegistry,raw:string):CompilationReceiptBinding =
  if raw.len notin 1..65536: raise newException(ValueError,"Qualification receipt size ceiling")
  let reference=CompilationReceiptPrefix & sha256Hex(raw)
  discard r.memory.observeMemorySource(r.scope,reference,raw,immutable=true)
  if not r.readReceipt(reference).isSome:
    raise newException(ValueError,"Qualification receipt is unavailable after publication")
  CompilationReceiptBinding(registry:r,reference:reference)

proc publishCompilationQualification*(r:CompilationRegistry,q:QualifiedCompiledProcedure):string =
  ## Only a genuine in-process qualification can be published by this API.
  ## Once bound, this handle cannot detach or migrate to another registry.
  if q==nil or q.binding.registry!=nil:
    raise newException(ValueError,"Expected an unpublished qualification")
  ensureScope(r,q.candidate)
  ensureSource(q.candidate)
  let raw=receiptBody(r,q.candidate,"linear",q.candidate.fingerprint,q.witnesses)
  let checked=decodeReceipt(r,q.candidate,"linear",q.candidate.fingerprint,raw,q.candidate.steps.len)
  if linearReport(q.candidate,checked)!=q.report:
    raise newException(ValueError,"Qualification report does not match case receipts")
  q.binding=publishReceipt(r,raw)
  q.binding.reference

proc publishCompilationQualification*(r:CompilationRegistry,q:QualifiedCompiledFlow):string =
  if q==nil or q.binding.registry!=nil:
    raise newException(ValueError,"Expected an unpublished flow qualification")
  ensureScope(r,q.candidate.linear)
  ensureSource(q.candidate.linear)
  let raw=receiptBody(r,q.candidate.linear,"flow",q.candidate.fingerprint,q.witnesses)
  let checked=decodeReceipt(r,q.candidate.linear,"flow",q.candidate.fingerprint,raw,q.candidate.spec.maxActions)
  if restoredFlowReport(q.candidate,checked)!=q.report:
    raise newException(ValueError,"Flow report does not match case receipts")
  q.binding=publishReceipt(r,raw)
  q.binding.reference

proc restoreCompilationQualification*(r:CompilationRegistry,c:CompiledProcedureCandidate,
    reference:string):QualifiedCompiledProcedure =
  ## Host reattaches the exact candidate and its trusted, versioned oracles.
  ## No executable callbacks or arbitrary JSON qualification import.
  ensureScope(r,c)
  ensureSource(c)
  let raw=r.readReceipt(reference)
  if raw.isNone: raise newException(ValueError,"Compilation receipt missing or revoked")
  let witnesses=decodeReceipt(r,c,"linear",c.fingerprint,raw.get(),c.steps.len)
  QualifiedCompiledProcedure(candidate:c,report:linearReport(c,witnesses),witnesses:witnesses,
    binding:CompilationReceiptBinding(registry:r,reference:reference))

proc restoreCompilationQualification*(r:CompilationRegistry,c:CompiledFlowCandidate,
    reference:string):QualifiedCompiledFlow =
  if c==nil: raise newException(ValueError,"Missing flow candidate")
  ensureScope(r,c.linear)
  ensureSource(c.linear)
  let raw=r.readReceipt(reference)
  if raw.isNone: raise newException(ValueError,"Compilation receipt missing or revoked")
  let witnesses=decodeReceipt(r,c.linear,"flow",c.fingerprint,raw.get(),c.spec.maxActions)
  QualifiedCompiledFlow(candidate:c,report:restoredFlowReport(c,witnesses),witnesses:witnesses,
    binding:CompilationReceiptBinding(registry:r,reference:reference))

proc revokeCompilationQualification*(r:CompilationRegistry,reference,reason:string):bool =
  let uri=r.receiptUri(reference)
  if reason.strip().len notin 1..1024 or '\0' in reason:
    raise newException(ValueError,"Explicit bounded qualification revocation reason required")
  if r.readReceipt(reference).isNone: return false
  r.memory.markMemorySourcesUnavailable(r.scope,@[uri],reason)
  not r.readReceipt(reference).isSome
