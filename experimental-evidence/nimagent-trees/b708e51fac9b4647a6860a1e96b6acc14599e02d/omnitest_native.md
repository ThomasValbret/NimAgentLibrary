# Omnitest native campaign bridge

`scripts/qa/omnitest_native.py` exposes the existing context campaign operator to
Omnitest. NimAgent keeps authority over the frozen panel, qualification,
receipts, physical POST reservations, financial lineage, credential selection
and native publication. Omnitest owns project discovery, the durable user
request, tmux supervision and its separate central result index.

The repository's `.omnitest.json` selects the `context-comparison` campaign by
default. Its remote declaration contains local binding **names**, never key
values, a private campaign location or an automatically granted budget. It
selects the unchanged four-profile context panel: 16k/64k corpora, full/composer,
react, two repetitions, three questions per trajectory, at most 384 physical
POSTs. The [context guide](context_comparison.md) remains the experimental and
financial specification.

## Local bindings and authorization

The adapter receives resolved local bindings with these shapes:

| Role | Value |
|---|---|
| `financial_parent` | `{ "kind": "path", "path": "/absolute/existing/parent" }` |
| `offline_evidence` | `{ "kind": "path", "path": "/absolute/qualified/evidence" }` |
| `credentials` | `{ "kind": "credentials", "key_file": "/absolute/project/keyfile", "section": "nimagent", "allow_shared_key_file": true }` |
| `authorization` | `{ "kind": "authorization", "path": "/absolute/local/scope.json" }` |
| `budget_allowance` | `{ "kind": "budget_allowance", "id": "openai-eur5-2026-12-13" }` |

Only NimAgent's native credential reader opens the selected key file. The
`nimagent`/`nimagentlibrary` equivalence remains its only project alias. The
shared-file option changes neither permissions nor contents. Omnitest's INI
reader must not pre-parse this campaign's credentials, and generic provider
environment variables are not a fallback. Description, existing plan,
status and reconciliation do not load credentials.

An existing exact native `authorization.json` is checked against the plan's
protocol, SHA-256, provider ceilings, total ceiling and POST bound. Adoption
preserves this receipt. Otherwise an explicitly configured local scope must
cover the request, exact source and native financial limits. Its schema is:

```json
{
  "schema_version": 1,
  "request_id": "nimagent-context-2026-12-13",
  "adapter": "nimagent",
  "parameters": {
    "campaign_version": "context",
    "request_seconds": 120,
    "repetitions": 2
  },
  "allowed_source_shas": ["<approved 40-hex operator commit>"],
  "financial_parent": "/absolute/existing/parent",
  "budget_allowance": "openai-eur5-2026-12-13",
  "max_posts": 384,
  "publication": true
}
```

`source_sha` may replace `allowed_source_shas` for one source. A remote manifest
cannot create this approval. A scope permitting publication may be narrowed to
`publication_enabled: false`; a scope refusing publication cannot be widened.
The bridge checks the complete native panel, jobs and lineage, then supplies
`--authorize-plan` with the exact frozen hash. A plan inspection may return
`authorization.authorized: false`; it never grants permission by itself.

The named allowance is applied only by native lineage validation. Its already
accounted costs and unknown reservations remain present. A parent's existing
`budget-successor.json` is never removed or replaced. If a configured new
output has no owner but the parent is claimed, the bridge searches the parent's
immediate sibling campaign directories for exactly one matching campaign and
plan hash. A missing or ambiguous successor is a refusal, not a second credit.

## File protocol

The invocation is an argument vector, without a shell:

```text
python3 scripts/qa/omnitest_native.py --request /private/request.json --response /private/response.json
```

The request uses `protocol: "omnitest-native-campaign/1"`, `operation`, a unique
transport `request_id`, stable `campaign_request_id`, `run_id`, `parameters`,
resolved `bindings`, `execution` and `publication_enabled`. After planning it
also carries the exact `source_sha`, `plan_sha256` and `native_campaign_id`.
Mutating operations require a stable `idempotency_key`; launch ownership also
requires `generation`. The response echoes these identities, sets `ok` and
contains `data` or a fixed, safe `error.code/message/retryable` tuple. Responses
are replaced atomically and fsynced.

Supported operations are `describe`, `plan`, `prepare`, `start`, `resume`,
`status`, `reconcile`, `stop`, `export` and `publish`. Capabilities are a boolean
map; credential mode is `delegated`, financial authority is `nimagent`.

`data.execution` identifies the **native** operator's physical repository,
Python interpreter, argument vector and output directory. It must not replace
Omnitest's separate `adapter_execution`, which identifies the bridge itself.
A recent bridge can inspect a historical operator while still executing that
operator's original script from its original checkout.

| Projection | Meaning |
|---|---|
| `data.status.execution` | `state`, `complete`, `resumable`, live process identities |
| `data.status.harness` | qualification, source cleanliness, invalid-harness indication |
| `data.status.results` | outcome counts, expected and recorded trajectories |
| `data.status.budget` | conservative accounting from native SQLite, provider caps, holds and lineage |
| `data.status.publication` | native publication state and allowlisted receipt |
| `data.status.references` | private paths to plan, summary, preflight and bundle handle |
| `data.recovery` | `action: observe/resume/blocked/finalize`, `allowed`, safe reason code |
| `data.authorization` | validated receipt/scope hashes and publication permission; no key values |

`accounted_usd_micros` includes conservative reservations, including inherited
amounts. It is not an invoice or a claim that every reserved amount was charged.
`holds_usd_micros` is the current campaign's unresolved reservation subset.
The native lineage separately records inherited unknown attempts. Provider
`available_usd_micros` is the authorized ceiling minus conservative accounting.

Completion and qualification remain distinct. A complete campaign containing
determined `passed` and `failed` outcomes can be qualified. Blocked,
indeterminate and invalid-harness outcomes are never converted into passes.

## Inspection, adoption and execution ownership

Existing `plan`, `status` and `reconcile` read native JSON and open SQLite with
`mode=ro` and a read transaction. They do not construct `Ledger`, call the
receipt-repair helper, compile, load keys, publish or clean evidence. `describe`
does not inspect a native output. A new `plan` delegates to native `--plan`,
which may compile local tooling but makes no model request.

Adoption verifies `owner.json.repository`, `operator_sha`, the frozen settings,
plan and financial parent. The original clean checkout must still be present;
another directory at the same commit is insufficient. New campaigns record
`invocation.json` separately from the unchanged ownership format. Historical
campaigns without that record prove the exact Python path using the saved
Python-stage command hashes. An unavailable original interpreter is an
explicit `original_interpreter_missing` refusal. The bridge never rewrites
old owner or stage receipts to accept the current interpreter.

Before a start/resume can launch, `request.ownership` supplies private paths
`gate_path`, `lock_path`, `permit_path` and `receipt_path`. Under the gate, the
bridge acquires the exclusive lifetime lock, rechecks an allowed permit with
the exact run/generation/native/source/plan identities, then writes a process
receipt. Only after that durable receipt does it release the gated child.
The lifetime descriptor is inherited by the native controller and its workers,
so launcher loss does not permit a second controller while a worker survives.
Gate contention is bounded. An obsolete generation cannot launch later.

The bridge remains in the foreground for `start` and `resume`. Native
checkpoints decide which jobs are missing; Omnitest must never replay native
commands through its generic test-unit mechanism. A repeated completed
idempotency key returns its outcome. An unsealed invocation requires explicit
reconciliation and a new authorized generation, not an automatic resend.

New worker receipts include Linux PID, boot ID, start tick and process group.
Stop validates these identities for both the controller (including its gateway
threads) and independently sessioned workers. It tries interruption, then
bounded termination; it never uses a PID alone. A running legacy worker whose
identity cannot be proved is refused. Stop writes a separate pause marker and
preserves native receipts and holds; it does not call `close-incomplete`.
Only an explicit `resume_requested: true` may lift the pause, after the other
source, authorization and financial checks pass.

## Publication

Native `--no-publish` suppresses publication for both newly completed and
already complete campaigns. Combining it with `--publish-only` is refused.
If an adopted historical runner has no such flag, the bridge refuses a
disabled-publication live launch before starting that runner.

`export` freezes or validates the existing native allowlisted bundle. Its
first credential scan may need the selected project keys; reusing an existing
scanned bundle does not. It makes no provider request or Git push. Its result
is `data.export` with `files: {name: sha256}`, `manifest_sha256`, the private
bundle path and completeness flags. Only plan, receipts, budget, report,
manifest and optional context/preflight JSON are eligible. Raw logs, worker
payloads, credentials and private evidence archives are excluded.

`publish` uses the native publisher and returns `data.publication` with state
`published`, `pending` or `conflict`, and an allowlisted verified receipt.
The destination stays `qa/live-campaigns`, under `campaigns/<campaign_id>/`.
Network failure leaves a retryable outbox and the identical scanned bytes;
retry neither loads keys again nor runs models. A conflicting remote identity
is preserved as a conflict. No force push, checkout switch or global staging
is used. The Omnitest central index is a separate publication with its own
receipt; neither destination's success implies the other's success.

## Offline validation

Run the targeted bridge controls and existing native Python controls:

```bash
python3 -B -m unittest discover -s tests -p test_campaign_omnitest_native.py
python3 -B -m unittest discover -s tests -p 'test_campaign*.py'
python3 scripts/qa/check_documentation.py
```

The bridge test uses temporary Git repositories, real SQLite and the real
native executor/gateway with a synthetic upstream. Its 32 worker processes
use loopback HTTP. It verifies no additional POST on duplicate start, resume,
export or publication; holds survive owned stop; a worker retains the lifetime
lock after controller death; read-only inspection preserves bytes and mtimes;
and publication retries preserve the scanned bundle. These are harness
controls, not model-quality or live-account qualification.

A reusable completed inspection fixture can be created with:

```bash
python3 -B tests/test_campaign_omnitest_native.py --create-fixture /tmp/unique-native-fixture
```

This explicitly synthetic fixture has an existing authorization, one claimed
successor, 32 terminal receipts, a pre-scanned public bundle and a local bare
remote. It creates no key outside its temporary directory, removes its fixture
key after scanning and makes no live request. The printed JSON identifies its
request file for an Omnitest-to-bridge contract test.
