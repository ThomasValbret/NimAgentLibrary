# Reçu — requalification codec Message (divergence protocol/parts/counterPresence)

| Champ | Valeur |
|---|---|
| Révision figée de référence | `2c8972af2daab88616e9e2a824a171e227248229` (`v0.3.0`) |
| Nouvelle révision (livrable) | tip branche `cursor/message-codec-fix-4b05` ; lock code `82d9c5e9468cf667180d7dcb052e1b014f898880` |
| Décision | **implémenter** (verrouillage additif ; pas de retrait du contrat) |
| Domaines gelés touchés | aucun |
| Toolchain | Nim 2.4.0 / Nimble 0.26.2 |

## Constat

À la révision figée, `Message.protocol`, `Message.parts` et
`TokenUsage.counterPresence` existaient déjà dans `src/nimagent/messages.nim`,
et le codec durable `messageToJson` / `messageFromJson` les sérialisait déjà
(`protocol` / `parts` conditionnels ; présence via `usage.reportedCounters`).
Le pin historique nimfactory `bf22665` ne les exposait pas, d’où le skip
`linked nimagent lacks protocol/parts/counterPresence`. Un contrat consolidé ne
peut pas laisser ce gap sans vecteurs amont ni registre.

## Livré (additif, nouvelle révision)

1. Contrat `docs/contracts/message_codec.md` — garanties exactes du fil de fer.
2. Vecteurs JSON canoniques `tests/fixtures/message_codec/` + suite
   `tests/test_message_codec.nim`.
3. Registre `docs/contracts/divergences.json` + garde CI
   `scripts/qa/domain_divergences.py` branchée sur `push-checks`.
4. Entrée `message-codec-protocol-parts-counterPresence` (`decision: implement`).

Aucun champ sérialisé historique n’a changé de nom, de type ou de sémantique.
Les consommateurs épinglés sur `2c8972af…` ou antérieur restent inchangés tant
qu’ils conservent leur pin.

## Preuve CI registre

Commande :

```bash
python3 scripts/qa/domain_divergences.py 2c8972af2daab88616e9e2a824a171e227248229 HEAD
```

- Avec l’entrée au registre (`82d9c5e…`) :  
  `OK: domain message_codec covered for 7 path(s)` (exit 0).
- Divergence volontaire (commit temporaire avec `entries: []`, mêmes chemins) :  
  `FAIL: domain message_codec changed (docs/contracts/message_codec.md, tests/fixtures/message_codec/…, tests/test_message_codec.nim) without covering entry in docs/contracts/divergences.json` (exit 1).
- Après `git reset --hard` sur `82d9c5e…` :  
  `OK: domain message_codec covered for 7 path(s)` (exit 0).

## Commande de requalification et sortie

```bash
export PATH="/opt/nim/bin:$HOME/.nimble/bin:$PATH"
nim --version
nim c -r --path:src -o:build/tests/test_message_codec tests/test_message_codec.nim
python3 scripts/qa/domain_divergences.py 2c8972af2daab88616e9e2a824a171e227248229 HEAD
python3 scripts/qa/verify_shards.py
```

Sortie codec (extrait) :

```text
[Suite] Message codec vectors
  [OK] manifest lists the published vectors
  [OK] v1 protocol, ordered parts and sparse counterPresence round-trip
  [OK] v2 legacy record without extensions keeps defaults
  [OK] v3 multi-counter presence preserves cache and reasoning fields
  [OK] v4 minimal user omits additive keys on the wire
```

## Impact consommateur

nimfactory peut, après bascule de pin sur cette nouvelle révision :

- retirer le skip de `tests/f0/test_message_codec_fidelity.nim` ;
- comparer sa ronde aux vecteurs `tests/fixtures/message_codec/` amont.
