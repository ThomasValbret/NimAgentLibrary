# Vague 3 — qualification d’usage et simplicité

Le SDK permet d’assembler un agent court, des outils de travail, du contexte
borné et, en opt-in, mémoire durable, MCP local et délégation de lecture. Cette
vague livre deux exemples installables et un banc reproductible. Le modèle local
a réussi la lecture/révision d’un constat après redémarrage ; il n’a corrigé aucun
des deux défauts de code proposés. Ces résultats ne qualifient pas un agent codeur
général ni la qualité de raisonnement d’autres modèles.

## Base, paquet et organisation

Base inspectée : `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`, main propre et PR #13
fusionnée. La [CI distincte de main 44158782191](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44158782191)
a été vérifiée terminée avec succès, séparément de la CI de PR.

R/U/Q ont effectivement travaillé en parallèle dans trois branches/worktrees
propres, avec ressources isolées. R seul a envoyé les inférences. Le coordinateur
seul a intégré les commits et tenu [l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
Les attributions, chemins réservés, ressources et transmission réelle sont dans
[le plan parallèle](../parallel_development.md). Aucune orchestration du SDK n’a
été créée pour organiser les sessions Codex.

Le paquet installé est figé à `74c8336` pour les premiers essais, puis à
`59807e0dfd0155d5ba6adcff9a818204f200d926` après correction du défaut d’identité
ci-dessous. Ce dernier SHA est le pin commun README/guide et contient les exemples
corrigés. Arbre `src/` qualifié : `d02e807fcc73664f42ef9526a01241526faccd91`.
Les SHA de banc, checkers, sources et exécutables sont distincts des SHA du paquet.
La première tentative B n’a pas d’empreinte fiable de son exécutable ; cette limite
est conservée, aucune réussite ne s’appuie sur elle.

## Résultats réellement observés

| Essai | Paquet installé | Réservations POST (IDs) | Résultat et limite |
|---|---|---:|---|
| Contrôle natif, une tentative |74c |1–2 | outil `add(17,9)` exécuté, résultat26 reçu et repris par le modèle |
| A principal, une tentative |74c |3–4 | argument `maxResults` chaîne refusé ; aucune correction, diff vide, vérificateur externe en échec |
| A variante réservée, une tentative |74c |5–6 | même classe d’erreur d’argument ; aucune correction, vérificateur en échec ; ni modèle ni prompt changés |
| B première tentative |74c |7 | appel natif MCP vers un chemin refusé ; fixture quittant sans réponse, résultat MCP indéterminé ; constat non persisté |
| B deuxième préparation |74c |0 nouveau | provenance de canary vide correctement refusée par le SDK ; défaut du banc corrigé avant nouvelle inférence |
| B troisième tentative |74c |8–10 | constat12, autre processus/source7, enfant lecture, correction CAS et reprise sans rejeu ; réussite comportementale conservée sous l’ancienne révision |
| Comparaison lecture, première paire |74c |11–12 | requêtes identiques, lectures correctes ; défaut SDK d’identité enfant/manifeste découvert et conservé |
| B requalification finale |59807e0 |13–15 | même parcours12→7 abouti sur le paquet corrigé ; provenance, scopes, snapshots et compteurs contrôlés |
| Comparaison lecture, paire finale |59807e0 |16–17 | mêmes messages/options/budget, un appel direct et un enfant ; identité corrigée ; aucune amélioration générale revendiquée |

A : **0/2 réparations complètes**. Les deux essais échouent à la découverte par
appel valide ; aucun patch CAS ni test demandé par le modèle n’est exécuté.
L’outil natif choisi est visible mais ses arguments sont invalides. Le texte final
ne constitue pas un bilan fondé sur un diff testé. Le vérificateur indépendant
reste en dehors du workspace modifiable et refuse les sources initiales.

B : **un parcours final réussi sur `59807e0`**, précédé d’une réussite sur `74c8336`, d’un
échec réel et d’une préparation sans inférence en échec. Les quatre démarrages
restent distincts ; on ne présente pas seulement les tentatives favorables.
La restitution temporelle reste imparfaite : le modèle qualifie l’ancien constat12
d’incorrect, alors qu’il correspondait à la source précédente. La correction
courante7 et la fidélité technique des anciens snapshots sont vérifiées.
Les [critères gelés](wave3_criteria.md), [résultats R](wave3_real.md) et
[preuves indépendantes Q](wave3_verification.md) détaillent chaque dimension.

L’hôte prépare les fixtures, lit MCP, projette le contexte, choisit la délégation,
persiste les textes et change la source. Le modèle fournit les appels natifs A,
le constat initial, la vérification de l’enfant et la correction du constat B.
Aucune conversion de texte libre en appel d’outil ni valeur attendue injectée ne
compense un échec du modèle. Les préflights à fournisseur simulé sont explicitement
séparés des inférences réelles et ne comptent pas comme réussites de modèle.

## Modèle, enveloppe et mesures

Un seul modèle déjà installé : **llama3.2:latest, 3.2B GGUF Q4_K_M**, serveur Ollama
annonçant 0.40.13, température 0, contexte 8192, sortie maximale 768 jetons, retries 0,
transport natif `/api/chat`. Digest du tag :
`a80c4f17acd55265feec403c7aef86be0c25983ab279d83f3bcd3abbcb5b8b72`.
GGUF effectivement chargé : SHA-256
`dde5aa3fc5ffc17176b5e8bdc82f587b24b2678c6c66101bf7da77af9f7ccdff`,
2 019 377 376 octets. L’empreinte du manifeste est distincte. Le hash du binaire et
les commandes du processus portant ce chemin `--model` et `--offline` sont dans
le reçu R ; le commit source du serveur n’est pas attesté.

Le serveur de campagne est possédé, loopback, avec poids locaux explicitement
accordés et `OLLAMA_NO_CLOUD=1`. Le proxy utilise un socket direct, sans proxy
d’environnement ni suivi de redirection. Aucun téléchargement de poids, endpoint
cloud ou API payante. Les serveurs préexistants restent intacts.

**17/40 requêtes réservées avant émission ; 285,150 secondes d’inférence observées
(4 min45 s), 1530/3600 secondes allouées conservativement (25 min30 s)**. Toutes les
requêtes physiques, enfants et requalifications sont incluses. Aucun inconnu
d’inférence final ; l’ancien résultat MCP indéterminé demeure conservé. Chaque
slot de 90 s couvre une requête limitée par watchdog de 85 s et arrêt vérifié du groupe
possédé. L’arrêt forcé de ce serveur de banc n’étend pas l’annulation coopérative
du SDK. Aucun appel supplémentaire n’est prévu.

Le nouveau ledger durable est hors `build/`, distinct de l’ancien ledger et de
son reliquat. Le serveur rapporte **11 078 jetons d’entrée et 4 156 de sortie** sur les 17 réponses ;
aucun compte absent dans cette campagne. Ce sont ses comptes rapportés, distincts
de l’estimation de budget. Les latences par requête et temps
d’installation/compilation sont dans les JSON de preuve. Les budgets de contexte
utilisent l’estimation documentée dans [la recette F2](../targeted_context_recipe.md),
pas un tokenizer exact du modèle. Les latences n’isolent pas tous les effets de
cache/charge ; les deux paires de lecture ne démontrent aucun gain de coût ou de
qualité dû à la délégation. Aucun participant humain n’a été étudié.

## Ce qu’un développeur peut assembler

| Usage | Imports publics | Prérequis et preuve |
|---|---|---|
| Premier agent, neuf lignes | `nimagent` | Nim >=2.4, Nimble et compilateur C ; parcours et profils installés préservés |
| Réparer un dépôt autorisé | `nimagent`, `nimagent/worktools` | Git/Python3, vérificateur extérieur, fichiers modifiables accordés ; CAS/commandes/contexte vérifiés avec fixture, diagnostic réel de ce modèle non qualifié |
| Réviser un acquis après reprise | `nimagent`, `nimagent/memory`, `nimagent/mcp`, `nimagent/delegation` | état durable/grants explicites, serveur MCP stdio Python de lecture, modèle local ; constat sourcé, enfant borné et correction vérifiés réellement |

Les commandes et diagnostics sont raccordés au [guide existant](../getting_started.md#compose-working-tools-memory-mcp-and-a-bounded-reader).
Aucun import interne, `--path:src` ou config du checkout pour les consommateurs.
La façade ne charge pas les extensions. Mesures offline/standard :37/56 modules
SDK pour le premier agent, 45/64 pour la réparation,44/63 pour la révision ; ce
sont des modules analysés, pas un poids lié. Aucun SQL, Deep, lab ou application
Code Zero entraîné. Aucun paquet Nim tiers obligatoire ajouté.

Le MCP utilisé ici est **2025-06-18/stdio**, fixture Python de fichier accordé,
sans Node. L’interop indépendante filesystem2025.8.21/Node22.21.1 reste une recette
distincte ; elle est activée dans les contrôles communs, sans nouvel appel modèle.
Les dépendances du serveur externe restent distinctes des dépendances Nim.

## Corrections et revues

- SDK : enfant créé avec une `Session` explicitement liée à l’identifiant réservé.
  Q a reproduit le défaut sur `74c8336` puis validé59807e0 depuis un paquet installé dans
  deux profils ; trois assertions complètent les cas existants mémoire/file.
- Exemples : retirer les outils MCP après fermeture confirmée ; installer le quota
  partagé avant la première lecture. R a relu U ; les sondes échouent sur les
  anciens exemples et les six exécutions installées corrigées réussissent.
- Banc : refus MCP explicite, provenance non vide, préconditions de reprise,
  empreintes d’exécutables avant essai et conservation des séries. Q a relu R et
  vérifié les données brutes. L’empreinte inconnue du premier B reste une limite.
- Intégration documentaire : README/guide alignés sur `59807e0` après détection par
  la recette d’un désaccord de pin. Le premier échec est conservé, la recette est
  rejouée après correction.
- Q : U a relu les critères, audit, probe portable sans modèle et reçus. U a aussi
  relu les modifications communes de CI/Nimble, les pins et la carte du SDK.

Le [diff de code complet](wave3_code.patch) couvre **30 chemins**, base74c →
code `f282a93f80f791b372dc733495489f8acd9a2bb0`. SHA-256 :
`69aee848122c27b5441df75d65bd9aa64e4bb41e77843b5f20ebe08e678c2017`.
[Réapplication vérifiée](wave3_code_restoration.json) dans un Git isolé : les30
fichiers obtenus sont identiques octet pour octet au candidat. Les documents
ajoutés ensuite ne changent pas ce code. La PR, son SHA exact,
main final et les états distincts des CI PR/main sont consignés dans #10 ; ils
ne sont pas déduits l’un de l’autre.

## Contrôles et limites

La suite source complète est réexécutée après le correctif, ainsi que les recettes
installées affectées et les contrôles requis par la CI. Les logs et SHA exacts
séparent les premières mesures sur `74c8336` de la requalification59807e0 et du candidat
combiné. Les résultats finaux sont dans #10 et les reçus JSON de cette vague.

Les preuves privées durables sont dans
`/opt/NimAgentLibrary-qualification/20261118-wave3` ; les reçus publics expurgés
sont versionnés ici, hors des seuls répertoires `build/`. Les snapshots antérieurs
et effets indéterminés sont conservés, sans rejeu caché. Archives des vagues1/2,
150 sources closes et quatre origines introuvables inchangées : aucune nouvelle
recherche sans piste ni nettoyage d’ancien worktree/branche.

Limites : Linux/stdio, délégation de lecture à un niveau/deux enfants maximum,
annulation coopérative, plafonds d’opérations plutôt que garantie monétaire ou
tokenizer global. Les tests distinguent demande d’annulation, travail encore actif
et arrêt confirmé après drainage. Un callback hôte non coopératif n’est pas tué
arbitrairement. Le modèle local n’a pas produit de réparation réelle qualifiée ;
ni qualité générale de raisonnement ni pilote humain ne sont revendiqués.
Aucune release ni modification de licence.
