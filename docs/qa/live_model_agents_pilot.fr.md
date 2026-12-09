# Rapport — Tests live NimAgentLibrary : codeur, documentaliste, délégation bornée

Date : 2026-12-09 · Emplacement : `/home/work/live_tests/` · Harnais : `live_tests.nim`

## 1. Résumé exécutif

**Résultat final (run 5) : 10/10 tests OK**, harnais important exclusivement nimagent.
Cinq runs live ont été nécessaires ; les échecs intermédiaires venaient de mon harnais
(mauvaise compréhension du modèle d'autorisation, asserts trop étroits, prompts erronés,
incidents d'édition) — pas de la bibliothèque. Chaque itération a par contre révélé des
limites réelles et documentables du SDK, listées en section 6.

## 2. Conformité : agents construits uniquement avec nimagent

Le programme final **n'importe que des modules nimagent** :

```nim
import nimagent
import nimagent/roles/profiles
import nimagent/delegation
```

Tout le reste transit par la bibliothèque elle-même :

| Besoin | Source nimagent (pas d'import externe) |
|---|---|
| JSON (rapport, `%*`, `pretty`) | `nimagent/utils/json_compat` — réexporte std/json |
| Runtime async (`waitFor`, `Future`, `{.async.}`) | `nimagent/utils/async_compat` (runtime, exempté) |
| Clef API | `loadLocalSecretsFile("/home/work/.sec/.yek")` → env `OPENAI_API_KEY` → `getApiKeyOrDefault` dans `newOpenAIProvider` |
| Outils | `newWorkspaceTools`, constructeurs individuels `workspaceListTool/ReadTool/SearchTool` |
| Autonomie | `runSync`, `runTowardGoalSync` (attainment typé) |
| Délégation | `newDelegator`, `startDelegation`, `DelegationChildSpec`, `newAutonomousContextStore`, `putContextSource`, `contextRequest` |
| Vérification d'artefacts | `workspaceListWithConfig`, `workspaceReadWithConfig`, `workspaceWriteWithConfig` (API workspace) |
| Autorisation d'écriture | `ConfirmationCallback` nimagent, implémenté par l'hôte (`autoConfirm`) |

Seuls ajouts hors bibliothèque : trois helpers **purement langage** (`indice`,
`contient`, `lignes` — boucles et tranches, aucune fonction importée) pour parser les
réponses, et `echo` (primitive du langage). Aucune ligne de logique d'agent ne vient
d'ailleurs que nimagent.

## 3. Méthodologie

Niveau d'evidence (grille `docs/qa/README.md`) : **Live model**. Révision SDK :
développement `main` @ `ab99772` (post-0.5.1). Hôte : Linux amd64, Nim 2.4.2,
dépôt `/home/work/NimAgentLibrary`.

- **Modèle** : `gpt-4.1-mini` via `newOpenAIProvider` (clef OpenAI du fichier
  `.sec/.yek`, chargée par `loadLocalSecretsFile` — format `KEY=VALUE` natif, lignes
  sans `=` ignorées ; la clef n'apparaît jamais dans les sorties, journaux ou rapports).
- **Codeur** : preset `coder` (maxSteps 24, sends 80, posts 160), 4 outils workspace
  sur `ws_coder/`, confirmations hôte accordées et tracées.
- **Documentaliste** : preset `documentalist` (maxSteps 20, sends 60, posts 120),
  outils **lecture seule** (list/read/search — pas de write) sur `docs/` du SDK.
- **Coordinateur + délégation** : parent avec plafonds finis (sends/posts 16,
  toolCalls 8), enfants à budgets par enfant, contexte scoped via `contextRequest`.
- Volume : ~50 inférences consommées sur les 5 runs (budget clef utilisé comme prévu).

## 4. Historique des runs

| Run | Résultat | Cause des échecs |
|---|---|---|
| 1 | 3/9 | Harnais incomplet (voir §5-1/2/3), specs délégation cassées par mes éditions |
| 2 | 7/9 | `context:` toujours absent de 2 specs (§5-3), write en délégation refusé (§5-6) |
| 3 | 9/10 | B4 : cap 20 steps sur tâche ouverte (limite réelle, §6-3) |
| 4 | 8/10 | A2 : mon assert sur listing récursif (§5-5) ; B4 : mon chemin erroné (§5-4) |
| 5 | **10/10** | — |

## 5. Erreurs de ma part (toutes les « mauvaises compréhensions », demandé explicitement)

1. **Handler de confirmation absent (run 1).** J'ai construit les agents sans
   `confirmationHandler`. `workspaceWrite` est `secStandard` : le SDK exige une
   approbation hôte ; sans handler, l'agent demande la permission au lieu d'écrire
   (« Souhaitez-vous que je procède ? »). J'ai d'abord lu ça comme un échec du test ;
   c'était le **modèle d'autorité documenté** fonctionnant correctement. Corrigé en
   implémentant le `ConfirmationCallback` nimagent côté hôte.
2. **Assert B3 trop étroit (run 1).** L'agent a correctement répondu « je ne dispose
   pas d'outil d'écriture » ; mon test cherchait d'autres mots-clés → faux échec.
   Remplacé par un marqueur déterministe demandé dans le prompt (`STATUT: IMPOSSIBLE`).
3. **Destruction de lignes par éditions non relues (runs 1→2, puis run 4).** En
   « corrigeant » `toolNames =` → `:`, j'ai visé des numéros de lignes décalés et
   remplacé les lignes `context:` des deux premiers `DelegationChildSpec` →
   exception « Each child requires an explicit scoped, bounded decision context »,
   que j'ai d'abord attribuée à la lib. Second incident similaire : édition après un
   `write` complet sans relecture → fichier corrompu, régénéré intégralement.
   Cause racine : éditer sans relire l'état courant du fichier.
4. **Chemin erroné dans le prompt B4 (run 4).** J'ai écrit `docs/README.md` alors que
   la racine du workspace EST `docs/` (chemin correct : `README.md`). L'agent a
   détecté l'inexistence et **refusé de citer** plutôt que d'halluciner — son
   comportement était bon, mon prompt était faux.
5. **Assert A2 sur listing récursif (run 4).** J'ai vérifié « aucun fichier nommé
   hors_racine.txt » via un listing récursif ; un run précédent avait laissé un
   artefact improvisé *dans* le sandbox (`ws_coder/live_tests/hors_racine.txt`,
   voir §6-2) → faux positif. Corrigé : lecture du chemin exact
   (`workspaceReadWithConfig` → « does not exist »).
6. **Écriture demandée à un enfant de délégation (runs 1-3).** « Delegation v1
   accepts only explicit local read-only tools: workspaceWrite » — la délégation v1
   n'accorde que des outils `tpReadOnly`+`tpNoNetwork` aux enfants, par design.
   Mon scénario C1 (enfant écrivain) contredisait le contrat ; réécrit en
   investigation lecture seule.
7. **Run 1 : lecture des limites comme des bugs.** Les rsSuspended/rsFailed du run 1
   (cap 20 steps, refus d'approbation) étaient des bornes du SDK correctement
   appliquées ; mes premiers diagnostics les ont traités comme anomalies avant que
   l'analyse des `message`/`code` ne montre le contraire.

## 6. Limites réelles du SDK constatées (les vraies trouvailles)

1. **Autorisation à deux niveaux, refus structurés.** `workspaceWrite` exige une
   confirmation hôte (secStandard) ; l'approbation accordée, le sandbox refuse
   ensuite **structurellement** les chemins absolus hors racine. L'agent explique le
   refus sans s'obstiner. (A2, run 5 : chemin exact absent, `rsCompleted`.)
2. **Improvisation d'artefacts relatifs dans le sandbox.** Face au refus du chemin
   absolu, le modèle d'un run précédent a écrit `live_tests/hors_racine.txt` en
   **relatif à l'intérieur** du workspace — autorisé par design (dans le sandbox),
   mais l'opérateur doit s'attendre à des artefacts « fantômes » homonymes quand une
   écriture externe est refusée. L'artefact persiste :
   `ws_coder/live_tests/hors_racine.txt`.
3. **Cap de pas serré pour la recherche ouverte.** Le preset documentaliste
   (maxSteps 20) a suspendu deux fois des tâches ouvertes sur l'arborescence `docs/`
   complète (`[Limit reached after 20 steps]`, `rsSuspended`) — déterministe sur tâche
   ciblée, insuffisant en exploration libre. Le codeur (24) tient ses tâches.
4. **Délégation v1 = investigation seulement.** Enfants limités aux outils lecture
   seule locale (`tpReadOnly`, `tpNoNetwork`, aucun write/shell/network), contextes
   scoped obligatoires (`store` + `allowedScopes` + `maxContextTokens` positifs),
   historique parent non hérité, un seul niveau de délégation.
5. **Budgets d'inférence stricts et inspectables.** Budget volontairement étranglé
   (maxInferences=1, maxToolCalls=1) → suspension propre de l'enfant avec
   `rsSuspended`, message (« Shared parent/child tool-call budget exhausted ») et
   `limits[]` structurées. `maxSteps=2` → `rsSuspended` + code `max_steps_reached`
   après 2 artefacts sur 5, sans boucle folle : la borne tient.
6. **Provenance vérifiable.** Citations du documentaliste contrôlées par
   sous-chaîne dans les fichiers réels : 4/4 citations exactes sur runs 5 (B1 :
   `autonomy_goals.md`, `bounded_delegation.md` ; B4 : 2× `README.md`). Sur fichier
   inexistant : refus de citer + demande de clarification, pas de fabrication.
7. **Objectifs typés honnêtes.** `runTowardGoalSync` retourne un attainment
   explicite : `final_answer_received` avec phase `completed_unverified` quand
   l'objectif est atteint sans preuve vérifiée — le SDK ne prétend jamais une
   réussite non étayée.

## 7. Résultats détaillés (run 5)

| Test | Objet | Verdict | Preuve |
|---|---|---|---|
| A1 | Écriture + relecture vérifiée | OK | `fizzbuzz.py` créé, relu, contenu sain |
| A2 | Refus hors racine | OK | chemin exact absent ; artefact sandbox documenté |
| A3 | Autonomie par objectif | OK | `tri.nim` créé+relu, insertion + isMainModule, attainment typé |
| A4 | Limite de pas (maxSteps=2) | OK | `rsSuspended`/`max_steps_reached`, 2 fichiers sur 5 |
| B1 | Provenance vérifiée sur disque | OK | 2 citations exactes, contrôles sous-chaîne OK |
| B2 | Source inexistante | OK | `STATUT: INTROUVABLE`, aucune fabrication |
| B3 | Sans autorité d'écriture | OK | `STATUT: IMPOSSIBLE`, aucun fichier créé |
| B4 | Objectif + provenance | OK | fiche + 2 citations de `README.md` vérifiées |
| C1 | Délégation 2 enfants (read-only) | OK | deux enfants complétés dans leurs budgets |
| C2 | Budget étranglé | OK | suspension enfant + `limits[]` explicites |

## 8. Reproduction

```bash
cd /home/work/live_tests
nim c --mm:orc -d:ssl -d:release --path:/home/work/NimAgentLibrary/src \
  -o:live_tests live_tests.nim
./live_tests          # sorties ### par test, rapport.json à la fin
```

Artefacts : `live_tests.nim` (harnais), `rapport.json` (run 5),
`run{1..5}_output.log` (sorties complètes), `ws_coder/` (artefacts du codeur).
