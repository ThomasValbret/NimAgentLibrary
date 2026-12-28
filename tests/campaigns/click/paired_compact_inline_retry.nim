## Standalone SDK consumer. Evaluation stays with the host.
import nimagent

proc construct*(config: AgentConfig, provider: LLMProvider, storage: StorageBackend,
    session: Session, approve: ConfirmationCallback, root: string, editable: seq[string],
    commands: seq[ApprovedCommandSpec]): Agent =
  var cfg = config
  cfg.truncatedResponseRetries = 1
  cfg.contextBudget.cataloguePlacement = catOmit
  cfg.effortComponents = {ecBudgetHints, ecReadHints}
  cfg.contextBudget.toolProjection.artifactThresholdBytes = 16384
  cfg.control = some(ControlPolicy(modes: {cmEmbedded}, allowGoals: true, modules: @[
    workModule(root, editable, commands = commands, strategy = esHashline, presentation = epCompactHashline,
      limits = WorkToolLimits(enrichedFeedback: true, pairedAnchors: true))]))
  newAgent(config = cfg, provider = provider, storage = storage, session = session,
    confirmationHandler = approve)
