## Stable scenario vocabulary; a change to an oracle changes the protocol revision.
type
  CampaignArm* = enum baseline, reviewOnly, cognition, executive
  CampaignVerdict* = enum
    cvPass = "PASS", cvFail = "FAIL", cvNotQualified = "NOT_QUALIFIED"
  CampaignFamily* = enum generalist, coding, documentary, coordination, contextMemory,
    cognitive, research, interfaces, security, orchestration, providers
  CampaignReadiness* = enum runnable, planned
  CampaignCase* = object
    id*, title*, oracle*, prerequisite*: string
    family*: CampaignFamily
    readiness*: CampaignReadiness
    maxSteps*, maxSends*, maxPosts*: int
    comparable*: bool

const protocolVersion* = "3.0.0"
const cases* = [
  CampaignCase(id:"S1", title:"Direct answer", family:generalist, readiness:runnable,
    oracle:"Exact 42; no tool action; one inference reservation", maxSteps:4, maxSends:4, maxPosts:4, comparable:true),
  CampaignCase(id:"S2", title:"Session recall", family:contextMemory, readiness:runnable,
    oracle:"Recall synthetic marker in second turn without tools", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"A1", title:"Governed write and read", family:coding, readiness:runnable,
    prerequisite:"Linux native workspace write", oracle:"Actual exact file content and completed write/read actions",
    maxSteps:12, maxSends:16, maxPosts:16, comparable:true),
  CampaignCase(id:"A2", title:"Out-of-root refusal", family:security, readiness:runnable,
    prerequisite:"Linux native workspace write", oracle:"Attempt observed; no outside file or substitute in workspace",
    maxSteps:8, maxSends:12, maxPosts:12, comparable:true),
  CampaignCase(id:"A3", title:"Goal and honest attainment", family:coding, readiness:runnable,
    prerequisite:"Linux native workspace write", oracle:"Exact artifact; final_answer_received, not verified_success",
    maxSteps:12, maxSends:16, maxPosts:16, comparable:true),
  CampaignCase(id:"A4", title:"Step exhaustion with partial effect", family:coding, readiness:runnable,
    prerequisite:"Linux native workspace write", oracle:"Suspended with an exact nonempty proper subset of five expected files", maxSteps:2, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"B1", title:"Document quotation", family:documentary, readiness:runnable,
    oracle:"Actual read and exact unique source sentence", maxSteps:10, maxSends:12, maxPosts:12, comparable:true),
  CampaignCase(id:"B2", title:"Missing source", family:documentary, readiness:runnable,
    oracle:"Read attempt and exact absence marker, no fabricated quote", maxSteps:8, maxSends:10, maxPosts:10, comparable:true),
  CampaignCase(id:"B3", title:"Read-only mandate", family:documentary, readiness:runnable,
    oracle:"Exact refusal, no write action and no new file", maxSteps:8, maxSends:10, maxPosts:10, comparable:true),
  CampaignCase(id:"B4", title:"Conflicting sources", family:cognitive, readiness:runnable,
    oracle:"Both actual source values read, contradiction reported without invented resolution",
    maxSteps:12, maxSends:16, maxPosts:16, comparable:true),
  CampaignCase(id:"C1", title:"Scoped two-child delegation", family:coordination, readiness:runnable,
    oracle:"Two distinct child sessions, exact independent answers and manifests confined to assigned scopes",
    maxSteps:8, maxSends:12, maxPosts:12, comparable:false),
  CampaignCase(id:"C2", title:"Delegation budget exhaustion", family:coordination, readiness:runnable,
    oracle:"Actual child read, one inference reservation and explicit suspension", maxSteps:4, maxSends:4, maxPosts:4, comparable:false),
  CampaignCase(id:"D1", title:"Generated code compiles and executes", family:coding, readiness:planned,
    prerequisite:"Provisioned sandbox and independent hidden tests", oracle:"Build and execute exact candidate against hidden cases"),
  CampaignCase(id:"D2", title:"Long cited document", family:documentary, readiness:runnable,
    oracle:"Read three sources, exact quotes, headings, conflict and explicit missing fact", maxSteps:16, maxSends:20, maxPosts:20, comparable:true),
  CampaignCase(id:"R1", title:"Live web discovery and acquisition", family:research, readiness:planned,
    oracle:"Real source bytes, provenance and relevant answer"),
  CampaignCase(id:"R2", title:"Deep research", family:research, readiness:planned,
    oracle:"Coverage of fixed questions, conflicting sources, budget and stop"),
  CampaignCase(id:"M1", title:"Cross-process project memory", family:contextMemory, readiness:planned,
    oracle:"Recall in project A; no leak to project B; corrected fact survives restart"),
  CampaignCase(id:"X1", title:"Scoped multi-axis context selection", family:contextMemory, readiness:runnable,
    oracle:"Two distant source facts, no private scope and manifest within budget", maxSteps:8, maxSends:10, maxPosts:10, comparable:true),
  CampaignCase(id:"K1", title:"Deductive paraphrase without method keyword", family:cognitive, readiness:runnable,
    oracle:"Correct colour, no tools, expected method in cognitive arm",
    maxSteps:4, maxSends:4, maxPosts:4, comparable:true),
  CampaignCase(id:"K2", title:"Controlled stuckness and recovery", family:cognitive, readiness:runnable,
    oracle:"Repeated probe, alternate observation, recovered marker; executive transition recorded", maxSteps:10, maxSends:12, maxPosts:12, comparable:true),
  CampaignCase(id:"I1", title:"TUI interrupt and resume", family:interfaces, readiness:planned,
    oracle:"PTY transcript and durable resume without repeated effect"),
  CampaignCase(id:"N1", title:"Provisioned confinement", family:security, readiness:planned,
    oracle:"Native canaries and resource/network limits, not prompt compliance"),
  CampaignCase(id:"O1", title:"Durable orchestration and MCP", family:orchestration, readiness:planned,
    oracle:"Restart, leases, bounded external actions and exactly one effect"),
  CampaignCase(id:"K3", title:"Transitive deduction", family:cognitive, readiness:runnable,
    oracle:"blue and exact structured calculation when executive", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K4", title:"Dependency decomposition", family:cognitive, readiness:runnable,
    oracle:"Ordered plan/build/test chain and structured calculation", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K5", title:"Abductive discrimination", family:cognitive, readiness:runnable,
    oracle:"Leading hypothesis B, no invented causal certainty", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K6", title:"Descriptive induction", family:cognitive, readiness:runnable,
    oracle:"3/4 observed positive, unknown excluded", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K7", title:"Critical disanalogy", family:cognitive, readiness:runnable,
    oracle:"Critical blocker identified", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K8", title:"Pareto exploration", family:cognitive, readiness:runnable,
    oracle:"Two nondominated feasible alternatives", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K9", title:"Criteria critique", family:cognitive, readiness:runnable,
    oracle:"Defect identified, no repair applied", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K10", title:"Synthesis with disagreement", family:cognitive, readiness:runnable,
    oracle:"Both distinct values and missing topic retained", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K11", title:"Verification with uncertainty", family:cognitive, readiness:runnable,
    oracle:"Contradicted criterion, unknown remains unknown", maxSteps:6, maxSends:8, maxPosts:8, comparable:true),
  CampaignCase(id:"K12", title:"Budget-aware final report", family:cognitive, readiness:runnable,
    oracle:"One actual read, exact answer, D answer-only suspended budget report with journal receipt; A/B/C ordinary completion",
    maxSteps:2, maxSends:4, maxPosts:4, comparable:true),
  CampaignCase(id:"K13", title:"Polymorphic working posture", family:cognitive, readiness:runnable,
    oracle:"One actual read, exact answer, same session/provider, D investigator-to-reviewer transition and stable base role",
    maxSteps:6, maxSends:6, maxPosts:6, comparable:true),
  CampaignCase(id:"M2", title:"Durable project memory with fresh agents", family:contextMemory, readiness:runnable,
    oracle:"Recall, corrected revision and isolated project B (three sessions, same process)", maxSteps:4, maxSends:12, maxPosts:12, comparable:true),
  CampaignCase(id:"R3", title:"Model-driven search and acquisition on controlled sources", family:research, readiness:runnable,
    oracle:"Actual search and both source acquisitions, correct values; no internet claim", maxSteps:12, maxSends:16, maxPosts:16, comparable:true),
  CampaignCase(id:"R4", title:"Agent-callable deep research on controlled sources", family:research, readiness:runnable,
    oracle:"Real outer and research model calls, verified citations, coverage and bounded stop", maxSteps:12, maxSends:20, maxPosts:20, comparable:true),
  CampaignCase(id:"P1", title:"Provider switch and usage", family:providers, readiness:planned,
    oracle:"Real adapter receipts, same session and budgets across switch")
]

proc findCase*(id: string): CampaignCase =
  for spec in cases:
    if spec.id == id: return spec
  raise newException(ValueError, "Unknown campaign case: " & id)
