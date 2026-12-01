# Documentation QA — NimAgents

Livrables d’audit produit (périmètre client) pour la bibliothèque **NimAgent** et ses agents spécialisés.

| Document | Public | Contenu |
|----------|--------|---------|
| [Rapport d’audit QA](./rapport_audit_client.md) | Direction produit / client | Spécificités, risques, prochaines étapes |
| [Manuel d’utilisation provisoire](./manuel_utilisateur_provisoire.md) | Développeurs utilisateurs finaux | Installation, builds, parcours des agents |

**Base documentée :** `76be4e0537c95eb26968581e51f637b38bccc8c2` (`origin/main`)  
**Branche :** `docs/qa-client-audit`  
**Outil :** Nim 2.4.0 (exigence package / CI)

## Récupération et base de développement (17 novembre 2026)

Le périmètre historique ci-dessus reste celui de l’audit client. L’état de récupération
des sources hors main est décrit séparément dans le
[rapport de récupération, décisions et diff](recovery_20261117.md).
Les inventaires JSON volumineux et dumps `*.patch` ont été purgés du dépôt
(restent hors arbre / archives privées) ; `docs/qa/*.patch` est ignoré.
Voir la [cartographie des capacités/imports](../sdk_capabilities.md) et les
[missions parallèles](../parallel_development.md).
L’état opérationnel partagé est l’[issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).

## Première vague parallèle

- [Recette consommateur installée et mesures d’imports](wave1_consumer.md).
- [Héritage : archives vérifiées, reçus et limites](heritage_wave1.md).
- [Livraison, revues et contrôles combinés](wave1_delivery.md).

Les preuves historiques de récupération restent séparées de ces nouvelles recettes.

## Deuxième vague : mémoire, MCP et délégation

- [Livraison, revues, garanties et limites](wave2_delivery.md).
- [Vingt exécutions consommateur installées](wave2_consumer.md) et
  [empreintes/mesures](wave2_consumer_evidence.json).

Les décisions de fournisseurs sont des fixtures ; stockage, fichiers, processus
et reprises sont réellement vérifiés. Les reçus de CI finaux sont tenus dans #10.

## Codec Message (post-gel v0.3.0)

- [Reçu de requalification protocol/parts/counterPresence](message_codec_requalification.md)
- [Contrat](../contracts/message_codec.md) · [registre des divergences](../contracts/divergences.json)
