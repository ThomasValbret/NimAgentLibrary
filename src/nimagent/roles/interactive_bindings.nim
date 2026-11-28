## Compatibility projection of RoleControls for existing constructed agents.
## No role catalogue, storage or permission is attached here.
proc roleSelectionHelp*(agent: Agent): string =
  let r = agent.roleControls
  if r.selectable.len > 0 or r.allowCustom:
    result = "\n      --role=<id>           Select role: " & r.selectable.join(", ")

proc interactiveRoleControls*(agent: Agent): seq[ControlDeclaration] =
  let r = agent.roleControls
  proc query(verb: string): ControlDeclaration =
    result = declareQuery("role-" & verb, "Inspect authorized roles", {cmInteractive},
      proc(a: Agent): string = a.controlRole(verb, channel = cmInteractive))
    result.interactiveName = "role " & verb
  if r.inspect:
    result.add(query("show"))
    result.add(query("list"))
  if r.selectable.len > 0 or r.allowCustom:
    var item = declareControl[string]("role-select", "Select an authorized role", {cmInteractive},
      proc(a: Agent, id: string, ch: ControlMode): Future[string] {.async.} = return a.controlRole("select", id, channel = ch))
    item.interactiveName = "role select"
    item.choices = r.selectable
    result.add(item)
  proc edit(field: string): ControlDeclaration =
    result = declareControl[string]("role-edit-" & field, "Edit this role preference", {cmInteractive},
      proc(a: Agent, value: string, ch: ControlMode): Future[string] {.async.} = return a.controlRole("edit", field,
          value, ch))
    result.interactiveName = "role edit " & field
    result.promptForValue = "New preference: "
  for field in r.editableFields: result.add(edit(field))
  if r.allowCustom:
    var item = declareCommand("role-create", "Create the permitted user profile", {cmInteractive},
      proc(a: Agent, ch: ControlMode): Future[string] {.async.} = return a.controlRole("create", "custom", channel = ch))
    item.interactiveName = "role create custom"
    result.add(item)
