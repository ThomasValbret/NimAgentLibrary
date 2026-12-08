# Documentary integration follow-up: workspace OCR and remote provenance

Baseline: main 1cf2eeee484c1ecb642f0331a19b3a891475179a (merged #162).
Campaign evidence: [PR #160](https://github.com/ThomasValbret/NimAgentLibrary/pull/160)
and its retained documentary traces. The successful 6/6 run used a
campaign-local path adaptation and read the local HTML copy. It did not
establish an autonomous remote acquisition. The first Luna request failed
with HTTP 400 when function tools and the requested reasoning configuration
were combined. This follow-up does not edit those historical receipts.

## Explicit workspace OCR

Import `nimagent/optional_tools/workspace_ocr` (and `context/ocr_chain`
for the existing engine recipes). Assemble `workspaceOcrTool` explicitly
with an absolute existing host-owned root, an exact-file authorization
callback, and a trusted OcrEngine. The tool is named ocrRead. It is not
installed by ordinary import nimagent, does not discover an engine or
grant shell authority, and does not inherit the process working directory.

The host binds the engine, language, byte/pixel/text bounds and optional PDF
renderer. The model supplies only a relative path and optional page number
(default 1). The native workspace reader is shared with the existing
candidate snapshot implementation. It rejects unsafe relative paths and
uses descriptor-relative, no-follow reads on POSIX and the existing checked
snapshot reader on Windows; it refuses unsupported targets. The host must
own the root and its parent directories and authorize the file set (not just
the extension). This is not a new OS sandbox, nor a guarantee that an
arbitrary host callback cannot perform additional I/O.

```nim
import nimagent
import nimagent/optional_tools/workspace_ocr
import nimagent/context/ocr_chain

# root, engine and authorization are provided by the trusted application.
# engine may be an approvedTesseractEngine with a host-bound command mandate.
let ocr = workspaceOcrTool(root,
  proc(path: string): bool = path in ["scans/badge.png", "scans/badge.pdf"],
  engine, language = "fra")
# agent.tools.register(ocr)
```

By default PNG only. The existing provenance-aware PNG decoder validates
its bounded header and dimensions, UTF-8 output and text limit. This
does not by itself prove a PNG fully decodes or that OCR is correct.
The optional PdfPageRenderer accepts original PDF bytes and a selected
page and returns PNG bytes. A host may supply its own renderer, or use
approvedPdfPageRenderer with an explicit PdfCommandApproval. The provided
adapter stages the already-authorized PDF in a unique temporary directory,
requires the exact approved executable/arguments/timeout and uses the
existing approved-command runner with separate bounded output. The fixed
pdftoppm argv is:

```text
-f PAGE -l PAGE -singlefile -scale-to MAX_SIDE -png INPUT
```

The host approval must bind the staged file and runner environment.
A host that cannot satisfy the approved command contract must supply its
own bounded trusted renderer or leave PDF disabled. No implicit Poppler
or Tesseract installation. No arbitrary command, output path, renderer
choice or language supplied by the model. The same PNG decoder checks
the returned raster before OCR. Host callbacks must themselves enforce
time, memory, process and pre-allocation limits; a returned-output bound
does not guarantee a hostile PDF cannot consume resources in a decoder.

Successful receipts include workspace-relative original path, page,
original SHA-256, engine, language and raster dimensions; PDF receipts also
include renderer identity and raster SHA-256. A changed original gets a
different identity even if the transcription and raster are unchanged.
`verifiedTranscription=false` is intentional. A source digest establishes
identity, not OCR accuracy, factual truth, or durable citation admission.
For durable evidence continue to use documentary ingestion, fragment store
and its citation contracts. The historical optional ocrTool remains
available; its output uses a separate temporary directory per call now.

## Provider options

The shared OpenAI Chat Completions serializer supports an explicit
`GenerationOptions.openAIToolReasoningEffort`. Empty (default) inherits
reasoningEffort exactly as before. If nonempty it is used only when the
request actually sends a nonempty array of function tools; a tool-free
planning/analysis request retains the ordinary effort. Ordinary and
streaming OpenAI-compatible requests, including scoped OpenAI, share
the codec. No model-name guessing or silent HTTP retry with altered
authority. The host selects the setting for its actual model and endpoint.

```nim
# Only after checking compatibility of the selected API/model:
provider.options.reasoningEffort = "high"
provider.options.openAIToolReasoningEffort = "none"
provider.options.useMaxCompletionTokens = true
```

This does not implement a Responses API adapter or assert that every
model supports these fields. Other protocol families do not use this
OpenAI-specific override. Historical provider overloads refuse a
per-request setting they cannot honor; the override is included in
behavior settings only when selected. The existing option snapshot
and shared provider state remain separate.

## Real remote-only evidence

fixedHttpWebAcquireBackend binds an exact host-selected URL to the
existing public bounded reader and snapshot registration. It does not
grant arbitrary URL access. The special allowLoopbackHttp option
requires literal HTTP 127.0.0.1 and applies only to the exact URL; no
query/fragment, redirect following or broader private-network exemption
is introduced. It is intended for an explicitly trusted local source
or test fixture. The default httpWebAcquireBackend remains public-only.
Normal webAcquireTool confirmation, journal and effect checks still
apply. The snapshot digest covers retained extracted text (not necessarily
original HTML wire bytes). No public web discovery or model use is
implied by a loopback test.

The new test starts a real HTTP server with a synthetic value held only
in memory, sets an actual empty agent workspace, rejects another URL,
then exercises governed dispatch, checks the received request, exact
source/digest and stored revision, and verifies no local mirror.
Linux is the existing supported bounded web transport; non-Linux tests
do not pretend to exercise it.

## Run and interpret

```sh
nim c --path:src -d:ssl -r tests/test_documentary_workspace.nim
nim c --path:src -d:ssl -r tests/test_providers_protocol.nim
nim c --path:src -d:ssl -r tests/test_optional_ocr_voice.nim
```

OCR/PDF tests use injected deterministic engines to check actual SDK
paths, limits, authorization, page identity and refusal. They are not a
real OCR accuracy benchmark. The PDF approval-negative test refuses a
missing command before process launch. Real engine and live model
qualification remain separate. For the next documentary campaign,
provision actual approved engines, keep the remote-only field out of
all readable local files, log actual acquisition receipts, use the
same SDK assembly rather than a campaign-local ocrRead implementation,
and independently verify each field against its actual source. A correct
answer without its source receipt does not pass the remote-acquisition
criterion. Record the SDK SHA, provider settings, source/page/digest,
status, exact field values (synthetic only), and unresolved gaps. Do
not commit secrets or private documents.

This pass does not change the generic ReAct policy, deep research,
or the semantics of verified goals. No added Python dependency,
mandatory OCR library, implicit remote access or paid inference.
