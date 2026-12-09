# Contrat — codec Message durable

Domaine : `message_codec`.  
Helpers publics : `messageToJson` / `messageFromJson` (`nimagent/memory/session`).  
Présence des compteurs : `storedUsage` / `readStoredUsage` (`nimagent/utils/usage_json`).

Révision figée de référence avant ce lot : `2c8972af2daab88616e9e2a824a171e227248229` (`v0.3.0`).  
Ce contrat est **additif** : les consommateurs épinglés sur cette révision ou une
révision antérieure ne changent pas de comportement tant qu’ils restent sur leur pin.

## Décision

**Implémenter** `protocol`, `parts` et `counterPresence` dans le codec Message
(pas les retirer du contrat). Les champs existent déjà sur `Message` /
`TokenUsage` depuis avant le gel `v0.3.0` ; ce lot verrouille le fil de fer JSON
avec des vecteurs canoniques exécutés dans les tests SDK et une entrée au
[registre des divergences](divergences.json).

## Garanties du codec

| Champ | Type fil de fer | Sérialisation | Lecture |
|---|---|---|---|
| `protocol` | string | écrit seulement si non vide | défaut `""` si absent |
| `parts` | tableau de triplets `[kindOrd, offset, length]` | écrit seulement si non vide ; `kindOrd` = `ord(PartKind)` (`pkText=0`, `pkImage=1`, `pkTool=2`) | défaut `@[]` si absent ; triplet invalide → `ValueError` |
| `usage.reportedCounters` | tableau de noms `$UsageCounter` | écrit seulement si `counterPresence.isSome` | `counterPresence = none` si la clé est absente (contrat historique all-or-none) |

Les clés historiques (`role`, `content`, `toolCallId`, `toolName`, `toolCalls`,
`images`, `finishReason`, compteurs numériques d’usage, `isReported`) conservent
leur nom, leur type et leur sémantique. Aucune clé existante n’est renommée.

`counterPresence` côté type Nim n’apparaît **pas** sous ce nom dans le JSON : la
clé durable est `reportedCounters`, stable depuis l’introduction de la présence
par compteur.

## Vecteurs canoniques

Publiés sous `tests/fixtures/message_codec/` et exécutés par
`tests/test_message_codec.nim` :

| Id | Couverture |
|---|---|
| `v1_protocol_parts_counterPresence` | `protocol` + `parts` ordonnés + `reportedCounters` sparse |
| `v2_legacy_without_extensions` | enregistrement sans les clés nouvelles → défauts |
| `v3_multi_counters` | plusieurs compteurs + `cacheTokens` / `reasoningTokens` |
| `v4_minimal_user` | message minimal ; `protocol` / `parts` omis du fil |

Un consommateur de première partie (ex. nimfactory) peut retirer son skip de
fidélité et comparer sa ronde aux vecteurs amont plutôt qu’à une duplication locale.

## Hors périmètre

Aucun changement dans les domaines gelés : dispatch/permissions, confirmation,
comptabilité d’usage, sous-agents/dispatch hôte, hooks de session/reprise,
retrieval, drapeaux de compilation.

L'extension additive facultative `servedProvider` conserve l'identifiant amont déclaré par un routeur. Une valeur absente reste inconnue. Ce champ n'est pas réinjecté dans les requêtes des fournisseurs et ne constitue pas une attestation indépendante de confidentialité.
