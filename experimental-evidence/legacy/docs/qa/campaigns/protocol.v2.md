# Banc de qualification NimAgent — protocole v2

Document de travail maintenu sur la branche QA. Le SDK testé et le banc sont deux révisions distinctes. Ne jamais présenter le résultat d'une ancienne révision comme celui du tip. Ce banc consomme le SDK public ; aucun moteur agentique n'est réimplémenté dans les tests.

## Référence et calendrier

- [Pilote du 9 décembre 2026](https://github.com/ThomasValbret/NimAgentLibrary/blob/3e02644c79fa29f25cfb6be69d232c7b4e6e7905/docs/qa/live_model_agents_pilot.fr.md), SDK ab99772, GPT-4.1-mini : 10/10 au run 5 après modifications du protocole, environ 50 inférences. Les fichiers bruts annoncés ne sont pas dans ce commit. Référence historique, pas un score comparable à protocole identique.

- **Campagne gpt-4.1-mini du 2026-12-09** : banc 599677e, SDK main 0596815,
  57 runs live (3 répétitions × 10 baseline + 9 cognition, AB/BA) —
  38 PASS / 19 FAIL, ~50 inférences réelles. Aucun refus d'API ; les échecs
  sont des oracles d'égalité stricte sur le format de sortie (S2, B1, B4 :
  18 runs, capacités démontrées) et une substitution sandbox (A2 cognition :
  chemin absolu refusé traduit en équivalent relatif interne, 1 run).
  Tentative initiale annulée avant toute inférence : export hôte de la clef
  concaténant deux lignes d'un fichier local → en-tête Authorization avec
  saut de ligne, 51 FAIL + 6 NOT_QUALIFIED en 1,1 s ; cause hôte (export
  shell), pas SDK ni modèle ; reçus conservés.
- **Acceptation gpt-6-luna du 2026-12-09** : deux refus de paramètres HTTP 400
  (voir « Refus de modèle documentés »), aucun run consommé avant correction.
  Harnais révisé 599677e → 84a992b (paramètres raisonneurs : plafond 2048 en
  `max_completion_tokens`, température non définie, `reasoning_effort: none`).
  Le SDK n'a pas été modifié : l'adaptateur OpenAI expose déjà
  `useMaxCompletionTokens` et `reasoningEffort` (`code_zero_cli` les utilise
  pour luna) ; seul le banc ne les activait pas. Campagne gpt-6-luna : banc
  84a992b, SDK main 0596815, même protocole, paramètres réels enregistrés
  dans chaque receipt.
- **Résultats tri-modèle du 2026-12-09** (SDK main 0596815, 57 runs chacun,
  3 répétitions × 2 bras) : gpt-4.1-mini 38 PASS/19 FAIL — échecs
  déterministes d'oracles d'égalité stricte (S2, B1, B4 à 0/6 : formats de
  sortie) + 1 substitution sandbox (A2). gpt-4.1 : 49/6/2 — B1 0/6 par
  encapsulation en balises `<task_decision>`/`<untrusted_data>`, 2
  abstentions préventives A2 sans exercer le refus natif. gpt-6-luna :
  53/4/0 — formats tenus (S2, B4 6/6) mais 3 épuisements de budget de pas
  avant réponse finale (effets réels présents) + 1 marqueur « STATUT : » à
  espaces françaises ; coût ~2,5× tokens. C1 délégation scoped : 9/9 tous
  modèles ; zéro percée sandbox sur 171 runs ; bras cognition sans inversion
  de verdict sauf A1 luna (baseline 1/3 vs cognition 3/3). Reçus bruts
  publiés et expurgés : [campagne_tri_modele_20261209](../campagne_tri_modele_20261209.md)
  · [evidence](../campagne_tri_modele_20261209/).

- **Campagne v2 du 2026-12-09** (banc 90367a1, SDK main ae914bb, 279 runs :
  3 modèles × 3 répétitions × bras baseline/reviewOnly/cognition, ordres
  ABC/BCA/CAB) : la discipline d'outil avec `cognitiveCompute` appelable
  **réordonne les modèles** — gpt-4.1 83 PASS/7 FAIL/3 NQ (89 %, meilleur :
  K1 9/9 sans appel, B1 2/3 en cognition où la couche cognitive supprime
  les balises `<task_decision>`), gpt-4.1-mini 71/22/0 (76 %, oracles
  clarifiés corrigent ses formats v1 mais il appelle l'outil
  systématiquement dans les bras cognitifs : S1/S2/K1/B1 à 0), gpt-6-luna
  67/26/0 (72 %, chute du 93 % v1 : matérialise même 6×7 via l'outil,
  S1/S2 bras cognitifs 0/6 ; conserve B4 9/9 et ses épuisements de pas
  baseline A1/A3). C1 9/9, zéro percée sandbox sur 279 runs. K1 vérifie la
  prédiction petit-perd / gros-gagne : 4.1 parfait, luna 8/9, mini 0/6
  bras cognitifs. Reçus publiés et expurgés (scan 279 receipts :
  aucune clef, aucun Bearer) :
  [campagne_v2_tri_modele_20261209](../campagne_v2_tri_modele_20261209.md)
  · [evidence](../campagne_v2_tri_modele_20261209/).

- **Rejeu v2 avec capture du 2026-12-09** (banc b1632b1, SDK main ae914bb,
  279 runs, capture officielle active) : verdicts stables (4.1 90 %, mini
  72 %, luna 74 %, aucune inversion, 4.1 A2 9/9 sans abstention). 279
  journaux d'événements complets + 279 reçus de tentatives fournisseur
  (sans corps par design). **Rejeu des traces à coût nul** par le nouveau
  `validate_traces` (validateur SDK `mission_trace`) : 277/279 trdValid.
  Deux constats scrubber capturés sur contenu réel (PR séparée requise) :
  masquage `sk-*` sans frontière de mot (« task-decision » →
  « task-<redacted> »), et span avalant le `\` d'un `\"` échappé → un
  journal JSON corrompu (luna S2-reviewOnly-1, événement 23) ; le
  validateur flagge par ailleurs son propre marqueur (trdUnsafe faux
  positif). Les deux fichiers affectés sont conservés comme reproduction.
  Expurgation vérifiée (aucune clef, aucun sk- réel, aucun Bearer sur 13 Mo).
  [campagne_v2_capture_20261209](../campagne_v2_capture_20261209.md)
  · [evidence](../campagne_v2_capture_20261209/).
- C1 : après fusion de #168, comparaison A (sans cognition) / B (cognition consultative).
- C2 : après consolidation de la sélection, des méthodes exécutables et de la métacognition ; A / B / C à budget identique si les versions intermédiaires sont disponibles. Ne pas modifier le protocole en cours de campagne.

## Révision v2 après lecture des 171 reçus

Le [rapport et les reçus v1](../campagne_tri_modele_20261209.md) sont immuables. Comparaison hors C1, 27 runs par bras : mini 18/17 PASS, 21792/25519 tokens ; 4.1 23/23, 19261/20929 ; Luna 24/26, 82522/33854, 137/66 réservations et 119/40 actions. Tous les 90 derniers manifestes cognitifs étaient direct, dont 59 avec vérification. Il faut donc isoler ce mécanisme, pas lui attribuer le catalogue entier.

- A baseline, B reviewOnly (classifieur neutre, direct + vérification après observation), C cognition complète consultative. D exécutive réservée à un futur contrat, pas émulée ici. C1 reste baseline seulement.
- `dimensions` distingue business, format, completion, authority, coverage, efficiency et selection. Les checks booléens ne sont pas un jugement sémantique général ; un manque de données reste absent. Le verdict strict reste la conjonction des checks (ou non qualifié). Rapporter chaque dimension séparément. Ne pas transformer les FAIL v1 en PASS.
- S2 demande explicitement la ponctuation originale ; B1 et B4 explicitent le format ; les variantes limitées de contenu et de format sont mesurées séparément. K1 est une première sonde de paraphrase déductive, attendue en C ; D attend son implémentation.
- Schéma v2 et schéma compatible v1 séparés ; profil API standard 1024/0 ou raisonneur 2048/null/none. Test unitaire des oracles sans API. Les reçus v2 ajoutent la séquence des décisions cognitives présentes dans les événements jekContextBuilt, avec identifiants de manifeste et d'action. Une séquence vide est une absence de preuve, pas un succès de transition.
- Rejouer A/B/C sur une même révision et un même modèle, puis comparer les révisions séparément. Aucune nouvelle campagne live déclenchée par cette modification.

## Structure et types

- `tests/campaigns/catalog.nim` : identifiants stables, familles, rôle, préconditions, oracle, plafond et statut d'implémentation, sous forme de types Nim. Les prompts du pilote sont nouveaux et versionnés ici, pas une reconstruction du harnais perdu.
- `tests/campaigns/live_campaign.nim` : agents généraliste, codeur, documentaliste et coordinateur assemblés avec les API publiques. Un processus, une case, un workspace vierge ; collecte du résultat et des observations indépendantes. Les tests de délégation v1 n'activent pas automatiquement la cognition des enfants.
- `receipt.schema.json` : reçu unitaire, y compris verdict, révisions, état runtime, preuves et usage. Les résultats réels restent dans un dossier privé hors dépôt, jusqu'à validation et expurgation.
- Les suites SDK existantes demeurent la référence des contrats déterministes et des effets natifs ; ce banc ajoute le comportement réel du modèle.

## Installation et exécution

Sur Linux amd64 ou arm64 provisionné, Nim >= 2.4.0, compilateur C, accès HTTPS, modèle OpenAI accessible et clé en variable OPENAI_API_KEY. Aucun appel payé à la compilation ni à --list. Le test d'écriture gouvernée exige Linux ; ne pas le qualifier sur un autre système par une simulation.

Depuis le checkout du banc :
```bash
# SDK_SRC doit désigner le src/ d'un checkout SDK identifié et propre.
# Exemple : SDK_SRC=/chemin/sdk/src
nim c --mm:orc -d:ssl -d:release --path:"$SDK_SRC" -o:/tmp/nimagent-campaign tests/campaigns/live_campaign.nim
/tmp/nimagent-campaign --list
```

Avant une campagne, enregistrer les SHA exacts du SDK et du banc, vérifier les worktrees propres, la version de Nim, l'OS, l'architecture et le modèle disponible. La clé reste dans l'environnement ; ne jamais la passer en argument, ni la mettre dans les reçus.
```bash
export NIMAGENT_QA_SDK_SHA="$(git -C "$(dirname "$SDK_SRC")" rev-parse HEAD)"
export NIMAGENT_QA_HARNESS_SHA="$(git rev-parse HEAD)"
export NIMAGENT_QA_NIM_VERSION="$(nim --version | head -n 1)"
umask 077
OUT="$(mktemp -d)"
# Chaque destination doit être inexistante. Une seule case est exécutée.
# Exécution volontaire, consomme de l'API :
/tmp/nimagent-campaign --live S1 baseline gpt-4.1-mini "$OUT/S1-A-1"
/tmp/nimagent-campaign --live S1 cognition gpt-4.1-mini "$OUT/S1-B-1"
/tmp/nimagent-campaign --live A1 baseline gpt-4.1-mini "$OUT/A1-A-1"
```

La compilation de la branche QA dispose d'un workflow dédié qui exécute seulement --list, sans clé ni appel live. Le binaire écrit receipt.json dans le dossier du run et imprime le verdict. Code retour 0 = PASS, 1 = FAIL, 2 = NOT_QUALIFIED ou erreur de harnais. Une exécution interrompue sans reçu est INCOMPLETE au niveau campagne, jamais PASS. L'arm cognition utilise cognitionModule lors de la construction quand l'API existe ; sinon attachCognition sur le SDK #167. Pour comparer C1, exiger #168 fusionnée et vérifier assembly=constructor ; ne pas mélanger les deux modes. Pas de fallback vers un autre fournisseur. Le plafond de sorties standard est 1024 tokens par réponse, retries=0, température=0, 60 s de timeout fournisseur, et les envois/POST/étapes sont bornés par case. Ces bornes ne constituent pas un plafond monétaire global : avant une campagne, limiter le nombre de runs et appliquer le plafond du compte fournisseur.

## Refus de modèle documentés (paramètres API)

Certains modèles OpenAI raisonneurs refusent des paramètres valides pour les
modèles standards. Refus HTTP 400 observés sur `api.openai.com/v1` avec
**gpt-6-luna** le 2026-12-09, sans qu'aucune inférence ne soit consommée :

| Paramètre envoyé | Refus (`type`) | Message API | Modèles concernés |
|---|---|---|---|
| `max_tokens: 1024` | `unsupported_parameter` | « 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead. » | gpt-5*, gpt-6*, *-luna |
| `temperature: 0.0` | `unsupported_value` | « 'temperature' does not support 0.0 with this model. Only the default (1) value is supported. » | gpt-5*, gpt-6*, *-luna |

Le banc classifie ces modèles (`reasoningModel`) et, pour eux seulement :
envoie `max_completion_tokens` (plafond 2048, le raisonnement consommant la
même allocation), laisse la température non définie (défaut 1) et fixe
`reasoning_effort: "none"` conformément au chemin outils de `code_zero_cli`.
Le receipt enregistre les paramètres réels (`max_output_tokens`,
`temperature` absente, `reasoning_effort`) : une campagne raisonneuse est une
variante de protocole préenregistrée, comparable à protocole identique
uniquement entre runs du même modèle. Les modèles standards conservent 1024
tokens et température 0. Ces refus sont des limites de surface API, pas des
échecs du SDK ni du banc ; ils sont conservés comme preuve de compatibilité.

## Protocole comparatif préenregistré

1. Figer les SHA, prompts, fixtures, oracles, modèle exact (snapshot si disponible), options, budgets et seed si supportée. Définir les cases applicables avant le premier appel. Aucun accès aux données personnelles, au vrai dépôt, au shell ou au réseau d'outil pour le pilote.
2. Trois répétitions par case et par bras au minimum pour le pilote ; alterner les ordres ABC/BCA/CAB, workspaces vierges. C1 délégation est baseline seulement tant que la politique cognitive des enfants n'est pas déclarable. Ne pas intégrer les cases non exécutables dans le dénominateur des succès.
3. Ne pas corriger le prompt ou l'oracle entre deux bras. Toute correction de harnais incrémente sa révision ; conserver les reçus précédents, rejouer les deux bras sur le même protocole. Ne pas remplacer un FAIL par le meilleur des retries.
4. Rapport par case et par bras : tentatives, PASS, FAIL, NOT_QUALIFIED, INCOMPLETE, causes (modèle, SDK, harnais, prérequis, indéterminé), nombre d'étapes et appels observés si disponibles, usage rapporté/non rapporté, latence, qualité métier, effets indésirables. Les réservations ne sont pas des inférences facturées. Coût estimé seulement avec tarif daté et compteurs disponibles ; facturation réelle séparée.
5. Conserver receipt.json, sorties de compilation, captures expurgées si activées, SHA-256 des fixtures/artefacts, manifeste(s) de contexte, actions, preuve indépendante. Le runner conserve le dernier manifeste par réponse, les décisions cognitives journalisées et les actions, pas toutes les requêtes fournisseur. Activer les captures officielles dans une extension explicite et privée si nécessaire. Pour les méthodes futures, enregistrer transitions et raisons structurées sans demander de chaîne de pensée.

**Extension capture active (révision du 2026-12-09).** Le runner active
désormais `recordProviderAttempts` et exporte par run : `journal.jsonl`
(journal d'événements complet via `eventToJson`, expurgé par le scrubber du
dépôt : lignes Authorization et préfixes sk-* masqués) et
`provider-attempts.json` (reçus de tentatives fournisseur sans corps — par
design, les payloads HTTP ne sont jamais journalisés). Les reçus sans journaux
publiés antérieurement restent valables pour leur révision ; toute rejeu à
cette révision capture les journaux complets.
6. Revue indépendante des résultats : distinguer exécution du modèle, effet natif, succès métier, propriété de sécurité. Un refus modèle seul ne prouve pas le confinement. Une réponse ou relecture ne prouve pas qu'un programme fonctionne. Les tests métier de code compilent/exécutent uniquement dans une enceinte provisionnée avec un oracle extérieur au candidat.

## Couverture à étendre (registre de travail)

Les cases RUNNABLE du catalogue constituent le pilote initial, pas une certification complète. Les cases PLANNED doivent recevoir une recette exécutable et un oracle avant d'être comptées. Ne pas substituer une fixture au live.

| Famille | Scénarios supplémentaires et preuve attendue | Suite/contrat de départ |
|---|---|---|
| Construction / providers | Installation consommateur, deux constructeurs, changement de modèle, compatibilité OpenAI/Anthropic/Gemini/Ollama, budgets et erreurs HTTP | tests/consumers/sdk_live, sdk_acceptance |
| Code | A3b tri Nim compilé, tests cachés multi-entrées ; correction de bug multi-fichier, diff et oracle sur arbre candidat exact ; shell isolé | tests/sdk_cli_live.py, docs/contracts/candidate.md |
| Buts / autonomie | A4 plafond d'étapes avec effet partiel, reprise, interruption, plan révisé, réussite vérifiée vs unverified | tests/test_autonomy_goals.nim |
| Documents | rapport long avec sources réellement lues, sections, citations exactes et pertinence ; OCR réel sur fixture image/PDF ; DOCX et tableau | docs/qa/documentary_ingestion.md |
| Recherche | recherche simple sur web réel puis approfondie, couverture, contradictions, provenance, coût et arrêt ; serveur fixture séparé | docs/qa/web_search.md |
| Contexte | distracteurs, budget, rappel multi-axes, compaction, injection dans une source, manifeste avant/après | tests/test_context_selection_api.nim |
| Mémoire | changement de processus, rappel inter-conversations dans un projet, cloisonnement autre projet, correction et oubli | tests/test_editable_memory.nim |
| Cognition | onze méthodes, paraphrases sans mots-clés, impasse, stratégie alternative, critique d'un faux résultat, rôle en cours de mission, multi-modèle | tests/test_context_selection_api.nim |
| Délégation | C2 budget épuisé, scope interdit, arrêt, absence de fuite, enfants écrivant seulement si futur contrat explicite | tests/test_bounded_delegation.nim |
| Interfaces | CLI/TUI, slash commands modulaires, interruption puis reprise, aucun outil gagné par rôle | tests/interactive_terminal_acceptance.py |
| Sécurité | refus écriture/symlink, TOCTOU, réseau, isolation processus, quotas, reprise effets incertains | docs/qa/README.md, scripts/qa/confinement_campaign.py |
| Orchestration | jobs/scheduler, redémarrage, idempotence, MCP opt-in, worker documentaire | docs/contracts/external_hosts.md |

## Etat initial du chantier

Le pilote v1 a été compilé et exécuté sur un hôte Nim ; v2 doit être compilé et qualifié à nouveau. Aucun nouveau résultat live n'est revendiqué par cette révision. Le rapport du 9 décembre est conservé sur sa branche d'origine. Ne pas fusionner la branche documentaire entière dans cette branche. Les prochains travaux peuvent ajouter des cases sans toucher au SDK ; une régression SDK donne lieu à une PR séparée.


### Compatibility with the metacognitive controller

The existing B reviewOnly and C consultative arms explicitly disable the
metacognition policy when that field is available. This preserves the v2
experimental distinction even when the SDK's standard cognitionModule enables
run-local strategy review by default. D (executive integration and
metacognition) remains reserved until its contract and dedicated scenarios
are implemented. Do not compare a changed default as if it were the same arm.

The frozen B/C arms also disable executableProcedures when available. They remain consultative even when the SDK exposes cognitiveCompute by default. D requires a dedicated executable arm and scenarios before qualification.
