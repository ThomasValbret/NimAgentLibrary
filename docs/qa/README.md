# Qualification and evidence

**A passing build does not certify every capability.** Read [platform coverage](../reference/platforms.md) and [contracts](../contracts/README.md). Evidence must identify the exact revision and host, distinguish live effects from fixtures, and report missing prerequisites.

| Level | How to interpret |
|---|---|
| Compile | Module/profile compiles; not runtime correctness |
| Deterministic fixture | Known inputs and actual tested SDK behavior; not a real remote model |
| Native effect | Real files/processes/Git/OS operations and independent observation |
| Provisioned confinement | Kernel/ACL/profile/cgroup/network canaries on the specified host |
| Live model | Actual configured provider/model; cost and behavior specific to campaign |

## Run the checks

```bash
nimble test
nimble sdk_acceptance
python3 scripts/qa/confinement_campaign.py --out build/confinement-evidence-1 --strict
```

For all SDK test commands with per-process deadlines, aggregate results and
verified resumption, use [`nimble campaign --offline`](self_service_campaign.md).
This operator stage performs zero model calls; the live lifecycle remains a
separate [acceptance contract](self_service_campaign_contract.md).

For independent SDK-only CLI/TUI executables driven by an external observer, see
[declarative harness qualification](declarative_harnesses.md).

For the catalogue placement/quality comparison on real Ollama Cloud models, see
[C05g and the Omnitest card](catalogue_comparison.md). Preparation performs no
model inference; live execution requires an exact frozen plan authorization.

The full strict campaign requires a provisioned Linux or Windows host. It checks expected case observations, compile/run logs, hashes and revision. Skips and NOT QUALIFIED are not passes. See [Linux namespace/cgroup](disposable_shell.md), [Windows AppContainer/LPAC/remote](windows_sandbox.md), [common confinement](../confinement.md). Ordinary CI does not fully provision these hosts.

## Retained technical evidence

| Topic | Document |
|---|---|
| Verified native editing | [Native edit qualification](native_edit/qualification.md) |
| Durable effects | [Durable tool effects](durable_tool_effects.md) · [Native probes](native_effect_probes.md) |
| Storage permissions and leases | [Durable permissions](durable_file_perms.md) · [Lease races](leases_toctou_posix.md) |
| Documentary provenance | [Ingestion](documentary_ingestion.md) · [Live refresh](live_documentary_refresh.md) · [Snapshot](citable_snapshot.md) |
| Transport pilot 550 | [Omnitest recipe and offline qualification](transport_550/README.md) |
| Native Ollama transport | [Offline C08a qualification](c08a_ollama_transport.md) |
| Web transport | [Web search](web_search.md) |
| Recovery and installed consumer examples | [Resume proof](emblematic_resume_proof.md) · [CLI live delivery](sdk_cli_real_delivery.md) · [Offline qualification](offline_qualification.md) |
| Live API campaign 0.5.1 (gpt-4o-mini) | [campagne_live_api_0_5_1.md](campagne_live_api_0_5_1.md) · [evidence](campagne_live_api_0_5_1/) |
| Documentary + coder campaign (gpt-5.6-luna) | [campagne_doc_coder_luna6.md](campagne_doc_coder_luna6.md) · [evidence](campagne_doc_coder_luna6/) |
| Documentary workspace integration | [Relative OCR, provider options and remote evidence](documentary_workspace_integration.md) |
| Historical recovery | [Recovery 2026-11-17](recovery_20261117.md) · [Heritage receipt](heritage_wave1.md) |

Retained reports are dated evidence, not current guarantees. Other audits, release receipts, provisional manuals, wave reports and proposals are indexed in the [historical archive](../archive/README.md), with immutable original links. Do not import private backups into public documentation.
