"""Generate independent SDK consumer sources, with a test-only dispatcher."""
from itertools import product
from pathlib import Path
import argparse

ARCHITECTURES = {"react": "", "review": "amReview", "metacognition": "amMeta"}
EDITORS = {"exact": "esExact", "hashline": "esHashline", "patch": "esPatch", "declared": "esDeclared"}
ARMS = {
    ("omit", "stable"): ("catOmit", "crmStable"),
    ("before_history", "progressive"): ("catBeforeHistory", "crmProgressive"),
    ("before_history", "handoff"): ("catBeforeHistory", "crmHandoff"),
    ("before_history", "recovery_only"): ("catBeforeHistory", "crmRecoveryOnly"),
    ("before_decision", "progressive"): ("catBeforeDecision", "crmProgressive"),
}

EFFORT_MODES = ("standard", "budget_aware")
EFFORT_ARCHITECTURES = ("react", "review")
EFFORT_EDITORS = ("hashline", "declared")
EFFORT_ARMS = (("omit", "stable"), ("before_history", "handoff"), ("before_history", "recovery_only"))


def sources():
    imports, branches = [], []
    base = [(a,e,p,r,False) for a,e,(p,r) in product(ARCHITECTURES, EDITORS, ARMS)]
    effort = [(a,e,p,r,True) for a,e,(p,r) in product(EFFORT_ARCHITECTURES, EFFORT_EDITORS, EFFORT_ARMS)]
    for arch, editor, placement, ranking, aware in base + effort:
        name = f"{arch}_{editor}_{placement}_{ranking}" + ("_budget_aware" if aware else "")
        effort_setting = "  cfg.budgetAwareEffort = true\n" if aware else ""
        cp, crm = ARMS[placement, ranking]
        cognitive = ARCHITECTURES[arch]
        modules = (f"cognitionModule({cognitive}),\n    " if cognitive else "")
        yield name + ".nim", f"""## Generated independent SDK consumer; task, oracle and credentials are external.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
{effort_setting}  cfg.contextBudget.cataloguePlacement = {cp}
  cfg.control = some(ControlPolicy(modes: {{cmEmbedded}}, allowGoals: true, modules: @[
    {modules}workspaceModule(root, catalogueRanking = CatalogueRanking(mode: {crm}), catalogueEditAnchors = true),
    workModule(root, editable, strategy = {EDITORS[editor]}, commands = commands)]))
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

proc editorHarnessSource*(architecture, editor, placement, ranking: string, effortMode = ""): string =
  architecture & "_" & editor & "_" & placement & "_" & ranking &
    (if effortMode == "budget_aware": "_budget_aware" else: "")

proc editorHarness*(architecture, editor, placement, ranking: string, effortMode = ""): HarnessBuilder =
  if effortMode notin ["", "standard", "budget_aware"]: return nil
  case editorHarnessSource(architecture, editor, placement, ranking, effortMode)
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
