## Generated independent SDK consumer; task, oracle and credentials are external.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
  cfg.effortComponents = {ecBudgetHints}
  cfg.contextBudget.cataloguePlacement = catBeforeHistory
  cfg.control = some(ControlPolicy(modes: {cmEmbedded}, allowGoals: true, modules: @[
    cognitionModule(amReview),
    workspaceModule(root, catalogueRanking = CatalogueRanking(mode: crmRecoveryOnly), catalogueEditAnchors = true),
    workModule(root, editable, strategy = esHashline, commands = commands),
    subagentModule("consultWorkspace", "Delegate a focused read-only workspace question.", @["workRead", "workSearch"], cfg.maxProviderPosts, maxChildInferences = 8, maxChildToolCalls = 6, timeoutMs = 1_600_000, replyBytes = 2048, effortComponents = {ecBudgetHints, ecReserveReport})]))
  newAgent(config = cfg, provider = provider, storage = storage, session = session,
    confirmationHandler = approve)
