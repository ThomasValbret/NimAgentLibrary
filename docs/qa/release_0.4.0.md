# Receipt: release gel 0.4.0 (lot L6)

**Date:** 2026-12-01  
**Base:** `main` @ `751be57` (post L1–L5, including scheduler L5 merge #71)  
**Branch:** `cursor/l6-finalisation-0.4.0-3375`  
**Package version:** `0.4.0`  
**Toolchain:** Nim `2.4.0` / Nimble `0.26.2`

## Scope

Finalisation only: version bump, CHANGELOG Unreleased → `[0.4.0]`, README /
Getting started / ROADMAP / PUBLISH_CHECKLIST install pins, and this receipt.
No feature code. **No annotated tag push** in this lot (owner-authorized only).

Content frozen into 0.4.0:

| Lot | Topic | Prior receipt |
|---|---|---|
| L1 | Apache-2.0 | `docs/qa/licensing_apache.md` |
| L2 | Durable POSIX perms 0600/0700 | `docs/qa/durable_file_perms.md` |
| L3 | `computer_control` argv-direct + adversarial | `docs/qa/adversarial_computer_control.md` |
| L4 | Platform matrix + `compile-platforms` CI | `docs/qa/platform_matrix.md` |
| L5 | Durable scheduler | `docs/qa/durable_scheduler.md` |
| (prior) | Message codec lock | `docs/qa/message_codec_requalification.md` |

## Local qualification (pre-merge tip of L6)

Host: Linux x86_64, Nim 2.4.0, Nimble 0.26.2. Offline / mock fixtures only.

| Check | Command | Result |
|---|---|---|
| Shard inventory | `python3 scripts/qa/verify_shards.py` | **PASS** — test 104 commands (4 shards), examples 34 (2 shards), exact cover |
| Push checks | `python3 scripts/qa/push_checks.py 751be57… HEAD` | **PASS** — Apache license gate; `nimble sdk_acceptance` (standard/minimal/cli/PTY); minimal profile compile |
| Public fetch | `sudo bash scripts/qa/public_fetch.sh` | **PASS** — isolated HTTP IPv4/IPv6, HTTPS SNI/CA/name, policy, redirect, streaming cap, timeout, cancellation |

Full shard `nimble test` / acceptance / `compile-platforms` are executed by GitHub
Actions on the PR and again on the merge push to `main`. Those CI statuses are
the authoritative suite list for the reference commit once pinned.

## Reference commit

Pinned after merge of PR #72:

**Reference commit:** `4088a2566703119edcef134e4a6d2a960e9427cd` (merge #72 L6 finalisation)

Recorded in `CHANGELOG.md`, `README.md`, `docs/getting_started.md`,
`ROADMAP.md`, and `PUBLISH_CHECKLIST.md`. The pin docs commit lands after this
SHA on `main`; consumers install from the Reference commit above, not from a
moving tip.

## Limits

- No paid model calls; offline / mock fixtures only.
- No `v0.4.0` tag created or pushed by this work.
- Multi-hour scheduler campaign and non-Linux POSIX suites remain out of scope
  (see L4/L5 receipts).
- `public_fetch` attests only the isolated harness environment when run.
