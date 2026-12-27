"""Generate independent SDK consumer sources, with a test-only dispatcher."""
from itertools import product
from catalogue_effort import MODES as EFFORT_MODES, COMPONENTS
from pathlib import Path
import argparse

ARCHITECTURES = {"react": "", "review": "amReview", "metacognition": "amMeta"}
EDITORS = {"exact": "esExact", "hashline": "esHashline", "patch": "esPatch", "declared": "esDeclared"}
ARMS = {
    ("omit", "stable"): ("catOmit", "crmStable"),
    ("before_history", "progressive"): ("catBeforeHistory", "crmProgressive"),
    ("before_history", "handoff"): ("catBeforeHistory", "crmHandoff"),
    ("before_history", "action_silent"): ("catBeforeHistory", "crmActionSilent"),
    ("before_history", "recovery_only"): ("catBeforeHistory", "crmRecoveryOnly"),
    ("before_history", "search_handoff"): ("catBeforeHistory", "crmSearchHandoff"),
    ("before_decision", "progressive"): ("catBeforeDecision", "crmProgressive"),
}

EFFORT_ARCHITECTURES = ("react", "review")
EFFORT_EDITORS = ("hashline", "declared")
EFFORT_ARMS = (("omit", "stable"), ("before_history", "handoff"), ("before_history", "recovery_only"), ("before_history", "action_silent"), ("before_history", "search_handoff"))


def harness_source(arch,editor,placement,ranking,effort="", inspection=False, delegation=False, delegation_profile=""):
    return f"{arch}_{editor}_{placement}_{ranking}" + (f"_{effort}" if effort not in ("","standard") else "") + ("_inspection_shell" if inspection else "") + ("_delegation" if delegation else "") + ("_" + delegation_profile if delegation_profile else "")


def sources():
    imports, branches = [], []
    base = [(a,e,p,r,"standard") for a,e,(p,r) in product(ARCHITECTURES, EDITORS, ARMS)]
    effort = [(a,e,p,r,"budget_aware") for a,e,(p,r) in product(EFFORT_ARCHITECTURES, EFFORT_EDITORS, EFFORT_ARMS)]
    # Ablation panel focuses on ReAct; the legacy full/standard Review sources remain.
    ablation = [(a,e,p,r,m) for a,e,(p,r),m in product(("react",), EFFORT_EDITORS, EFFORT_ARMS, EFFORT_MODES[1:-1])]
    focused = [("review",e,p,r,"budget_hints") for e,(p,r) in product(EFFORT_EDITORS, EFFORT_ARMS)]
    inspection = [(a,e,p,r,m) for a,e,(p,r),m in product(EFFORT_ARCHITECTURES,EFFORT_EDITORS,(("omit","stable"),("before_history","recovery_only")),("standard","budget_hints"))]
    for arch, editor, placement, ranking, mode, shell, delegation, profile in [(*x,False,False,"") for x in base + effort + ablation + focused] + [(*x,True,False,"") for x in inspection] + [(*x,False,True,profile) for x in inspection for profile in ("","guided","roomy","extended")]:
        name = harness_source(arch, editor, placement, ranking, mode, shell, delegation, profile)
        effort_setting = ("  cfg.budgetAwareEffort = true\n" if mode == "budget_aware" else
            "  cfg.effortComponents = {" + ", ".join(COMPONENTS[mode]) + "}\n" if mode != "standard" else "")
        cp, crm = ARMS[placement, ranking]
        cognitive = ARCHITECTURES[arch]
        modules = (f"cognitionModule({cognitive}),\n    " if cognitive else "")
        inspection_module = ",\n    inspectionShellModule(root)" if shell else ""
        if delegation:
            child_args = (", effortComponents = {ecBudgetHints, ecReserveReport}" if profile == "guided" else
                ", maxChildInferences = 4, maxChildToolCalls = 3, effortComponents = {ecBudgetHints, ecReserveReport}" if profile == "roomy" else
                ", maxChildInferences = 8, maxChildToolCalls = 6, timeoutMs = 1_600_000, replyBytes = 2048, effortComponents = {ecBudgetHints, ecReserveReport}" if profile == "extended" else "")
            inspection_module = ',\n    subagentModule("consultWorkspace", "Delegate a focused read-only workspace question.", @["workRead", "workSearch"], cfg.maxProviderPosts' + child_args + ')'
        yield name + ".nim", f"""## Generated independent SDK consumer; task, oracle and credentials are external.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
{effort_setting}  cfg.contextBudget.cataloguePlacement = {cp}
  cfg.control = some(ControlPolicy(modes: {{cmEmbedded}}, allowGoals: true, modules: @[
    {modules}workspaceModule(root, catalogueRanking = CatalogueRanking(mode: {crm}), catalogueEditAnchors = true),
    workModule(root, editable, strategy = {EDITORS[editor]}, commands = commands){inspection_module}]))
  newAgent(config = cfg, provider = provider, storage = storage, session = session,
    confirmationHandler = approve)
"""
        imports.append(f"import ./{name}")
        branches.append(f'  of "{name}": {name}.construct')
    yield "registry.nim", """## External benchmark dispatch, not part of any agent.
import nimagent
""" + "\n".join(imports) + """

type HarnessBuilder* = proc(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent {.nimcall.}

proc editorHarnessSource*(architecture, editor, placement, ranking: string, effortMode = "", inspection = false, delegation = false, delegationProfile = ""): string =
  architecture & "_" & editor & "_" & placement & "_" & ranking &
    (if effortMode in ["", "standard"]: "" else: "_" & effortMode) &
    (if inspection: "_inspection_shell" else: "") &
    (if delegation: "_delegation" else: "") &
    (if delegationProfile.len > 0: "_" & delegationProfile else: "")

proc actualEffortMode*(config: AgentConfig): string =
  if config.budgetAwareEffort:
    return if config.effortComponents == {}: "budget_aware" else: ""
  if config.effortComponents == {}: return "standard"
""" + "\n".join('  if config.effortComponents == {' + ', '.join(COMPONENTS[m]) + '}: return "' + m + '"' for m in EFFORT_MODES[1:-1]) + """
  return ""

proc editorHarness*(architecture, editor, placement, ranking: string, effortMode = "", inspection = false, delegation = false, delegationProfile = ""): HarnessBuilder =
  if effortMode notin ["", "standard", "budget_hints", "read_guidance", "reserve_report", "guarded_report", "budget_aware"]: return nil
  case editorHarnessSource(architecture, editor, placement, ranking, effortMode, inspection, delegation, delegationProfile)
""" + "\n".join(branches) + "\n  else: nil\n"

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2] / "tests/campaigns/editor_harnesses"
    root.mkdir(exist_ok=True)
    expected = dict(sources())
    if args.check:
        if set(p.name for p in root.glob("*.nim")) != set(expected) or any(
                (root / name).read_text() != body for name, body in expected.items()):
            raise SystemExit("Generated harness sources differ")
    else:
        for name, body in expected.items():
            (root / name).write_text(body)

if __name__ == "__main__":
    main()
