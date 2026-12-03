# Optional tools (DEM-6)

> **Language.** This is the English translation. The French text in [`optional_tools.fr.md`](optional_tools.fr.md) is the reference if the two diverge.

Import explicitly:

```nim
import nimagent
import nimagent/optional_tools
import nimagent/skills/config_packs
```

The `import nimagent` façade does not load these modules.

## Documents and voice

- `readAnyDocumentTool` reads Markdown/text (stdlib). PDF/DOCX pandoc = suspended.
- `ocrTool` separates OCR from `computer_control`; injectable runner for tests.
- Voice as three tools: transcription (`transcribeAudio` / alias `captureVoice`),
  synthesis (`speak`), microphone capture (`captureAudio`).

## Other adapted builtins

- Gmail: four distinct operations + host `GmailBridge`.
- Obsidian: authorized vault required (no implicit `obsidian/` folder).
- Missions: Goal wrappers (`add_mission` / `list_missions` / `cancel_mission`).
- MCP: keep `nimagent/mcp` on the host side; no agent-spawned `connectMcpServer`.

## Skills / prompts / profiles configs

`loadDistinctConfigPacks` loads three separate roots. No additional autonomous
loop: packs supply text / `RoleProfile` values to the host.

See [the contract](contracts/optional_tools.md) and `optionalToolGapReasons()`.

## Permanent freeze

This namespace remains opt-in and outside the façade. No new capability is
added to it in the current SDK. Future integrations go through
`nimagent/mcp/client.nim` or an external package, not through `tools/builtin.nim`.
