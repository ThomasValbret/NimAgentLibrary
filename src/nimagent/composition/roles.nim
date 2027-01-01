## Host-selected roles share one set of budgets and grants for the entire session.
proc roles*(choices: openArray[BuiltinRole]): ControlModule =
  if choices.len == 0: raise newException(ValueError, "Choose at least one role")
  var profiles: seq[RoleProfile]
  var names: seq[string]
  var limits = rolePreset(choices[0]).config
  for role in choices:
    let preset = rolePreset(role)
    if preset.profile.id in names: raise newException(ValueError, "Duplicate role")
    profiles.add(preset.profile)
    names.add(preset.profile.id)
    limits.maxSteps = min(limits.maxSteps, preset.config.maxSteps)
    limits.maxProviderSends = min(limits.maxProviderSends, preset.config.maxProviderSends)
    limits.maxProviderPosts = min(limits.maxProviderPosts, preset.config.maxProviderPosts)
    limits.ragTopK = min(limits.ragTopK, preset.config.ragTopK)
  part("roles", proc(plan: var Assembly) =
    if plan.policy.roles.inspect: raise newException(ValueError, "Choose role or roles(), not both")
    plan.labels.add("Rôles")
    plan.policy.roles.inspect = true
    plan.options.config.maxSteps = limits.maxSteps
    plan.options.config.maxProviderSends = limits.maxProviderSends
    plan.options.config.maxProviderPosts = limits.maxProviderPosts
    plan.options.config.ragTopK = limits.ragTopK
    plan.policy.modules.add operatorModule(cmkRole, proc(): ModuleInstance =
      result.attach = proc(a: Agent) = a.attachRoles(profiles, names[0]))
    if names.len > 1 and plan.adjustable != {}:
      if (plan.adjustable * operatorChannels) != (plan.policy.modes * operatorChannels):
        raise newException(ValueError, "Selectable roles require settings on each local interface")
      plan.policy.roles.selectable = names
      var choose = declareControl[string]("persona", "Rôle actif", plan.adjustable,
        proc(a: Agent, value: string, channel: ControlMode): Future[string] {.async.} =
          discard a.controlRole("select", value, channel = channel)
          return "Rôle actif = " & a.activeRoleId,
        accepts = proc(value: string): bool = value in names, startupSetting = true)
      choose.choices = names
      plan.policy.commands.add(choose.builtInSetting(dlSimple,
        proc(a: Agent): string = a.activeRoleId)), prerequisite = true)
