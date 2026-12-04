# Web search — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation before merge. No paid inference.

## Plan before implementation

- Opt-in query-to-candidates contract (URL/title/excerpt/source), bounded query, result count and bytes. Offline fixtures plus configurable SearXNG-compatible JSON GET backend, host-owned endpoint and explicit local/private-network choice. No credentials in URL/tool schema/logs; host custom backend may use its own environment credentials, no implicit provider.
- Search and acquisition as ordinary registered tools with explicit permissions, never a hidden model-side transport. Reuse existing bounded SSRF-protected HTTP reader for acquisition; F6 snapshot with scope, date, revision and bounded line passage. Search snippets are not evidence. Offline profile refuses network backend even if supplied.
- Targeted offline fixture tests in existing built-in/citable suite. No network test or second journal, no optional_tools changes.

## Verification

Pending implementation and independent review. Local Nim unavailable, remote CI is separate evidence.
