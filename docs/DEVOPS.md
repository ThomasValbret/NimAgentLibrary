# Operations and deployment

This is the current operational map for main after #144, not a new release. Previous engineering catalog and its historical CI measurements: [Original at `c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/blob/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba/docs/DEVOPS.md).

## Deploy deliberately

| Concern | Operational decision |
|---|---|
| Build | Pin Git commit, Nim/Nimble and build profile; use installed consumer tests |
| Model | Configure a provider and actual model explicitly; keep secrets outside source, prompts and traces |
| Authority | Register only necessary tools, use explicit permissions, scope and confirmation; host callbacks run as the host |
| Durable state | Private session storage with correct owner, fsync where needed, one writer and backup/retention |
| Execution bounds | Steps, sends, POSTs, context/output limits, timeouts and independent business verification |
| Confinement | Choose optional backend by host policy; do not infer safety from a local runner, role or offline profile |
| Publication | Private candidate, exact-tree oracle, authorized ref, explicit host publication |
| Recovery | Reconcile uncertain effects; recover known resource identity only; no blind replay |
| Observability | Journal, artifact receipts, context manifest, typed statuses, usage and diagnostic redaction |

## Build and qualify

```bash
nimble test
nimble sdk_acceptance
python3 scripts/qa/confinement_campaign.py --out build/confinement-evidence --strict
```

The complete native confinement campaign is for provisioned Linux/Windows hosts. See [profiles/platforms](reference/platforms.md), [QA](qa/README.md), [Linux provisioning](qa/disposable_shell.md), [Windows provisioning](qa/windows_sandbox.md) and [security](../SECURITY.md). Tests that skip are not proof. Provider fixtures do not establish live model reliability.

## Operational reference

[Architecture](architecture/README.md) · [Explicit execution and budgets](explicit_execution.md) · [Durable scheduler](durable_scheduler.md) · [Provider setup](provider_setup.md) · [Confinement](confinement.md) · [Contracts](contracts/README.md). No automatic public registry release or binary distribution follows from CI; see [publication checklist](../PUBLISH_CHECKLIST.md).
