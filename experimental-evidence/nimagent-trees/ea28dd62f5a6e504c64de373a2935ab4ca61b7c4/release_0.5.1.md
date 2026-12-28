# Receipt: release 0.5.1

**Date:** 2026-12-04  
**Base:** `main` @ `2a5eb12e364c890a7dae3674c1de880fee6d6938` (gel #101 merged)  
**Branch:** `cursor/release-0.5.1-aebb`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/103  
**Package version:** `0.5.1`  
**Toolchain:** Linux x86_64, Nim `2.4.0`, Nimble `0.26.2`  
**Scope:** Authorized package bump and annotated tag only. No product
changes. Offline / mock fixtures only (no paid model calls). Tag `v0.5.0`
stays on `305f8032c036f052deece66f1fc169297e51905d`.

## Plan

1. Bump `nimagent.nimble` to `0.5.1` (`NimAgentVersion` follows via
   compile-time parse).
2. Fold CHANGELOG Unreleased (#91 + F1→F9) into `[0.5.1]` with Reference
   commit placeholder until merge.
3. Pin README / Getting started / ROADMAP / PUBLISH_CHECKLIST.
4. Open one PR; merge when required CI is green.
5. On the merge commit on `main`, push annotated tag `v0.5.1`.
6. Fill Reference commit SHA in CHANGELOG + this receipt after merge
   (same pattern as F1 for 0.5.0).

## Lots included (already on main)

| Order | Lot | Topic | PR | Merge SHA |
|---|---|---|---|---|
| — | Post-tag | pkgs2 `version.nim` nimble path | #91 | `db77025f9e89ab9a614d318e3d1749315a1e17d7` |
| 1 | F1 | Release reference chain | #92 | `e9d771d84d1a2d30b45ddbcaf77a89c9feb5294a` |
| 2 | F2 | Empty-excerpt citation guard | #93 | `d1f9f4fa5847a4694a26d54880e6a4f91ff1f737` |
| 3 | F3 | `heartbeatMs = 0` bound | #94 | `b461ff8e2ff3ababe675fc73e5e3de1781cc0327` |
| 4 | F4 | Coder mission recipe | #95 | `753209535366fbfcb331603ef9e15dff68bd710f` |
| 5 | F5 | Citation short form | #96 | `09570c290d38976fdc7e57c367515efb046444a1` |
| 6 | F6 | Citable snapshot | #97 | `0b235f7a3c59a60cda3a61759527d6e861a38eb3` |
| 7 | F7 | Documentary ingestion | #98 | `1d2e158971b8120a2fd8a66fe218b709071d5c2e` |
| 8 | F8 | Estimator multi-model bench | #99 | `0037aef212936d10aa4741b1d91fbed26a1753ca` |
| 9 | F9 | Emblematic resume proof | #100 | `8cebae413e938e60b5a564fa2623cf41175325ca` |
| 10 | Gel | Consolidation receipt (no bump) | #101 | `2a5eb12e364c890a7dae3674c1de880fee6d6938` |

Suite evidence for the post-audit tip is recorded in
`docs/qa/corrections_post_audit_0_5_0.md` (local `nimble test` PASS at F9 tip;
CI on #101). This release PR is docs + version pin only; authoritative CI is
the PR check suite + merge push to `main`.

## Consolidation delivered

- `nimagent.nimble` `version = "0.5.1"` (`NimAgentVersion` / MCP `clientInfo`
  follow via compile-time parse).
- `CHANGELOG.md` Unreleased folded into `[0.5.1]`.
- Pins: `README.md`, `docs/getting_started.md`, `ROADMAP.md`,
  `PUBLISH_CHECKLIST.md`.

## Reference commit / tag

| Field | Value |
|---|---|
| Merge commit on `main` | `6d840e9838d1bd319f025e2a3ec00f06f9390648` (merge #103 release 0.5.1) |
| Annotated tag | `v0.5.1` → `6d840e9838d1bd319f025e2a3ec00f06f9390648` |
| Tag object | `c578435563e98997a97863282c82be2e1e1b724c` (annotated) |
| Tag push | done after required checks green on merge #103 |
| Prior tag `v0.5.0` | remains `305f8032c036f052deece66f1fc169297e51905d` (**not moved**) |

## Limits

- No paid model calls.
- No product/test changes in this PR.
- Registry `nimble publish` remains owner-authorized.
- History not rewritten; `v0.5.0` not relocated.
