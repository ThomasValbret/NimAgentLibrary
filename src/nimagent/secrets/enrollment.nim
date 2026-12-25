## Optional enrollment capability. No terminal, model, or persistence dependency.
import ../controls/declarations

proc secretModule*(names: seq[string], sink: SecureControlSink): ControlModule =
  ## The host owns the storage/enrollment callback, and must not echo or journal
  ## the value. It may attach a broker source or use an OS credential store.
  ## The module exposes names, never values, to the operator catalogue.
  let approved = @names
  operatorModule(cmkSecret, proc(): ModuleInstance =
    result.commands = @[declareSecureControl("secret", "Enter a secret in dedicated local input", approved, sink)])
