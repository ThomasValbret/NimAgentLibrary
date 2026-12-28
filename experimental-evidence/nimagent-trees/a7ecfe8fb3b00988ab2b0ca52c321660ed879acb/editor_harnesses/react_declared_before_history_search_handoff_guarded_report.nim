## Generated independent SDK consumer; task, oracle and credentials are external.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
  cfg.effortComponents = {ecBudgetHints, ecReadHints, ecReserveReport, ecAuthorityStop}
  cfg.contextBudget.cataloguePlacement = catBeforeHistory
  cfg.control = some(ControlPolicy(modes: {cmEmbedded}, allowGoals: true, modules: @[
    workspaceModule(root, catalogueRanking = CatalogueRanking(mode: crmSearchHandoff), catalogueEditAnchors = true),
    workModule(root, editable, strategy = esDeclared, commands = commands)]))
  newAgent(config = cfg, provider = provider, storage = storage, session = session,
    confirmationHandler = approve)
