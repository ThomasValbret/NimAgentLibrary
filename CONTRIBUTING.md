# Contributing to NimAgent

NimAgent is a pre-1.0 SDK. Read [AGENTS.md](AGENTS.md), [architecture](docs/architecture/README.md), [capabilities](docs/sdk_capabilities.md) and the relevant [contract](docs/contracts/README.md). Open an issue before a major common-contract change. Work from a verified base in a separate branch; preserve other contributors' changes.

## Development

- Use Nim >= 2.4.0 (CI: 2.4.0), Nimble, a C compiler, Git and Python 3 for acceptance scripts.
- Reuse the common registry, dispatch, context and journal. No role-specific constructor; attach opt-in modules explicitly.
- When a capability normally requires several components, expose a named reusable configuration, typed constructor argument or composite module for the usual combination. Retain the granular assembly path, explicit host authority and resource choices; test equivalence and failure cases. Do not require callers to know internal assembly order. Standard compositions should have zero-argument entry points wherever sensible defaults exist; configure only deviations, resolve agent-local overrides independent of installation order, reject conflicting overrides, and document real external service prerequisites. Reuse the same host provider declarations for the agent and optional modules; infer a sole named provider, require an explicit choice when ambiguous, and let modules inherit the active provider unless a named override is requested.
- Keep host authority explicit; do not weaken failure, scope, cancellation or durability semantics.
- Add a positive and negative regression; distinguish compiler checks, deterministic fixtures, actual native effects and live models.
- Run `nimble test`, the affected suites and installed-consumer acceptance where relevant. See [QA](docs/qa/README.md). No secrets, private evidence or paid calls in ordinary CI.

## Documentation

Use the [documentation home](docs/README.md) taxonomy: tutorial/guide, recipe, API map, architecture, normative contract, qualification and archive. Update both the relevant contract and guide when semantics change; identify release versus main and retain source links. Do not publish unverified compatibility or security claims. Old reports remain immutable links in the archive; no duplicated stale manuals. Preserve test-marked code blocks in README and getting_started or update their tests together. Run `python3 scripts/qa/check_documentation.py` before submitting documentation.

The GitHub wiki is a curated navigation layer generated from [docs/wiki](docs/wiki/Home.md). See [wiki maintenance](docs/wiki-maintenance.md); do not manually fork the canonical technical content into multiple copies.

License: [Apache-2.0](LICENSE), [NOTICE](NOTICE). Releases, tags and registry publishing require separate approval ([checklist](PUBLISH_CHECKLIST.md)).
