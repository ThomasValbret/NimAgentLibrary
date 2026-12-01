# Consigne de travail: NimAgentLibrary, lot correctif 0.3.1 et ordonnanceur durable

Destinataire: agents contributeurs du dépôt ThomasValbret/NimAgentLibrary. Commanditaire: Quentin Valbret. Document à conserver tel quel dans docs/qa/consigne_lots_0_3_1_ordonnanceur.md avant toute implémentation, conformément à la discipline du projet (consignation écrite avant implémentation, reçus après).

## 0. Base figée et règles générales

Base figée: main au commit f980ca260f15acb366446fc750511e414790bf87 (fusion PR #65, 2026-12-01), paquet 0.3.0, CI verte vérifiée sur ce SHA. Chaque lot ci-dessous est une branche distincte et une pull request indépendante, base figée, périmètre d'écriture limité aux fichiers listés, revue distincte de l'auteur avant fusion. Un lot ne commence qu'après consignation de son plan dans docs/qa, et ne se clôt qu'après son reçu dans docs/qa.

Règles transversales:

- Compilation, test de comportement simulé et campagne réelle restent distincts dans tous les reçus. Aucune requête modèle payante: tous les tests de ces lots sont hors ligne; toute campagne réelle exige une enveloppe explicite de Quentin (montant, objectif, SHA candidat).
- Aucune nouvelle dépendance Nimble. La façade `import nimagent` ne gagne aucune obligation nouvelle; les nouveaux modules sont opt-in par import séparé.
- Aucun doublage de module: un module existant adapté reste un seul module, conditionné par `when`, jamais copié par plateforme.
- Les contrats modifiés ou créés passent par docs/contracts et le registre scripts/qa/domain_divergences.py reste vert en CI.
- CHANGELOG tenu à chaque fusion; la qualification installée (nimble test shardé, acceptance) doit rester verte à chaque étape; ajouter chaque nouvelle suite à la liste de nimble test et à la couverture de verify_shards.

Ordre et dépendances: L1 (licence), L2 (permissions POSIX), L3 (adversarial) sont parallèles. L4 (détection de plateforme) est parallèle lui aussi. L5 (ordonnanceur) dépend de L2 et L4. L6 (finalisation 0.3.1) fusionne en dernier et gel la version. Le lot L5 est livré comme fonctionnalité 0.4.0; il n'entre pas dans le gel 0.3.1.

## 1. Lot L1: passage officiel en licence Apache-2.0

Décision: le SDK passe intégralement sous Apache License 2.0, sans réserve, rétrocompatible avec l'historique du dépôt (les révisions antérieures à la notice propriétaire intermédiaire étaient déjà sous Apache-2.0; le retour est donc une levée de la notice intermédiaire, pas un changement de licence des contenus d'origine).

Périmètre:

- Remplacer LICENSE par le texte intégral de l'Apache License 2.0, précédé d'une ligne de copyright: Copyright 2026 Quentin Valbret. Pas d'en-tête SPDX par fichier exigé: la licence couvre l'arbre via LICENSE; les nouveaux fichiers créés dans ces lots peuvent porter une ligne SPDX optionnelle.
- Créer NOTICE (Apache-2.0 recommande ce fichier): nom du projet, copyright, mention que le dépôt n'embarque aucune dépendance Nimble tierce au-delà de la stdlib Nim et des bibliothèques système nommées dans SECURITY.md (libcurl, OpenSSL), qui restent sous leurs licences.
- nimagent.nimble: champ license passe de "Proprietary" à "Apache-2.0".
- README: supprimer les sections "Private source / interim proprietary policy" et "No precompiled SDK binaries or public source releases are authorized by default"; les remplacer par une section Licence courte: Apache-2.0, lien LICENSE et NOTICE, mention que l'historique Git conserve la période de notice intermédiaire à titre d'historique. Conserver la discipline d'installation par SHA (elle est indépendante de la licence).
- docs/legal/private_sdk_licensing_review.md: ne pas le supprimer; ajouter en tête un paragraphe "Statut: clos, remplacé par le passage Apache-2.0 (lot L1, commit de fusion à renseigner)" avec lien vers le nouveau LICENSE.
- PUBLISH_CHECKLIST.md: mettre à jour les items de licence et de publication.
- CHANGELOG: section Legal du lot 0.3.1.

Critères d'acceptation:

- Test CI additionnel (script Python léger, intégré à push_checks ou script dédié): LICENSE commence par "Apache License" et contient "Version 2.0, January 2004"; nimble contient license = "Apache-2.0"; NOTICE présent; et aucun fichier du dépôt ne contient plus les chaînes "NOT AN OPEN-SOURCE RELEASE", "PRIVATE / PROPRIETARY", "no general public license" (grep borné à LICENSE, README, nimble, docs/legal).
- Le reçu docs/qa/licensing_apache.md consigne la décision, la date, les fichiers touchés et le test de non-régression.

## 2. Lot L2: correction des permissions POSIX des fichiers durables

Constat de l'audit (S1): les journaux, artefacts de session, fichiers de mémoire et files de coûts sont créés avec les permissions par défaut du umask (typiquement 0644 pour les fichiers, 0755 pour les répertoires), alors que les verrous internes sont correctement en 0600 (storage/backend.nim lignes 714, 802, 816). Le journal contient les arguments bruts des appels d'outils tant qu'aucun normalizer n'est attaché; la conversation d'un agent ne doit pas être lisible par les autres UID de la machine.

Périmètre d'écriture: src/nimagent/storage/backend.nim, src/nimagent/memory/basic_memory.nim, src/nimagent/runtime/usage_costs.nim, src/nimagent/runtime/journal_sql.nim (si création de fichiers SQLite), src/nimagent/context/sql_store.nim (idem), plus un helper unique.

Prescription:

- Créer un helper privé unique dans storage (par exemple storage/posix_perms.nim): `proc openDurable*(path: string, append: bool, policy: StorageSyncPolicy): File` qui, quand defined(posix), crée via posix.open(path, O_CREAT ou O_WRONLY [ou O_APPEND], 0o600) et ferme le fallback non-POSIX sur l'open standard; et `proc createDurableDir*(path: string)` qui crée via posix.mkdir en 0o700, puis createDir récursif parent standard. Tous les créations de fichiers durables passent par ce helper: writeFileAtomicSynced (y compris son fichier temporaire), records.jsonl (fmAppend ligne 1090), blobPath/metaPath des artefacts, saveToDisk de MemoryHistory, répertoires de file de usage_costs (queueDir et sous-répertoires).
- Reprise des fichiers existants: à l'ouverture d'un store existant, resserrer les permissions des fichiers et répertoires gérés (posix.chmod vers 0600/0700) plutôt que d'exiger une migration manuelle. Documenter ce resserrement dans docs/qa et le CHANGELOG (changement de comportement).
- Ne pas toucher aux permissions de fichiers que le SDK ne crée pas (journaux SQL d'un hôte, fichiers de session fournis). Le contrat journal_sql: si le fichier SQLite est créé par le SDK, 0600; s'il existe déjà, le laisser tel quel et le signaler une fois dans le reçu.
- Tests (Linux uniquement, dans une suite dédiée test_durable_file_perms.nim, ajoutée au shard Linux de nimble test): créer un store, un artefact, une mémoire saveToDisk et une file de coûts; lire les modes via getFileInfo ou stat; assert 0600/0700; rouvrir le store avec un fichier préalablement en 0644 et vérifier le resserrement. Pas de test sur les plateformes non POSIX; le helper y est un pass-through documenté.
- Receipt docs/qa/durable_file_perms.md avec le relevé avant/après sur un échantillon réel.

## 3. Lot L3: portage de computer_control hors shell et tests adversariaux

Constat de l'audit (S3): computer_control exécute tout par execCmdEx (donc /bin/sh) avec quoteShell systématique, et l'outil enable_stealth est en secNone sans confirmation.

Prescription:

- Remplacer toutes les invocations execCmdEx de src/nimagent/tools/builtin/computer_control.nim par runSubprocessArgv (la primitive du projet, argv direct, sans shell). Le module ne contient plus aucune chaîne de commande assemblée: chaque appel est (binaire, args). Conserver la sémantique: stealth, trajectoires, OCR tsv, scrot. Rendre l'exécuteur injectable comme dans optional_tools/external_runner (un type par famille xdotool/scrot/tesseract ou un seul runner) afin que les tests capturent les argv sans binaires installés.
- enable_stealth: passer sous contrôle hôte: securityLevel secStandard et permissions tpRequiresConfirmation, ou retrait de l'outil et remplacement par un champ de configuration du module. Choisir l'option la plus petite: le garder comme outil mais avec secStandard et confirmation exigée.
- Suite tests/test_adversarial_computer_control.nim, ajoutée à nimble test. Vecteurs exigés, tous exécutés contre l'exécuteur injecté qui capture les argv, sans binaires réels:
  1. keyboard_type avec text contenant "; rm -rf /", "$(id)", backticks, "| cat /etc/passwd", saut de ligne, et séquence de guillemets: assert un seul argv xdotool, l'argument text complet transmis tel quel, aucun sous-processus supplémentaire, aucun /bin/sh.
  2. keyboard_key avec key = "Return;xdotool type pwned" et "ctrl+c && echo": assert un seul argv, l'argument passe entier à xdotool.
  3. window_focus avec nom de fenêtre contenant des méta-caractères et des espaces: assert argv unique et intact.
  4. take_screenshot avec savePath en traversal ("../escape.png"), chemin interdit (/etc/x.png), extension non image: assert refus avant tout lancement; puis un chemin valide: assert argv scrot et perms du fichier (0600 inutile ici, image temporaire, mais le chemin respecte getVisionTempDir).
  5. mouse_scroll avec amount hors bornes: assert clamp, et argv sans valeur négative.
  6. enable_stealth: assert refus sans confirmation (chemin secStandard) et effet après approbation.
  7. Test de non-régression global: grep automatisé (ajouté au script CI push_checks ou au test même) qui échoue si "execCmd" apparaît dans src/nimagent/tools/builtin/computer_control.nim.
- Receipt docs/qa/adversarial_computer_control.md: chaque vecteur, le comportement observé, et la justification (la surface de confiance passe de "quoteShell est correct partout" à "il n'y a pas de shell").

## 4. Lot L4: détection de plateforme à la compilation et compilation multiplateforme

Constat: les conditions when defined(linux), defined(posix) sont dispersées; Windows, ARM64 et JS sont déclarés "not validated" sans qu'aucune CI ne vérifie quoi que ce soit.

Prescription:

- Créer src/nimagent/utils/platform.nim, unique point de décision de plateforme. Constantes calculées une fois: NimAgentPlatformPosix (defined(posix)), NimAgentPlatformLinux (defined(linux)), NimAgentPlatformWindows (defined(windows)), NimAgentPlatformMacOS (defined(osx)), NimAgentPlatformJs (defined(js)), NimAgentPlatformArm64 (defined(arm64)). Capacités dérivées, chacune documentée en une ligne dans le module: NimAgentCapWebTransport (linux et non noNetwork), NimAgentCapSudoAuth (linux), NimAgentCapConfinedRunner (linux), NimAgentCapMcpStdio (posix), NimAgentCapDocworkers (posix), NimAgentCapProcessGroups (posix), NimAgentCapFilePerms (posix), NimAgentCapSchedulerLeases (posix, exigé par L5).
- Modifier les modules concernés pour importer platform et tester les capacités au lieu de defined() en ligne: tools/builtin/web.nim et web_transfer.nim, core/sudo_auth.nim, workspace/confinement.nim, mcp/client.nim, docworkers/host.nim, utils/process_groups.nim, fingerprint.nim (parties sandbox POSIX), storage (helper L2). Comportement inchangé: une capacité absente rend le module indisponible par son erreur existante (transport_unavailable, unsupported_platform, etc.), jamais par une compilation silencieusement amputée. Aucun module dupliqué; un `when` par branche de capacité dans le module existant.
- Règle d'hygiène vérifiée en CI: aucun nouveau defined(linux), defined(posix), defined(windows), defined(osx), defined(js) hors de platform.nim et de config.nims. Script léger ajouté à push_checks (grep borné à src/), avec liste blanche des occurrences historiques jusqu'à migration complète, liste vidée dans ce lot.
- CI (ci.yml): nouveau job compile-platforms, matrice os: [windows-latest, ubuntu-latest, macos-latest] (ARM64 via macos si disponible, sinon étiqueté non couvert), sans exécution de la matrice complète: sur chaque OS, nim check de la façade sous profil offline, puis compilation et exécution d'un sous-ensemble borné de suites réputées portables (test_messages, test_config, test_basic_memory, test_run_result, plus la suite L2 limitée à Linux). Échec de compilation = échec du job. Le job accept ne tourne que sur Linux; le job compile-platforms est exigé pour fusion.
- Mettre à jour les affirmations de statut: README, docs/compiled_agents.md, docs/sdk_capabilities.md remplacent "Windows, ARM64 et JS restent not validated" par l'état réel après ce lot (par exemple: "compilé et suite portable verte sur Windows x64 et macOS; suites POSIX complètes (sudo, transport web, confinement, MCP stdio) non exécutées hors Linux et y restent qualifiées"). Ne pas surdéclarer.
- Receipt docs/qa/platform_matrix.md: ce qui compile, ce qui s'exécute, ce qui reste fermé, plateforme par plateforme.

## 5. Lot L5: ordonnanceur durable (fonctionnalité 0.4.0)

### Analyse des composants existants sur laquelle l'ordonnanceur se construit

- Objectifs: core/goal.nim fournit le tableau persistant (fait de session _nimagent.goals, schéma v2, migration v1), les phases, resumeCondition, et advanceGoal qui réutilise ReAct ou runTask sans second runtime. L'ordonnanceur appelle advanceGoal; il ne duplique ni la boucle, ni le journal, ni la vérification.
- Reprise d'incident: advanceGoal refuse un nouveau pas quand des actions sont indéterminées et exige une réconciliation hôte; les checkpoints de procédure existent; les hooks sessionRecover signalent une fermeture incomplète. L'ordonnanceur n'affaiblit aucune de ces règles: un bail expiré ne suffit jamais à relancer; la réconciliation précède l'avance.
- Stockage: FileStorageBackend avec sspFsync, faits de session, verrous en 0600 avec O_EXCL. C'est le mécanisme de bail à réutiliser, pas à réinventer.
- Bornes: mandats avec expiresAtMs revérifiés avant tout lancement; plafonds de session (inférences, POST), toolCallBudget, provider send registry, file durable usage_costs. L'ordonnanceur ajoute une enveloppe par mission par-dessus, il ne remplace pas ces bornes.
- Jobs (nimagent/jobs): persistance, running vers interrupted, reprise explicite. Les jobs couvrent les travaux; l'ordonnanceur couvre le réveil des objectifs. Les deux restent distincts; l'ordonnanceur ne touche pas au module jobs.

### Prescriptions

Module: src/nimagent/scheduler.nim plus src/nimagent/scheduler/ (facultatif pour le découpage), opt-in par import nimagent/scheduler, importé par nul autre module du SDK. Version cible 0.4.0. Linux/POSIX d'abord via NimAgentCapSchedulerLeases; ailleurs le module se compile et refuse l'exécution (capacité absente), cohérent avec L4.

État persistant: fait de session réservé _nimagent.schedules, même canal que les objectifs, schéma versionné 1 avec la même discipline de migration que le tableau d'objectifs (version inconnue = erreur, pas de devinette). Aucun nouveau StoredRecordKind. Entrée de planification: identifiant urandom, goalId, intervalMs, nextDueAtMs, deadlineMs (optionnel), maxAdvances (optionnel), enveloppe par mission (maxInferences, maxProviderPosts, optionnel), état (seActive, seSuspended, seDone), suspensionReason, resumeCondition, lastLease {ownerId, epoch, expiresAtMs}, createdAtMs/updatedAtMs.

Bail: fichier sous la racine du store, répertoire scheduler/leases/, créé par O_CREAT ou O_EXCL en 0600 (helper L2), contenu: ownerId (identifiant de processus: pid, identifiant urandom, empreinte de démarrage), epoch entier incrémenté, expiresAtMs. Règles: acquisition uniquement si absent ou expiré avec marge d'horloge fixée en constante documentée (par exemple 2 fois l'intervalle de battement); battement par réécriture atomique (tmp + rename, fsync, même politique que le store) pendant l'avance; libération en fin de pas, même en échec; un bail trouvé expiré est copié dans l'entrée (staleLease constaté) puis l'avance ne peut se faire qu'après réconciliation des actions indéterminées, sinon l'entrée passe en seSuspended avec resumeCondition explicite. Deux superviseurs sur le même store: un seul gagne l'O_EXCL; le perdant rend un résultat nominatif sans effet. Jamais de rejeu d'effet: l'ordonnanceur ne rejoue pas les actions, il n'appelle que advanceGoal qui réconcilie par construction.

API publique: defineSchedule(agent, goalId, opts): ScheduleEntry (refuse un goalId inconnu, annulé, ou d'origine goSystemProposed sans mandat hôte; refuse un goalId déjà planifié); listSchedules, cancelSchedule; runScheduled(agent, opts): une passe: pour chaque entrée due et active, dans l'ordre d'échéance: réconcilier si nécessaire, acquérir le bail, appeler advanceGoal avec le vérificateur et la politique passés par l'hôte dans opts, consigner l'observation, appliquer les transitions (échéance dépassée, maxAdvances atteint, enveloppe épuisée, attainment terminal: verified, failed, cancelled), mettre à jour nextDueAtMs, libérer le bail; runScheduledSync. Horloge et temps injectables (paramètre clock au même patron que WorkspaceClockProc) pour des tests déterministes.

Interdits explicites: pas d'activation autonome de goSystemProposed; aucun octroi d'effet: l'ordonnanceur ne fait passer aucun outil, tout reste dans le dispatch gouverné; pas de boucle résidente: runScheduled rend la main, l'hôte (timer systemd, cron, boucle applicative) décide du prochain appel; pas de sous-agents; pas de second journal.

Tests hors ligne déterministes (suite test_durable_scheduler.nim, ajoutée à nimble test; horloge simulée; receipts comptés comme dans examples/example_autonomy_durable.nim):

1. Deux prétendants sur la même entrée: un seul gagne, un seul effet.
2. Crash simulé entre acquisition du bail et avance (bail laissé expiré): la passe suivante le constate, exige la réconciliation, ne double pas l'effet.
3. Échéance dépassée: l'entrée passe en seDone avec motif, plus aucune avance.
4. Enveloppe épuisée: seSuspended avec resumeCondition budget_exhausted, l'avance ne repart qu'après relance hôte.
5. Redémarrage: un nouveau processus avec le même store reprend une entrée suspendue arrivée à échéance (démonstration du wake-after-restart).
6. Objectif goSystemProposed: defineSchedule refuse sans mandat.
7. Bails et entrées en 0600/0700 (lié à L2).
8. L'absence de vérificateur ne produit jamais gaVerifiedSuccess au travers de l'ordonnanceur.

Livrables associés: docs/durable_scheduler.md (guide), docs/contracts/durable_scheduler.md (contrat: états, bail, enveloppe, interdits), examples/example_durable_scheduler.nim (démonstration complète start, interruption, reprise, échéance), CHANGELOG sous Unreleased (0.4.0). Receipt docs/qa/durable_scheduler.md distinguant compilation, tests simulés et limites non couvertes (pas de campagne longue réelle; le comportement multi-heures est extrapolé des tests déterministes, à qualifier par une campagne séparée avec enveloppe de Quentin).

## 6. Lot L6: finalisation et gel 0.3.1

Après fusion de L1, L2, L3 (L4 et L5 pouvant rester ouverts en branches):

- CHANGELOG: basculer Unreleased en [0.3.1], reference commit renseigné après fusion du dernier lot entrant, toolchain Nim 2.4.0. Contenu: verrouillage message codec (déjà en Unreleased), Apache-2.0 (Legal), permissions durables (Changed, avec le resserrement des fichiers existants), computer_control sans shell et tests adversariaux (Security).
- nimagent.nimble version 0.3.1. README: mettre à jour le pin SDK_REV d'installation vers le nouveau reference commit; le tableau des capacités reste sincère (les affirmations multiplateformes ne changent que si L4 est fusionné à temps; sinon L4 n'entre pas dans 0.3.1 et suit en 0.4.0).
- Qualification complète sur le reference commit: nimble test shardé vert, acceptance vertes, CI compile si L4 livré. Receipt docs/qa/release_0.3.1.md avec SHA, liste des suites et leur statut, et limites explicites.
- Tag annoté v0.3.1 sur le reference commit, poussé seulement après ratification de Quentin (décision de version non déléguable). L5 (ordonnanceur) et le reliquat de L4 ouvrent le cycle 0.4.0.

## 7. Ordre d'exécution récapitulé

1. Consigner les six plans (chaque branche commence par son document docs/qa de consigne).
2. L1, L2, L3, L4 en parallèle sur la base figée.
3. L5 après fusion de L2 et L4.
4. L6 en dernier, gel et tag après ratification.
