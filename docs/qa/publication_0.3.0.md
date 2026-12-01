# Publication pin 0.3.0

Technical pin only. Does not authorize open-source publication, license change,
or package-registry release. Tag push remains owner-authorized after Quentin
validation and Volet 2 audit.

| Item | Value |
|---|---|
| Package version | `0.3.0` |
| Reference commit | `2c8972af2daab88616e9e2a824a171e227248229` |
| Consolidation | merge #62 |
| Full CI on reference | [run 46561956875](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/46561956875) **success** (push-checks + all compile/acceptance shards + aggregate `test (2.4.0)`) |
| Virgin clone + README install | **PASS** (detach SHA, `SOURCE_REVISION`, `nimble install`, out-of-tree consumer compile) |
| `skipDirs` | `docs`, `tests`, `examples`, `scripts`, `build` absent from installed package |
| `sdk_installation_acceptance` | **PASS** on reference (clone + archive channels, fixture tool=42, no paid model) |
| Tag | Annotated `v0.3.0` created **locally** on the reference commit; **push en attente** |

Offline / mock-fixtures only for acceptance. No paid LLM calls.
