# OCR chain — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation before merge. No paid inference.

## Plan before implementation

- F7 reader currently replaces CRLF even in binary PNG data; default ingestion stores raw source, not extractor output. Keep text behavior compatible. Add an explicitly selected bounded binary read mode, and an opt-in OCR composition that admits extracted text via the existing documentary catalogue and revisioned source. Preserve raw image hash and extraction provenance; stale citations must be refused on changed source. No second journal.
- Use Tesseract via the existing approved-command runner with fixed executable/argv/timeout; no free shell and no mandatory Nim dependency. Prefer a local fixture engine injection for deterministic tests; document real engine availability, supported PNG and languages/limits. Never import or edit frozen optional_tools.
- Tests focused on actual extraction/admission/citation and input limits; no service or model. Existing test inventory reused.

## Verification

Pending implementation and independent review. Local Nim unavailable, remote CI is separate evidence.
