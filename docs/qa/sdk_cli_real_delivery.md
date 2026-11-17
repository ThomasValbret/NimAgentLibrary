# CLI honnête et premier agent réel

Branche `fix/cli-results-model-selection`, base exacte
`e31b2ae0ce1b4b72d2885beba7eb9544c5b0eaf6` (PR #5–#8 intégrées).
Worktree initial propre ; HEAD distant identique et CI de fusion #8 verte,
run Actions `43962943257`. Instructions CONTRIBUTING lues, aucun AGENTS applicable.

## Clôture vérifiée

La [PR #9](https://github.com/ThomasValbret/NimAgentLibrary/pull/9) est fusionnée.
La [CI du commit de fusion](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/43981041264)
est **entièrement verte** sur `861f3345481c41135744322d2db8570ccd7dae94` :
suites, recettes installées, nouveaux tests CLI, profils et exemples. Aucun
échec à classer ni correctif de code nécessaire pour cette clôture.

| Référence | SHA et rôle |
| --- | --- |
| Installation épinglée par le guide, paquet 0.2.0 de développement | `68cebf72425cfb4ffd3302a3a251b3d9950c4192` ; premier succès, instantané historique 9/20 |
| Candidat installé et qualifié jusqu'au programme littéral du guide | `f615556041ea3e0cc6d037e314106749bae9112c` ; bilan final 16/20 |
| Fusion de #9 | `861f3345481c41135744322d2db8570ccd7dae94` ; arbre identique au candidat, CI après fusion verte |

Ces références restent distinctes ; aucune preuve n'a été réattribuée à un autre
SHA. Les éventuels commits documentaires de clôture ne sont pas de nouveaux
candidats qualifiés par un modèle.

Le [reçu versionné](sdk_cli_real_evidence.json) conserve ses champs historiques
à **9/20** et ajoute `final_closure` : preuve expurgée des réservations 10–16,
run_id/attempt_id disponibles, reprise avec compteur 4→5 et effet unique, hash
SHA-256 du reçu complet `build/cli-live-final.json`, correspondance avec la PR
et instantané des 16 réservations. `build/` reste un complément local ignoré par
Git ; la conservation durable du bilan final ne dépend donc plus de ce dossier
ni de la seule description modifiable de la PR. Le ledger SQLite original est
conservé, consulté en lecture seule ; aucun budget n'a été recréé.

**Solde final inchangé : 16/20 tentatives consommées, 0 USD de frais API,
4 POST et 1 USD restants.** La réservation ancienne n°3 reste indéterminée et
consommée ; son usage est inconnu. Usage retourné connu : 3 245 tokens d'entrée,
212 de sortie ; frais API estimés et réservations monétaires locales : 0 USD,
temps machine non chiffré. Aucun nouvel appel ni contact de participant pendant
cette clôture. Le reliquat n'est ni dépensé ni attribué automatiquement au pilote.

La [fiche de pilote du guide](../getting_started.md#pilot-worksheet-planned-not-yet-run)
prépare 2–3 participants ; ses critères sont des objectifs, sans résultat
utilisateur acquis. **Lot clôturé** : correctifs et qualification terminés sur
le périmètre décrit ci-dessous, limites conservées, aucune relance automatique.

## Deux corrections locales

Avant : consommateur réellement installé, `discard waitFor agent.runCli()` :
succès, partiel, bloqué, suspendu et échec terminaient tous à 0. Les diagnostics
et traces étaient sur stdout, stderr vide. Reproduction : `build/cli-before.json`.

Après : migration d'une ligne vers `quit(waitFor agent.runCliMain())`.
La gestion du processus reste dans l'entrée de l'application ; aucun quit dans
le moteur. Le helper utilise RunResult, conserve stdout pour le texte final ou
partiel et écrit statut/code/run_id, diagnostic et états d'outils sur stderr.
La trace console intégrée est suspendue pour le one-shot, puis restaurée ;
journal opérationnel, JSONL et sinks personnalisés restent disponibles.
Les prompts de confirmation terminal passent sur stderr, politique inchangée.

| Statut | Code processus |
| --- | ---: |
| rsCompleted | 0 |
| rsFailed / erreur I/O CLI | 1 |
| rsPartial | 2 |
| rsBlocked | 3 |
| rsSuspended | 4 |
| Configuration CLI invalide | 64 |

`runCli(): Future[string]` reste compatible, y compris sa conversion de texte
historique. Ignorer ce résultat ne propage pas un code de sortie. Un run complété
avec outil échoué reste 0 et affiche `asFailed` séparément. Aide et fermeture
normale de l'interactif : 0 ; chaque tour interactif affiche son propre statut.

Avant : `/model qwen2.5-coder:3b` était interprété comme un fournisseur absent.
Après : seuls les préfixes des six adaptateurs intégrés réservent la forme
`/model fournisseur:modèle`. Les autres `:` appartiennent au modèle sur la
connexion active. `/model -- ID` force un identifiant littéral, même avec un
préfixe réservé. Un adaptateur connu absent de la compilation est refusé.
Aucune découverte réseau ; API/verrous existants réutilisés. PTY réels : tag,
syntaxe explicite, préfixe littéral forcé, deux verrous, adaptateur absent,
historique inchangé et zéro POST lors de ces commandes.

L'[exemple complet](../getting_started.md#5-choose-a-provider-or-change-it-interactively)
reste court. Les consommateurs compilent hors dépôt depuis Nimble isolé,
`import nimagent`, sans import interne, config hérité ou --path:src.

## Qualification réelle et diagnostic

[Preuve expurgée du premier succès](sdk_cli_real_evidence.json). Les anciennes
captures ont été lues : schéma integer/required correct, options bornées,
réponses Qwen 7B sans tool_calls, parsing SDK fidèle. Un appel HTTP direct
avec le corps identique à l'ancien premier appel renvoie également du JSON
textuel sans tool_calls. Cela situe le phénomène observé en amont du SDK,
sans distinguer définitivement modèle, template et serveur. Aucun JSON textuel
n'est interprété librement comme un outil.

Le défaut documenté a ensuite été réellement qualifié : **Ollama 0.40.13,
llama3.2:latest**, digest
`a80c4f17acd55265feec403c7aef86be0c25983ab279d83f3bcd3abbcb5b8b72`, GGUF Q4_K_M.
Téléchargement préalable d'environ 2 Go par `ollama pull llama3.2`, sans nouvelle
instance serveur ni modification de configuration globale.

Sur le paquet installé au commit `68cebf72425cfb4ffd3302a3a251b3d9950c4192` :

- Vrai appel de `add(int,int): int`, un reçu local `20+22=42`, effet exactement une fois.
- Réponse brute native contenant tool_calls, puis requête avec rôle tool / contenu 42 réellement reçue par le serveur ; réponse finale fondée sur ce résultat.
- Changement de modèle vers Qwen2.5-Coder 3B : rappel de 42 sans nouvel outil.
- Changement vers l'adaptateur OpenAI compatible, même serveur/modèle : rappel de 42. C'est un changement de protocole, **pas un second fournisseur réel**.
- Nouveau processus, même FileStorage/session : 4 réservations restaurées, 5 après rappel, un seul résultat d'outil et toujours un seul reçu local.

La première réponse serveur a annoncé 101,7 s sous la charge de l'évaluateur
CPU ; les autres modèles/compilations tournaient sur cet hôte. Le guide ajoute
explicitement `agent.provider.options.timeoutMs = 180_000`. Le défaut SDK de
60 s reste inchangé ; l'ancien premier parcours n'était pas qualifié à froid
sur cet hôte. Le programme de qualification utilise sortie 128 tokens, température
0, retries 0, budget contexte SDK 4 096 et contexte natif par défaut 8 192.
Le guide garde les autres défauts ; son programme littéral a été vérifié séparément
sur le candidat final, avec sortie bornée au défaut SDK de 2 048 tokens.

Qwen 7B a été testé en inférence mais sans outil natif produit. Qwen 3B est
qualifié ici pour la poursuite/réponse depuis l'historique, **pas pour générer un
nouvel appel d'outil**. La seule présence d'un modèle dans /api/tags ne compte
pas comme un test. Aucun accès hébergé configuré : environnement et fichiers
`.envkey`, `.envskeys`, `.env` du projet/parent consultés selon core/config.
Pour qualifier un second fournisseur réel : clé autorisée `OPENAI_API_KEY`,
`ANTHROPIC_API_KEY` ou `GEMINI_API_KEY`, modèle accessible avec outils et endpoint
correspondant ; compilation HTTPS avec `-d:ssl`. Tarifs/disponibilité et borne
monétaire doivent être vérifiés avant son premier envoi.

## Budget et validation

Même SQLite de campagne qu'avant : pas de budget neuf. Trois tentatives initiales,
dont la troisième indéterminée conservée ; comparaison directe = quatrième.
Premier succès complet = cinq POST supplémentaires : instantané **9/20**,
**0 USD de frais API**, **1 réservation indéterminée**, **11 POST / 1 USD restants**.
Le contrôle externe réserve durablement avant forwarding, garde toutes les
réservations et refuse au-delà de 20 POST / 1 USD. Il n'est pas une preuve de
plafond monétaire public du SDK. Modèles GGUF locaux vérifiés, aucun cloud/redirect,
entrée <= 8 192 octets, sortie <= 2 048 tokens (128 pour le scénario de reprise).
Usage retourné, estimations et compteurs manquants restent distincts ; temps
machine non chiffré. Deux refus initiaux du garde de test ont précédé tout
forwarding (contexte natif 8 192 non accepté par un garde limité à 4 096) : zéro
appel modèle, défaut du banc corrigé, pas du SDK. Les retries SDK sont désactivés
dans le scénario de reprise ; ceux du guide restent bornés par son défaut et le
contrôle externe agrégé.

La validation finale a réinstallé le SHA candidat `f615556…`, exécuté le scénario
complet puis le programme littéral du guide : sept POST supplémentaires, soit
**16/20** au total. Le reçu complet reste dans `build/cli-live-final.json` ; sa
synthèse finale expurgée est désormais versionnée dans `final_closure` du
[reçu](sdk_cli_real_evidence.json), en correspondance avec le bilan de la PR.
Les exemples de guide n'activent pas le capture hook : leurs requêtes/réponses et
usages sont observés au proxy, leurs run_id dans la trace ; leurs attempt_id SDK
ne sont pas disponibles. Le scénario complet utilise les hooks/journal existants,
avec run_id et attempt_id corrélés par hash de requête. Pas de nouvelle télémétrie.

Commandes historiques effectivement utilisées lors de la livraison (non relancées
pour cette clôture ; les deux commandes `--run-local` effectuent de vraies inférences).
Nim 2.4.0/Nimble 0.26.2 sur PATH, Linux x86_64 :

```bash
python3 tests/sdk_cli_acceptance.py --baseline
nimble test
nimble examples
nimble sdk_cli_acceptance
nimble sdk_acceptance
nimble sdk_async_acceptance
nimble sdk_convergence_acceptance
OLLAMA_HOST=http://127.0.0.1:11434 ollama pull llama3.2
python3 tests/sdk_cli_live.py --run-local --report build/cli-live-first.json
python3 tests/sdk_cli_live.py --run-local --documented --report build/cli-live-final.json
git diff --check
```

La CI exacte du candidat final et celle du commit de fusion sont vertes. Pas de changement du runtime,
des defaults globaux, des verrous, compteurs/formats persistés ou profils de #8.
La recette d'acceptation des profils reste exécutée par CI. Windows, ARM64, JS et
Chronos restent non validés ; aucune extrapolation. Reprise exactement une fois
après tout crash non promise ; états indéterminés à réconcilier. Aucun déploiement,
release, publication de paquet ou nouvelle campagne automatique.

Sources de préflight : [modèle officiel](https://ollama.com/library/llama3.2),
[protocole outils officiel](https://github.com/ollama/ollama/blob/main/docs/api.md),
[tarifs local/cloud](https://ollama.com/pricing). Les poids locaux n'ont pas de
frais API ; cela ne rend pas les modèles cloud gratuits.
