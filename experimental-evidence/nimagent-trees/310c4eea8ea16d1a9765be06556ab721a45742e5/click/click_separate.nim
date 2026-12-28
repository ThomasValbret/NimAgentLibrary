## Standalone SDK consumer. Evaluation stays with the host.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
  cfg.contextBudget.cataloguePlacement = catOmit
  cfg.control = some(ControlPolicy(modes: {cmEmbedded}, allowGoals: true, modules: @[
    workModule(root, editable, commands = commands, strategy = esDeclared, presentation = epSeparateEditors)]))
  newAgent(config = cfg, provider = provider, storage = storage, session = session,
    confirmationHandler = approve)
