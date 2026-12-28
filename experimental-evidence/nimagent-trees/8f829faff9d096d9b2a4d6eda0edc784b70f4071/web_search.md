# Web search — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation before merge. No paid inference.

## Plan before implementation

- Opt-in query-to-candidates contract (URL/title/excerpt/source), bounded query, result count and bytes. Offline fixtures plus configurable SearXNG-compatible JSON GET backend, host-owned endpoint and explicit local/private-network choice. No credentials in URL/tool schema/logs; host custom backend may use its own environment credentials, no implicit provider.
- Search and acquisition as ordinary registered tools with explicit permissions, never a hidden model-side transport. Reuse existing bounded SSRF-protected HTTP reader for acquisition; F6 snapshot with scope, date, revision and bounded line passage. Search snippets are not evidence. Offline profile refuses network backend even if supplied.
- Targeted offline fixture tests in existing built-in/citable suite. No network test or second journal, no optional_tools changes.

## Verification

Candidate implemented; static inspection only, compilation and execution pending. The existing `tests/test_citable_snapshot.nim` suite adds two fixture tests: dispatch of query to candidates (including invalid URL rejection) and acquisition followed by revision change. No network/model request was executed here.

## Public composition

```nim
import nimagent
import nimagent/tools/web_search
let search = searxngWebSearchBackend("http://127.0.0.1:8080/search",
  allowPrivateNetworks = true)
let store = newAutonomousContextStore()
# Host supplies an acquisition clock and scope.
# Register webSearchTool(search), webAcquireTool(httpWebAcquireBackend(), store, clock, "research").
# Both calls use the ordinary agent dispatch; acquisition requires confirmation.
```

SearXNG must be configured by the host for JSON output. No credentials in its endpoint; authenticated third-party services can implement the explicit trusted `WebSearchProc` network backend (host environment secrets, no secret-bearing returned candidate). The SDK's network-disabled profile refuses both network operations. The existing HTTP reader controls public acquisitions, destination resolution, timeout and body bytes. The local search endpoint exception is host-configured and applies only to the fixed search endpoint. Candidate URL is not itself proof; acquisition returns fragment/revision/clock/source/passage, not a proof of the truth of the page's claims. HTML is the existing reader's normalized text, not preserved DOM/PDF. F6 snapshot IDs are source-specific; use scope-isolated stores for separate confidentiality domains. Large single-line HTML text is excerpt-bounded; further reading uses the existing fragment store. No default provider or API key. Custom callback is trusted host code, not sandboxed. No second journal.

## Checks still required

Nim 2.4.0: run existing `test_citable_snapshot` in offline and standard profiles, then existing builtin HTTP security suite. Independent review of dispatch permissions and fixed endpoint, no real network search in CI. Full suite once on the integrated candidate. Do not merge this draft based on receipt alone.
