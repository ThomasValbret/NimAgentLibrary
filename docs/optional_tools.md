# Outils optionnels (DEM-6)

Importer explicitement :

```nim
import nimagent
import nimagent/optional_tools
import nimagent/skills/config_packs
```

La façade `import nimagent` ne charge pas ces modules.

## Documents et voix

- `readAnyDocumentTool` lit Markdown/texte (stdlib). PDF/DOCX pandoc = suspendu.
- `ocrTool` sépare l’OCR de `computer_control` ; runner injectable pour tests.
- Voix en trois outils : transcription (`transcribeAudio` / alias `captureVoice`),
  synthèse (`speak`), capture micro (`captureAudio`).

## Autres builtins adaptés

- Gmail : quatre opérations distinctes + `GmailBridge` hôte.
- Obsidian : vault autorisé obligatoire (plus de dossier `obsidian/` implicite).
- Missions : wrappers Goal (`add_mission` / `list_missions` / `cancel_mission`).
- MCP : conserver `nimagent/mcp` côté hôte ; pas de `connectMcpServer` agent-spawned.

## Configs skills / prompts / profiles

`loadDistinctConfigPacks` charge trois racines séparées. Aucune boucle autonome
supplémentaire : les packs fournissent du texte / des `RoleProfile` à l’hôte.

Voir [le contrat](contracts/optional_tools.md) et `optionalToolGapReasons()`.

## Gel définitif

Ce namespace reste opt-in et hors façade. Aucune nouvelle capacité n’y est
ajoutée dans le SDK courant. Les intégrations futures passent par
`nimagent/mcp/client.nim` ou un paquet externe, pas par `tools/builtin.nim`.
