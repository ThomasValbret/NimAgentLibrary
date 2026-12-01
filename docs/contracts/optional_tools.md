# Optional tools v1 contract (DEM-6)

Entrypoint: `import nimagent/optional_tools` (never loaded by `import nimagent`).
Skills/prompts/profiles catalogs: `import nimagent/skills/config_packs`.

## Tools shipped

| Tool / API | Behaviour | Engine |
|---|---|---|
| `readAnyDocument` | MD/TXT/CSV via stdlib | no pandoc |
| `ocr` | structured missing/empty/failure | injectable; default tesseract |
| `transcribeAudio` / `captureVoice` | transcription only | injectable; default whisper |
| `speak` | TTS only | injectable; default espeak |
| `captureAudio` | microphone capture only | injectable; default arecord |
| `gmailReadInbox` / `ReadMessage` / `Send` / `CreateDraft` | separate ops | host `GmailBridge` |
| `obsidianSaveNote` | write inside authorized vault | workspace validation |
| `add_mission` / `list_missions` / `cancel_mission` | Goal board | `startGoal` / `listGoals` / `cancelGoal` |

## Explicit non-goals

Named in `optionalToolGapReasons()`: pandoc PDF/DOCX, Google API Python bridge,
`db_connector` SQL, web_search scrape, browser_automation, origine shell+cognitive,
re-port of echo/calculator/time/computer_control, agent-spawned MCP connector,
AutonomyEngine mission stack, Companion/neuroa.

## Real-engine recipes (not CI)

- OCR: install `tesseract`, call `ocrTool()` with a PNG/JPEG path.
- Transcription: install OpenAI Whisper CLI, call `transcribeAudioTool()` on a WAV.
- Speak: install `espeak` (Linux) or inject a platform runner.
- Capture: install `arecord`, call `captureAudioTool()` with an output path.
- Gmail: host implements `GmailBridge`; origine `gmail_bridge.py` is reference only.

## Freeze

Definitive: no new optional tools land in this package. Prefer MCP client
integrations or an external package; never load this tree from the façade or
`tools/builtin.nim`.
