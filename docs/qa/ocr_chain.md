# OCR chain — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation before merge. No paid inference.

## Plan before implementation

- F7 reader currently replaces CRLF even in binary PNG data; default ingestion stores raw source, not extractor output. Keep text behavior compatible. Add an explicitly selected bounded binary read mode, and an opt-in OCR composition that admits extracted text via the existing documentary catalogue and revisioned source. Preserve raw image hash and extraction provenance; stale citations must be refused on changed source. No second journal.
- Use Tesseract via the existing approved-command runner with fixed executable/argv/timeout; no free shell and no mandatory Nim dependency. Prefer a local fixture engine injection for deterministic tests; document real engine availability, supported PNG and languages/limits. Never import or edit frozen optional_tools.
- Tests focused on actual extraction/admission/citation and input limits; no service or model. Existing test inventory reused.

## Candidate implementation
- `src/nimagent/context/ocr_chain.nim` exports openOcrIngestion, pngOcrDecoder, approvedTesseractEngine. Host supplies an engine or approved-command callback; no shell, model or implicit network. Adapter stages exact PNG bytes in a unique temporary directory and checks exact executable/argv, deadline, stdout bound and runner attestation. Tesseract is an optional system dependency; no mandatory Nim dependency or frozen optional_tools changes. No native OCR engine/model is supplied by the existing SDK, so the existing command runner is reused rather than constructing one.
- PNG signature/IHDR, maximum 8 MiB input, 16 million pixels, 65,536 text bytes by default, positive overridable limits. UTF-8 output required. Language defaults to eng; other installed Tesseract language codes (e.g. fra) selected by host; no accuracy guarantee. PNG page images only; PDF rasterization, bounding boxes and multilingual accuracy evaluation excluded. Non-PNG text remains admissible if valid UTF-8.
- F7 raw read mode preserves binary CRLF; decoder runs before admission. Original SHA-256, engine, language, page, dimensions are recorded. Original hash in decoded text makes an altered raster supersede evidence even when recognized text is identical. Existing editable memory source fragments are read through an explicit view; no second journal. documentarySnapshot / verifyDocumentarySnapshot reuse the F6 citation type/verifier, bind identity and verify current source bytes. Sync distinguishes unavailable from deleted; deletion supersedes the source with a tombstone. No changes to historical F7 receipt.
- Two targeted cases in existing test_documentary_ingestion.nim: embedded PNG with deterministic injected OCR, admission, live staleness, re-admission and deletion; oversize refusal before calling engine.
- Known limitation: failed extraction raises rather than silently accepting bytes; host must handle failure; no comprehensive OCR coverage/quality claim. Existing withdrawal of dependent cards remains bounded by F7's search limit. F6 snapshot here verifies transcription, not ground-truth visual recognition.

## Verification
Independent engine-only smoke (local, no Nim): Tesseract 5.5.0 / Leptonica 1.84.1; generated 240×64 PNG, 955 bytes, SHA-256 22cac4ece30153c3bb0d7f7f6d57a13e1759310375ddbbb82ddde184ee63706d; `tesseract /tmp/nimagent-ocr-fixture.png stdout -l eng` produced `LIMIT=30\n`. This is not a Nim SDK execution or proof of the approved-command integration.
Nim 2.4.0 unavailable locally, tests not executed here. Require existing corpus, ingestion, memory, citable snapshot, runner suites; independent review and a real local approved-command integration smoke before merge; full suite once on integration candidate. No model calls, no tag/version/D3 changes.
