## Included only where the standard project and documentary modules are available.
import ../workspace/modules as grants
import ../context/documentary_module

proc project*(root: string, limits = PreparationLimits(),
    ranking = CatalogueRanking()): ControlModule =
  ## The search grant and its root are always explicit.
  part("project", proc(plan: var Assembly) =
    plan.labels.add("Projet en lecture")
    plan.projectRoot = root
    plan.policy.modules.add(projectSearchModule(root, limits, catalogueRanking = ranking)), prerequisite = true)

proc editing*(files: seq[string], strategy = esExact,
    commands: seq[ApprovedCommandSpec] = @[]): ControlModule =
  ## Resolve the project root independently of argument order.
  part("editing", proc(plan: var Assembly) =
    if plan.projectRoot.len == 0:
      raise newException(ValueError, "editing requires project(root)")
    plan.labels.add("Édition Git")
    plan.policy.modules.add projectEditModule(plan.projectRoot, files, strategy, commands))

proc documents*(root: string, stateDir = "./.nimagent-documents",
    automaticRetrieval = true, adjustable = true,
    ranking = CatalogueRanking(), maxSourceBytes = 1_048_576): ControlModule =
  ## Automatic admission can be paused independently of explicit document reads.
  part("documents", proc(plan: var Assembly) =
    plan.labels.add("Documents")
    # Install the dedicated document reader before scoped project catalogues
    # extend its pager. Both retain their own live scope and revision checks.
    plan.policy.modules.insert(documentaryModule(root, stateDir,
      catalogueRanking = ranking, automaticRetrieval = automaticRetrieval,
      maxSourceBytes = maxSourceBytes, separateSearch = plan.projectRoot.len > 0), 0)
    if automaticRetrieval and adjustable and plan.adjustable != {}:
      plan.policy.commands.add declareControl[bool]("recall", "Suggérer des passages",
        plan.adjustable, proc(a: Agent, enabled: bool, ch: ControlMode): Future[string] {.async.} =
          a.prepareSetting(ch, "recall", $(a.localPreference("documents.pauseRecall") != "true"), $enabled)
          a.setLocalPreference("documents.pauseRecall", $(not enabled))
          return "Passages automatiques = " & $enabled, startupSetting = true
      ).builtInSetting(dlDetailed, proc(a: Agent): string =
        $(a.localPreference("documents.pauseRecall") != "true")))
