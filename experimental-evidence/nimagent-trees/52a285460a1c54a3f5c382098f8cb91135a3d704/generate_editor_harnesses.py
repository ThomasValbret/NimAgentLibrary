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

def sources():
    imports, branches = [], []
    for arch, editor, (placement, ranking) in product(ARCHITECTURES, EDITORS, ARMS):
        name = f"{arch}_{editor}_{placement}_{ranking}"
        cp, crm = ARMS[placement, ranking]
        cognitive = ARCHITECTURES[arch]
        modules = (f"cognitionModule({cognitive}),\n    " if cognitive else "")
        yield name + ".nim", f"""## Generated independent SDK consumer; task, oracle and credentials are external.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
  cfg.contextBudget.cataloguePlacement = {cp}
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

proc editorHarness*(architecture, editor, placement, ranking: string): HarnessBuilder =
  case architecture & "_" & editor & "_" & placement & "_" & ranking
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
