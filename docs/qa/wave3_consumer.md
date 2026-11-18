# Vague 3 — exemples et consommateurs installés

Les deux exemples complets utilisent les points d'entrée publics existants, sans
changement du runtime. Le premier agent garde neuf lignes et `import nimagent`.
Les instructions de lancement et diagnostics sont raccordés au
[guide existant](../getting_started.md#compose-working-tools-memory-mcp-and-a-bounded-reader).
Aucune étude avec des développeurs humains n'a été réalisée.

## Révision, installation et résultats

Paquet installé figé après corrections : `3ea6cdfa2399dde6ec4d7a3185fa03c575ebb339` (branche auteur
`wave3/usability`, base `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`).
Les exemples et fixtures sont pris dans ce même snapshot. Le checkout d'installation
est déplacé avant compilation dans un projet extérieur, avec Nimble et caches
isolés. Aucun import interne, `--path:src` ou `config.nims` du checkout consommé.
Les listes de modules et sorties sont dans le
[nouveau relevé machine expurgé](wave3_consumer_requalified_evidence.json), conservé hors `build/`.

Commande de répétition depuis la source qualifiée, avec Nim >=2.4 sur PATH et
TMPDIR extérieur au checkout :

```bash
python3 tests/wave3_acceptance.py --revision 3ea6cdfa2399dde6ec4d7a3185fa03c575ebb339
```

**6/6 exécutions installées passent**, soit trois programmes dans deux profils.
Les branches réelles Ollama des deux exemples sont également compilées, sans
être exécutées par U. Nombre de requêtes modèle émises par U : **zéro**.

| Programme | Profil | Imports SDK | Modules SDK analysés | Compilation principale | Scénario fixture vérifié |
|---|---|---:|---:|---:|---:|
| quickstart | offline | 1 | 37 | 4.012 s | 0.003 s |
| repair | offline | 2 | 45 | 4.109 s | 0.314 s |
| revision | offline | 4 | 44 | 5.076 s | 2.611 s |
| quickstart | standard | 1 | 56 | 5.612 s | 0.005 s |
| repair | standard | 2 | 64 | 6.023 s | 0.245 s |
| revision | standard | 4 | 63 | 6.109 s | 3.115 s |

Le nombre de modules analysés n'est pas un poids binaire ni un coût d'inférence.
Installation Nimble : **1.222 s** ; copie/configuration des exemples :
**0.001 s**. Nim2.4/GCC/Python étaient déjà disponibles ; leur
préparation n'est pas mesurée. Aucun modèle n'est utilisé/préparé par cette recette.
Le temps du scénario comprend la préparation locale ; pour B, les deux processus,
la compilation du readback indépendant et son exécution. Il ne mesure pas une
latence de modèle ni un temps de première utilisation humaine.
Ces temps locaux de fixture ne prédisent pas les latences d'un modèle réel.

## Deux défauts d'usage corrigés après les essais réels

R a observé qu'une phase de constat pouvait encore proposer un outil MCP alors
que son serveur avait été fermé. Le correctif `2e0ad4d` vide explicitement le
registre après la fermeture confirmée, avant toute inférence de constat. La
fixture exige alors un schéma d'outils vide. La sonde utilisant l'ancien exemple
`4db9b59` et cette nouvelle assertion échoue effectivement ; aucune inférence
réelle n'est nécessaire pour reproduire ce défaut de disponibilité des outils.
Les six exécutions installées et deux compilations réelles réussies sur le SHA
intermédiaire `2e0ad4dc265e4b68c4e1b26d0f8fe360c65820c3` restent dans
[leur reçu distinct](wave3_consumer_mcp_closed_evidence.json).

Le coordinateur a ensuite relevé que le plafond partagé de démarrages d'outils
était installé seulement après la lecture MCP dans le mode verify, et absent du
mode observe. Le correctif `3ea6cdf` construit le contrôleur avant tout dispatch.
La sonde pré-dispatch instrumentée exige le même quota présent et encore à zéro :
l'ancien exemple `2e0ad4d` échoue, le nouveau passe. Après la vraie lecture MCP,
le compteur vaut1 ; il reste1 après la conclusion et après l'enfant sans outils.
Le runner contrôle ces valeurs dans les deux processus.

La nouvelle série ci-dessus réinstalle le SHA corrigé exact, réussit **6/6**
exécutions et **2/2** compilations des branches réelles, toujours sans inférence.
Les preuves initiales `4db9b59` restent intactes dans
[leur JSON d'origine](wave3_consumer_evidence.json) ; aucun résultat ancien n'est
réattribué au nouveau code. Le nouveau JSON conserve les deux sondes ciblées et
leurs révisions. R a relu et approuvé les deux correctifs ; ce sont des usages
raccordés aux API publiques existantes, sans modification du SDK ni de réponse
attendue ou du prompt pour masquer une erreur du modèle.

## API et prérequis

| Usage | Imports publics exacts | Prérequis opérationnels |
|---|---|---|
| Premier agent | `nimagent` | Nim2.4+, Nimble, compilateur C ; fixture locale pour cette preuve |
| [Réparer](../../examples/example_usage_repair.nim) | `nimagent`, `nimagent/worktools` | Git, Python3, dépôt jetable suivi, vérificateur extérieur ; modèle local natif pour exécution réelle |
| [Réviser](../../examples/example_usage_revision.nim) | `nimagent`, `nimagent/memory`, `nimagent/mcp`, `nimagent/delegation` | Python3 pour le petit serveur MCP stdio, état durable accordé explicitement ; modèle local pour exécution réelle |

Aucun paquet Nim tiers requis. La façade n'entraîne pas mémoire éditable, MCP,
délégation ou worktools. La réparation n'entraîne aucune extension M/X/D.
Aucun parcours ne charge SQL, Deep, lab ou l'application Code Zero. Offline vérifie
l'absence de HTTP/OpenSSL/vectoriel ; standard conserve les fournisseurs/vectoriel
préexistants. Les exemples réels sélectionnent le profil Ollama explicitement.

Le serveur fourni est une fixture Python de lecture d'un fichier accordé,
**MCP2025-06-18**, sans dépendance Node. Ce n'est pas une nouvelle preuve d'interop
indépendante : celle de filesystem2025.8.21 reste dans le reçu de vague2.
Les exécutions réelles exigent un serveur Ollama loopback et des poids locaux déjà
installés ; il faut en vérifier l'origine, sans téléchargement ou fallback implicite.

## Ce qui a été réellement vérifié

**Réparation.** Le même exemple est compilé avec une branche fixture explicite.
Le fournisseur déterministe demande search/read/edit CAS/verify via le dispatch
normal. Les vrais octets du petit dépôt changent de soustraction en addition.
Le vérificateur Python hors du périmètre d'écriture confirme deux sommes ; son
empreinte reste identique. Le diff et le bilan fixture sont contrôlés. Le contexte
borné initial vient d'une lecture publique autorisée. La décision de correction
est codée dans la fixture et ne constitue aucune preuve de diagnostic par modèle.

**Révision.** Un premier processus lit réellement le fichier par MCP, persiste le
constat30 avec provenance puis se ferme. L'hôte passe la source à7. Un second
processus retrouve la fiche, relit MCP, observe la nouvelle révision et choisit de
lancer un enfant borné en lecture, au contexte explicitement projeté. Le fournisseur
fixture renvoie la correction7 ; la mémoire est mise à jour par CAS. Un troisième
readback indépendant vérifie texte courant, révision nouvelle, provenance changée,
ancienne révision encore fidèle et absence de fiche sous une mission non accordée.
Le résultat enfant porte le bon parent. Le serveur MCP est fermé après lecture,
y compris lorsqu'une lecture échoue. Les décisions constat/correction sont
simulées, les fichiers/processus/stockages/transports sont réels.

Les tests de reprise sans rejeu, invalidation des dérivés, budgets et annulation
ne sont pas dupliqués ici : Q réutilise leurs contrats installés sur les chemins
concernés. Cette petite recette ne transforme pas une réponse modèle achevée en
vérité garantie. Le banc réel R conserve séparément ses tentatives et échecs.

## Essais conservés et revue

Un premier essai `6dcc134` a échoué avant installation/exécution sur une
indentation Python du banc ; correction ciblée `1026078`. Cette révision a ensuite
réussi les six exécutions et deux compilations réelles. Le correctif d'exemple
`4db9b59` ajoute une fermeture MCP sur échec de lecture ; la recette complète a
été répétée avec succès sur son SHA exact historique. Les nouvelles corrections
et séries sont consignées séparément dans la section dédiée ci-dessus. Aucun de ces essais n'a
consommé une requête modèle.

U a relu les critères/verificateurs Q et le raccordement documentaire commun,
avec self-test et deux probes positifs indépendants ; reçu
[de revue](wave3_consumer_review.json). La revue des exemples par un auteur distinct
et l'intégration finale sont consignées par le coordinateur, sans réécrire cette
révision de preuve. Une correction de code exige une nouvelle série installée.

Limites conservées : Linux/stdio, délégation de lecture, annulation coopérative,
plafonds d'opérations et aucune garantie monétaire générale. Aucun raisonnement
réel, gain de délégation, pilote humain ou généralisation multiplateforme n'est
revendiqué par U.
