# Multimodel deliberation (development main)

Ordinary agents do not invoke auxiliary models. To make bounded advisory deliberation available in ReAct, explicitly assemble:

```nim
import nimagent
import nimagent/cognition/deliberation

let agent = newAgent(config = applicationConfig(modules = [deliberationModule()]))
```

This reuses the active provider for independent samples. It installs a tool, not another agent or runtime. A host confirmation/approval handler is required before transmission. The tool is not an implicit inference hook. The host can restrict protocols and select named participants and an arbiter from the **same** provider catalog accepted by the generic constructor.

```nim
var policy = defaultDeliberationPolicy()
policy.participantNames = @["solver", "reviewer"]
policy.arbiterName = "main"
# providers is the host's seq[NamedProvider] with those three aliases.
# applicationConfig(providers = providers, providerName = "main",
#   modules = [deliberationModule(policy)])
```

The model may select critique (requires its proposed answer), Best-of-N (blind samples and an exact selection), debate (blind first layer then one common-snapshot revision round), or mixture (blind first layer, independent aggregation layer, final synthesis). The default five-call ceiling admits the two-participant protocols. Larger groups require explicit call and window budgets. A proposal or arbitration is not independently verified evidence.

See [the contract](../contracts/deliberation.md) for admission, disclosure, provider accounting and partial outcomes. See [the qualification protocol](../qa/deliberation.md) before comparing quality.
