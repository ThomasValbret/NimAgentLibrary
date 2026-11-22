# A2 · Assemblage et édition

Base 7a5ae5c635845b37931811fc179fb4ba4f42df7d. La PR 20 reste indépendante.

| Besoin | Existant SDK | Lacune | Choix |
|---|---|---|---|
| Objectif | startGoal, advanceGoal, résultat typé | aucune pour un essai neuf | core/goal |
| Découverte | workSearch, examinedPaths, mandat Git | aucune pour une recherche littérale | tools/work_tools |
| Lecture et contexte | workRead paginé, session, assembleur | publier les ancres des lignes visibles | workRead |
| Édition | workEdit exact transforme la proposition en diff, inspectUnifiedPatch, git apply, artefacts | format interchangeable et schéma actif | tools/work_tools et module de traduction |
| Exécution et vérification | workCommand, argv approuvés, vérificateurs de procédure | oracle indépendant de la proposition | callback de vérification côté banc |
| Révision | ReAct, TaskPolicy, contradictions | aucune boucle applicative nécessaire | core/execution et core/task_runtime |
| Reprise | FileStorageBackend, checkpoints, journal | isoler les ressources de chaque variante | session et backend dédiés |
| CLI | agentcli configure et lance un Agent, API goal pour observer et annuler | comparaison structurée | consommateur des mêmes primitives SDK |
| Évaluation | lab/context_lab mesure des décisions sur fragments | préparer plusieurs checkouts identiques et vérifier leurs fichiers | module opt-in de comparaison |

La frontière est la traduction d'une proposition en modification d'un fichier. Le
mandat, le verrou, la révision du fichier, l'inspection Git, la vérification de
l'empreinte finale et la publication des preuves restent communs. Le registre
expose un seul workEdit. Le remplacement exact conserve son schéma par défaut.

OpenAI documente le format V4A de son outil natif Responses. L'adaptateur du
SDK utilise les appels de fonctions de Chat Completions. Pour cette première
comparaison son schéma patch transporte le diff unifié déjà qualifié par le
SDK. La prise en charge du protocole Responses et une comparaison V4A sur
modèle réel restent des expériences distinctes. [Documentation OpenAI](https://developers.openai.com/api/docs/guides/tools-apply-patch)
