# Recette consommateur — vague F1/F2/F3

La recette `python3 tests/wave1_acceptance.py` installe un snapshot Git du SDK
avec un répertoire Nimble isolé, déplace les sources d’installation et compile
les consommateurs dans un projet extérieur, sans `--path:src`. Elle utilise les
points d’entrée publics et des fixtures déterministes ; aucun service modèle,
serveur ou appel payant n’est requis. Les inférences des fournisseurs scriptés
ne constituent pas un gain de raisonnement réel ou un pilote utilisateur.

## Socle vérifié et revue F3

Base SDK : `bf22665ece77d7149dbe61df959a6024bf6b26f3`, avec candidat F3
`317761e0e378fd4a9d35741e4e33473a299c0937` (copie cherry-pick Q `fc1e8cb`).
La [preuve mesurée](wave1_consumer_evidence.json) consigne le snapshot exact,
les imports analysés, la taille du binaire, les bibliothèques, les durées et les
empreintes des programmes consommateurs. Les durées et tailles ne sont pas des
seuils universels.

Le premier agent reste court : le [consommateur quickstart](../../tests/consumers/wave1/quickstart.nim)
contient neuf lignes et un seul import SDK, `nimagent`. `provider_fixture.nim`
est une fixture appartenant au projet consommateur, pas un import interne du SDK.
Elle émet une demande d’outil puis confirme le résultat `42` ; elle ne contacte
aucun modèle. La construction et l’exécution gardent la façade publique.

| Programme installé | Profils | Imports SDK explicites | Modules SDK / totaux offline | Standard |
|---|---|---:|---:|---:|
| Premier agent + outil addition | offline, standard | 1 | 35 / 123 | 54 / 156 |
| Exemple de procédure F3 | offline, standard | 1 | 35 / 122 | 54 / 155 |
| Cinq contrats F3 | offline, standard | 1 | 35 / 129 | 54 / 158 |

Le profil offline ne compile ni HTTP/OpenSSL, ni SQLite, ni mémoire vectorielle.
Aucun de ces consommateurs n’importe le démonstrateur Code Zero, Deep ou le banc
`lab`. Le profil standard conserve ses capacités historiques ; la recette ne
présente pas un simple réexport comme une suppression de dépendances.

Revue distincte F3 : les trois fichiers du candidat ont été inspectés par Q, puis
son exemple et ses tests rejoués depuis le paquet installé. Les cinq scénarios
passent dans les deux profils : confirmation directe sans modèle ; changement de
branche après observation contradictoire ; décision scriptée seulement à l’étape
incertaine ; arrêt/checkpoint/reprise sans répéter un effet confirmé ; crash réel
laissant l’effet indéterminé lors de deux reprises, puis réconciliation explicite
sans répéter l’effet. Aucun défaut bloquant établi. La preuve de reçu local ne
vaut pas une garantie générale exactly-once sur un service extérieur.

## Exécution

Avec Nim >= 2.4.0 sur PATH et un TMPDIR extérieur au checkout :

```sh
python3 tests/wave1_acceptance.py --baseline-only
python3 tests/wave1_acceptance.py --source-repo /chemin/du/candidat --report build/Q/candidate.json
```

`--baseline-only` est la qualification du socle/F3. Elle n’établit pas la réception
complète de la vague. La recette complète doit également exécuter le consommateur
composé F1/F2/F3 lorsque les candidats sont disponibles. Les fichiers de suivi
opérationnel ne sont pas dupliqués ici : les attributions et décisions restent
dans l’[issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
