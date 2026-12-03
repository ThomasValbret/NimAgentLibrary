# Composer un agent et normaliser ses messages

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`composition.md`](composition.fr.md), le texte français fait foi.

Le parcours minimal reste `import nimagent` et `newAgent()`. Importer une
extension rend ses fonctions disponibles. L’hôte enregistre les outils et
active les extensions sur l’agent de son choix. Le consommateur exécutable
[progressive.nim](../examples/composition/progressive.nim) configure une
seule instance par étapes, y compris une stratégie Hashline imposée.

Organisation du travail, transmission progressive, forme du résultat et
observation sont des dimensions séparées : voir
[runtime_composition.md](runtime_composition.fr.md). `onChunk` et `observe` ne
remplacent pas `executionMode`.

## Décision d’architecture

Les adaptateurs décodent le protocole dans le type `Message` existant (N1).
Les blocs texte, image et outil pris en charge utilisent des références
ordonnées aux valeurs canoniques lorsque le protocole les entrelace.
Les nouveaux champs de session sont facultatifs à la lecture. Une ancienne
session sans provenance ou usage rapporté conserve ces inconnues.

Le ReAct non streamé examine la raison de fin avant de présenter les appels
structurés au registre de normalisation. Chaque appel conserve son nom, sa
position et son identifiant. Les règles agissent sur les arguments de cet
appel uniquement. Le texte assistant, les images et les résultats d’outils
restent des données. Aucune conversion texte vers outil n’est fournie.

* N2 accepte une unique enveloppe de présentation autour d’un objet JSON.
* N3 vérifie le lexique JSON strict, les clés dupliquées, la profondeur et le schéma présenté.
  Le seul changement spécialisé livré est l’ajout d’un LF terminal au champ
  `patch` de l’éditeur Patch. La proposition passe ensuite par le dispatch,
  le verrou et le contrôle de révision A2. L’inspection du diff, sa
  prévisualisation Git et la vérification finale du worktree restent actives.
  Une réparation exige un hunk dont le préimage est unique et correspond à
  sa position déclarée. Une insertion sans contexte exige un fichier vide.
  Le postimage reconstruit doit correspondre aux octets de la prévisualisation.
  Les hunks multiples, les déplacements de contexte, les compteurs erronés et
  les marqueurs de fin de ligne non attestés restent à reformuler.
* N4 transmet les refus de schéma au diagnostic de dispatch B2. Le refus
  `unproven_patch_target` permet à B2 de demander une clarification.
  La réussite métier appartient au vérificateur de l’hôte.

En sortie, Chat Completions conserve les arguments chaîne. Les protocoles qui
exigent un objet refusent une ancienne représentation qu’ils ne peuvent
sérialiser fidèlement. Leurs enveloppes sortantes respectent le rôle et le
lien de chaque résultat d’outil. Les fragments SSE suivent les décodeurs des
adaptateurs. Le binding optionnel refuse le streaming, le mode direct et
Plan-and-Execute avant envoi.

## Réglages progressifs

* `agent.enableNormalization()` attache les règles par défaut.
  `defaultNormalization()`, `putRule`, `removeRule` et `maxBytes` permettent
  de modifier une valeur et de rattacher le registre. La limite par défaut
  est de 64 Kio avec un maximum hôte de 1 Mio, 16 règles et 48 niveaux JSON.
  Une passe par couche s’exécute dans l’ordre configuré. Une enveloppe doit
  déjà contenir un objet conforme au schéma. Le déballage préserve les octets du contenu JSON, y compris ses échappements. Le module facultatif
  `nimagent/normalization/regex` capture entre deux délimiteurs littéraux
  échappés. Toute capture personnalisée doit être identique à la tranche
  autorisée. Une capture personnalisée est du code Nim de confiance fourni par l’hôte. Celui-ci borne son calcul et en change la version lorsqu’il la modifie.
* `exposeTools` et `exposeSkills` réduisent la vue. Une liste vide explicite
  masque tout. Chaque description utilise le slot `tool.<nom>`, chaque skill
  `skill.<nom>`. `customizePrompt(owner,id,PromptChange(...))` accepte
  `before`, `replacement`, `after` et `omit`. Les instructions de module
  occupent `module.instruction`. B2 résout son slot `adaptation.instruction`
  à chaque assemblage. Le prompt global reste celui de la session.
  `presentationOptions` donne une copie modifiable à rattacher avec
  `configurePresentation`. `excludedModules` masque les outils et fragments
  du module. `disableBehavior` et `disableNormalization` détachent les
  capacités correspondantes. Les changements de présentation passent par
  l’assembleur de contexte actuel et les contrôles d’appel habituels.
* `choosePreset` et `configurePreset` utilisent B2 et ses faits qualifiés.
  Conversation autorise une réponse ordinaire. Structuré utilise les schémas
  habituels. Guidé ajoute une instruction brève et propose la normalisation
  par défaut. Un refus explicite de normalisation, une instruction hôte, un
  filtre de présentation ou un choix d’éditeur gardent priorité. Le plafond
  de contexte confirmé de B2 s’applique aux trois profils. L’hôte peut
  demander un profil avec `some(bpGuided)`, sans qualifier le protocole.
  Pour une liaison spécialisée déjà active, transmettre le résultat de
  `presetPolicy` à `configureEditing` conserve son diagnostic
  de domaine. `forceEditStrategy` fige la sélection automatique jusqu’à
  `releaseEditStrategy`. Les permissions et mandats sont évalués au dispatch.

La vue de présentation active est en lecture seule. Le dispatch vérifie la sélection effective de l’inférence et les autorisations. Les mutations se font entre runs, après réconciliation. Une session durable
avec extension active requiert un rattachement par l’hôte. Les faits
persistés identifient les contrats par empreinte. Les décisions utilisent
le journal commun et les entrées de session normales. Les événements de
normalisation contiennent les empreintes, le validateur et le statut.
Une entrée dépassant la limite conserve sa taille et une empreinte inconnue.
La proposition privée reste dans la session nécessaire à la conversation.
Le reçu d’édition et l’oracle portent sur le fichier réellement obtenu.

### Propositions et historique privé

L’entrée assistant contient une seule séquence d’appels. Ses arguments sont ceux
présentés au dispatch. Pour chaque appel transformé, le champ facultatif
`SessionEntry.originalToolArguments` conserve l’index et la chaîne reçue à la
frontière du runtime. Les deux représentations sont persistées dans la même
entrée privée avant le premier effet du tour. Un appel inchangé ou refusé
conserve sa chaîne dans le message. Les anciennes entrées restent lisibles.
Le journal relie chaque validation et chaque action au couple
`sessionMessageId`, `callIndex`, ainsi qu’à l’inférence par `parentActionId`.
La projection fournisseur lit uniquement `entry.message`. Chat Completions
transmet la chaîne effective. Anthropic, Ollama et Gemini exigent un objet JSON strict.
Un historique ambigu, par exemple deux clés identiques, termine le run en
erreur fournisseur pendant la construction du corps, avant le POST.

Gemini transmet au runtime la raison de fin du candidat, en réponse JSON et en
SSE. Avec `MAX_TOKENS`, le runtime rend un résultat partiel et conserve le
texte du tour. Les appels d’outils de ce tour restent sans effet.

Après une troncature en Direct ou ReAct, la session garde aussi les blocs
de contenu ordonnés fournis par l’adaptateur. Par exemple, après réouverture,
Anthropic Messages en JSON reçoit le texte, l’image et le texte final à leurs
positions d’origine. Les appels tronqués et leurs références sont retirés
avant la sauvegarde. Les sessions historiques dépourvues de blocs ordonnés
continuent à utiliser la représentation historique de leur fournisseur.

### Compteurs Gemini

En JSON et en SSE, `result.usage.hasCounter(ucInput)` indique par exemple
si le nombre de tokens d’entrée est connu. Un total seul reste accessible
via `ucTotal`. Les entiers des champs absents gardent leur valeur par défaut.
`tokenUsageToCostsJson(result.usage)` exporte les seuls compteurs disponibles,
y compris les zéros explicites. Sans mesure, il rend `null`.

Les événements SSE d’une requête sont des relevés cumulatifs. Le dernier
relevé contenant au moins un compteur valide fait foi, y compris lorsqu’il
est limité au total. Un événement sans compteur laisse le relevé précédent
intact. Entre inférences, le runtime additionne les mesures reçues ; pour
les relevés détaillés, il expose dans l’export la répartition commune aux
mesures additionnées. Une inférence sans mesure ne contribue pas au coût
observé. Les anciennes sessions et les adaptateurs à indicateur global
conservent leur convention historique.

### Étendue des points d’extension

`putRule` ajoute ou remplace une enveloppe littérale par son identifiant.
`removeRule` la retire. Le module regex optionnel fournit la même opération
avec des délimiteurs échappés. La capture doit restituer exactement la
tranche intérieure. Le registre livre aussi la règle spécialisée
`git.terminal-lf` pour le chemin Patch gardé. Les validateurs Git, de mandat,
de révision et de postimage restent responsables de l’application.

Pour remplacer entièrement ce traitement, un hôte peut appeler
`agent.attachNormalizer(callback, digest)` au repos. Le callback reçoit un
appel structuré déjà décodé, son schéma présenté et la disponibilité du chemin
Patch gardé. Le SDK conserve l’identité et l’ordre des appels, la préimage
des transformations, la projection, le dispatch et ses contrôles. Le code
Nim hôte est responsable de ses limites, de son déterminisme, de sa
validation stricte, de la préservation du sens et des reçus sans contenu
privé dans `CallAdjustment.receipts`. Il doit versionner son contrat et
rattacher la même implémentation lors d’une reprise. Le SDK journalise ces
reçus et ajoute leurs références de session. Un texte assistant reste du texte.

### Présentation effective et choix hôte

Le lecteur automatique de session utilise le propriétaire `artifacts` et le
slot `tool.artifactRead`. Les quatre opérations de `PromptChange` s’appliquent.
`omit` vide la description. Le filtre d’outils permet de masquer le lecteur.
Un lecteur explicitement enregistré garde son propre propriétaire.
L’instruction commune d’un module d’outils dépend des outils sélectionnés
pour l’inférence. Pour `skills`, elle participe lorsqu’au moins un skill
sélectionné fournit du contenu. Si tous ses skills sont masqués, omis ou vides,
le fragment commun est omis. Une modification du fragment commun conserve
la sélection des skills individuels.

Lorsqu’un éditeur est déjà lié à B2, une demande de stratégie incompatible
échoue au repos avant toute mutation. Pour imposer un nouveau choix, appeler
`agent.configureEditing(editor, AdaptivePolicy(mode: pmFixed,
overrideTechnique: "hashline"), task)` puis
`editor.forceEditStrategy(agent, esHashline)`. Relâcher au préalable une
ancienne préférence explicitement épinglée avec `releaseEditStrategy`.
La liaison conserve le diagnostic d’édition et les compteurs de la session.
Le [consommateur installé](../tests/accept_composed_editor.nim) exécute cette
séquence avec Patch et Hashline, vérifie le fichier, puis rouvre chaque
stockage dans un deuxième processus.

## Qualification

`bash scripts/qa/integration_ci.sh` lance la CI indépendante sur un commit
propre. Le banc déterministe compare le même appel enregistré sur deux
checkouts. Le fichier de fixture et son oracle sont indépendants du SDK.
Le worker ne possède aucun transport fournisseur.

```sh
nim c -d:nimagentProfile=offline --path:src -o:/tmp/b3-replay examples/comparison/replay_normalization.nim
python3 examples/comparison/test_normalization_replay.py /tmp/b3-replay
python3 examples/comparison/test_normalization_controls.py /tmp/b3-replay /tmp/b3-controls.json
python3 examples/comparison/replay_normalization.py /tmp/nimagent-ten-run docs/qa/adaptation-audit.csv /tmp/b3-replay /tmp/b3-private-results
```

Le dernier répertoire doit être neuf. Le contrôleur contrôle les empreintes
publiées des journaux, le commit de base, les résultats historiques et
l’oracle en octets. Chaque proposition est rejouée isolément sur un checkout
neuf. Les coûts fournisseur, la qualité du modèle et sa réponse à un feedback
différent restent inconnus.

La qualification du correctif sur `13111f8` couvre les corps de requêtes, les
refus et les éditions Patch et Hashline depuis le paquet installé. La première
qualification B3 reste archivée. [Reçu du correctif](qa/composition-fidelity-ci.json) · [Bilan des huit demandes](qa/b2_b3_integration.md#cloture-b3)
