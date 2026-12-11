# Qualification and evidence

**A passing build does not certify every capability.** Read [platform coverage](../reference/platforms.md) and [contracts](../contracts/README.md). Evidence must identify the exact revision and host, distinguish live effects from fixtures, and report missing prerequisites.

| Level | How to interpret |
|---|---|
| Compile | Module/profile compiles; not runtime correctness |
| Deterministic fixture | Known inputs and actual tested SDK behavior; not a real remote model |
| Native effect | Real files/processes/Git/OS operations and independent observation |
| Provisioned confinement | Kernel/ACL/profile/cgroup/network canaries on the specified host |
| Live model | Actual configured provider/model; cost and behavior specific to campaign |

## Campaign working bank

The [typed live campaign protocol](campaigns/README.md) maintains stable cases, real-model agents and receipts independently of SDK qualification. Run live calls only by explicit opt-in.

## Run the checks

```bash
nimble test
nimble sdk_acceptance
python3 scripts/qa/confinement_campaign.py --out build/confinement-evidence-1 --strict
```

The full strict campaign requires a provisioned Linux or Windows host. It checks expected case observations, compile/run logs, hashes and revision. Skips and NOT QUALIFIED are not passes. See [Linux namespace/cgroup](disposable_shell.md), [Windows AppContainer/LPAC/remote](windows_sandbox.md), [common confinement](../confinement.md). Ordinary CI does not fully provision these hosts.

## Retained technical evidence

| Topic | Document |
|---|---|
| Verified native editing | [Native edit qualification](native_edit/qualification.md) |
| Durable effects | [Durable tool effects](durable_tool_effects.md) · [Native probes](native_effect_probes.md) |
| Storage permissions and leases | [Durable permissions](durable_file_perms.md) · [Lease races](leases_toctou_posix.md) |
| Documentary provenance | [Ingestion](documentary_ingestion.md) · [Live refresh](live_documentary_refresh.md) · [Snapshot](citable_snapshot.md) |
| Web transport | [Web search](web_search.md) |
| Recovery and installed consumer examples | [Resume proof](emblematic_resume_proof.md) · [CLI live delivery](sdk_cli_real_delivery.md) · [Offline qualification](offline_qualification.md) |
| Live API campaign 0.5.1 (gpt-4o-mini) | [campagne_live_api_0_5_1.md](campagne_live_api_0_5_1.md) · [evidence](campagne_live_api_0_5_1/) |
| Documentary + coder campaign (gpt-5.6-luna) | [campagne_doc_coder_luna6.md](campagne_doc_coder_luna6.md) · [evidence](campagne_doc_coder_luna6/) |
| Tri-model live campaign 2026-12-09 (gpt-4.1-mini, gpt-4.1, gpt-6-luna) | [campagne_tri_modele_20261209.md](campagne_tri_modele_20261209.md) · [evidence](campagne_tri_modele_20261209/) |
| Tri-model v2 campaign 2026-12-09, 3 arms (gpt-4.1-mini, gpt-4.1, gpt-6-luna) | [campagne_v2_tri_modele_20261209.md](campagne_v2_tri_modele_20261209.md) · [evidence](campagne_v2_tri_modele_20261209/) |
| v2 campaign replay with full capture + offline trace validation (277/279 valid) | [campagne_v2_capture_20261209.md](campagne_v2_capture_20261209.md) · [evidence](campagne_v2_capture_20261209/) |
| Four-arm broad campaign v3, 2026-12-11 (gpt-4.1-mini, gpt-4.1, gpt-6-luna, 1368 runs) | [campagne_v3_tri_modele_20261211.md](campagne_v3_tri_modele_20261211.md) · [evidence](campagne_v3_tri_modele_20261211/) |
| Documentary workspace integration | [Relative OCR, provider options and remote evidence](documentary_workspace_integration.md) |
| Historical recovery | [Recovery 2026-11-17](recovery_20261117.md) · [Heritage receipt](heritage_wave1.md) |

Retained reports are dated evidence, not current guarantees. Other audits, release receipts, provisional manuals, wave reports and proposals are indexed in the [historical archive](../archive/README.md), with immutable original links. Do not import private backups into public documentation.
