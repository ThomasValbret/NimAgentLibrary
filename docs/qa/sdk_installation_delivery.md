# Livraison — installation reproductible du SDK

Base : `de886e394684e2f4d2d229f19712e0048504dd05`, arbre initial propre,
branche `fix/sdk-installation-guide`. Aucun `AGENTS.md` local ;
`CONTRIBUTING.md` demande des changements limités. #5 et #6 étaient ouvertes,
avec CI réussie ; #6 ciblait `feat/sdk-simple-api`. Cette branche dépend de #6
et cible `feat/sdk-tool-async-meta`. Les deux lots et les corrections d'alias
sont présents ; aucun fichier sous `src/` n'est modifié.

## Canal, version et provenance

| Vérification | Résultat observé le 2026-11-16 |
|---|---|
| GitHub | Dépôt privé ; accès Git/GH préconfiguré, sans jeton ajouté aux commandes |
| Index Nimble officiel rafraîchi, environnement neuf hors projet | Pas d'entrée `nimagent` ; installation par nom : code 1, `Package nimagent@any version not found` |
| Manifeste | `0.2.0`, version de développement à associer au SHA complet |
| Tag existant `v0.2.1` | Pointe vers `1b54c63b66989a9bae3c16164b5ad414b3529dbd`, manifeste `0.2.0`, antérieur aux lots ergonomiques |
| Releases GitHub | Aucune ; aucun tag/release créé pour ce lot |
| Acquisition distante | Clone HTTPS autorisé et ZIP via l'API GitHub authentifiée réussis |
| ZIP | Commentaire et racine portent le SHA complet ; extraction sans `.git`, reçu `SOURCE_REVISION` conservé |

Le canal principal est **sources identifiées puis installation locale**.
Le snapshot fixé dans les guides est
`ff8518a4bea3167cf479f8e228814581a3c3d67e` : il contient lui-même les exemples,
les guides et la recette avec caches isolés ; son manifeste reste à 0.2.0. Les 80 fichiers Nim installés sont identiques aux
sources, avec la même empreinte de contenu pour clone et ZIP. La
contrainte consommateur `nimagent == 0.2.0` résout cette copie déjà installée ;
elle ne donne ni accès au dépôt ni verrouillage du commit. Un répertoire Nimble
neuf et `SDK_SOURCE_REVISION` accompagnent chaque snapshot. Les guides existants
README, Getting started et Compiled agents portent le parcours ; pas de guide
concurrent ni de changement de version, licence ou activation.

## Preuves indépendantes

`tests/sdk_installation_acceptance.py` reprend le programme et le manifeste
**directement dans le guide**, réutilise `sdk_acceptance.Fixture` et son client
existant. Pour clone et ZIP : installation réelle dans un répertoire Nimble
isolé, contrôle des 80 fichiers Nim copiés (aucun lien symbolique), projet propre
extérieur, compilation, déplacement des seules sources temporaires, recompilation
forcée dans un cache neuf, puis exécution d'un véritable outil dont `42` est
inspecté dans la mémoire publique et reçu par la fixture.

La recette vérifie les builds documentés standard, TLS, release, release+TLS,
minimal, CLI et minimal+CLI après déplacement. Elle ne compile aucun consommateur
avec `--path:src` et n'hérite pas du `config.nims` du dépôt. L'installation et le
build depuis l'archive ne dépendent pas de Git dans l'arbre extrait.

Mesures du snapshot documenté `ff8518a`, chronométrées par `perf_counter` sur
cet hôte déjà outillé (caches OS/outils potentiellement chauds). Les deux recettes
finales ont également réussi en parallèle, avec caches de compilation locaux :

| Acquisition de la recette | Première compilation | Fixture réussie après déplacement |
|---|---:|---:|
| Clone local temporaire | 13.157 s | 30.189 s |
| ZIP Git local sans `.git` | 11.721 s | 28.412 s |
| Clone HTTPS autorisé | 13.998 s | 30.777 s |
| ZIP GitHub déjà téléchargé, sans `.git` | 11.554 s | 28.117 s |

15 commandes journalisées pour le clone, 14 pour le ZIP local (13 si le ZIP est
déjà téléchargé). Création des fichiers et déplacement sont automatisés. Une
adaptation préalable de PATH a sélectionné Nim 2.4.0 au lieu du Nim 1.6.14 système ;
Git/GH étaient déjà authentifiés. Zéro intervention interactive pendant la recette
(`-y` explicite). Ni installation de Nim ni authentification initiale n'ont été
chronométrées. C'est un parcours d'évaluateur assisté, pas une étude utilisateur
ou une promesse de temps de premier succès général.

## Commandes et résultats

```bash
nimble --nimbleDir:/tmp/nimagent-install-name-empty -y refresh
# Depuis /tmp/nimagent-name-empty : échec d'index attendu, hors de tout projet
nimble --nimbleDir:/tmp/nimagent-install-name-empty -y install nimagent
# Acquisition ZIP autorisée, sans jeton dans la commande
gh api repos/ThomasValbret/NimAgentLibrary/zipball/ff8518a4bea3167cf479f8e228814581a3c3d67e > /tmp/nimagent-sdk-ff8518a.zip
# Depuis le checkout de packaging, Nim 2.4.0 / Nimble 0.26.2 sur PATH
nimble sdk_installation_acceptance
python3 tests/sdk_installation_acceptance.py --source-repo https://github.com/ThomasValbret/NimAgentLibrary.git --archive /tmp/nimagent-sdk-ff8518a.zip --report build/sdk-installation-final-remote.json
nimble -y test
nimble -y examples
nimble sdk_acceptance
nimble sdk_async_acceptance
nim c -d:release -d:ssl -d:nimagentMinimal --path:src -o:build/profiles/installation-minimal examples/example_compiled_binary.nim
git diff --check
```

Résultats : 52 programmes de test réussis, 17 exemples compilés, recettes SDK
existantes réussies (28 et 18 résultats d'outils), nouvelle recette réussie
(2 résultats d'outils après déplacement). Un premier essai de la recette avait
omis de transmettre `SDK_REV` à son sous-shell ZIP ; le problème de harnais a
été corrigé avant les mesures finales, sans défaut SDK ou réseau associé.

Un essai lancé en parallèle partageait le cache global `agent_r` avec des
profils TLS différents et a échoué au link sur des symboles OpenSSL manquants.
Les commandes documentées et la recette utilisent désormais un cache **local au
projet et distinct par profil** ; les parcours isolés ont ensuite réussi. Aucun
changement du SDK ni attribution de cet échec au réseau.

Le ZIP distant contrôlé a pour SHA-256
`2666b0166e40ae855f2a8bb2ca1fb9c317fb50f8609575b0adf5a2df81761a60`.
Le SHA-256 du manifeste trié des 80 fichiers Nim installés vaut
`3534c8c0ee988e9fffb4e451efae8520028acb8573fd1b614df2e436f964b580`
pour les quatre parcours. Ces contrôles de contenu complètent les reçus de révision.

## Limites explicites

Validation : Linux x86_64, backend C, Nim 2.4.0, Nimble 0.26.2, GCC 13.3.0,
Python 3.12.3, glibc 2.39. La compilation TLS est vérifiée ; aucune inférence HTTPS
réelle. Index Nimble, clone et ZIP nécessitent leurs téléchargements ; ce sont
des preuves séparées de l'installation locale. La fixture n'est pas Ollama.
Aucun modèle réel téléchargé ou exécuté, aucun fournisseur payant (dépense 0).
Windows, ARM64, JS, Chronos et conteneurs non validés. Les budgets durables
restent un chantier distinct indispensable avant les campagnes payantes.
Aucune fusion de PR ni publication de release.
