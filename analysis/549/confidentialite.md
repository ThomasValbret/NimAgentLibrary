# Revue locale de confidentialité des traces publiques

**[J] Point de vigilance.** Les journaux hérités et certains reçus contiennent du texte libre, des formes de chemins de répertoires personnels et des chaînes ressemblant à des adresses électroniques. Une rediffusion intégrale exposerait davantage d’information que les seules tables d’analyse. Aucun extrait, chemin personnel, argument d’outil, corps de message, valeur d’accès ou empreinte de valeur suspecte n’est reproduit ici.

**[C] Périmètre.** Les sources sont celles des [constats](constats.md) et de [provenance.json](provenance.json). La revue porte uniquement sur les fichiers publics disponibles, en local. Elle inclut les répertoires de résultats historiques sous `experimental-evidence/omnitest/runs` et le répertoire O549, avec décompression des trajectoires. Sous `experimental-evidence/legacy` et `docs/qa`, elle inclut récursivement les fichiers `.json`, `.jsonl`, `.csv`, `.log`, `.txt` et `.blob`. Les noms commençant par `journal` sont isolés. Les copies entre arbres restent comptées comme fichiers. Les sources Git du SDK, dépôts de pièces privées, données d’authentification, variables d’environnement et services externes sont hors scan. Aucun test d’utilisation ou de validité d’un identifiant.

| [C] Groupe dans [controle_local.json](controle_local.json) | Fichiers | Fichiers avec forme de chemin personnel | Avec forme de courriel | Avec champ de texte non vide détecté |
|---|---:|---:|---:|---:|
| `O549_traces`, lignes décompressées 1–144 | 1 | 0 | 0 | 0 |
| `O549_autres` | 15 | 0 | 0 | 0 |
| `O_historique_traces`, fichiers de R1–42, toutes les 16 369 lignes décompressées | 33 | 0 | 0 | 0 |
| `O_historique_autres` | 403 | 0 | 0 | 0 |
| `legacy_journaux` | 2 475 | 360 | 0 | 1 374 |
| `legacy_autres` | 6 587 | 733 | 3 | 2 864 |
| `qa_autres` | 84 | 2 | 3 | 23 |

**[C] Recherche de formes.** Le comptage s’effectue sur octets décompressés, y compris les journaux au JSON invalide. Les colonnes indiquent des fichiers avec au moins une correspondance, sans dédoublonner les occurrences entre copies. Les motifs de chemins couvrent des répertoires d’utilisateurs Unix et Windows. La forme de courriel est syntaxique, sans résolution. La colonne texte cherche une chaîne commençant par un caractère non blanc après les clés JSON `content, arguments, prompt, rawOutput, text, thinking, output`. Elle ne mesure pas tous les textes libres et ne dit pas si un champ donné est confidentiel.

**[C]** Aucun signal dans les six catégories à forme longue sous `groupes.*.alertes_formes_longues`. Les catégories couvrent des préfixes usuels de jetons d’accès associés à une longueur minimale, des débuts de clés privées PEM, des autorisations Bearer longues, trois segments de forme JWT, des affectations longues sous des noms usuels d’accès et des URL avec identifiants. Les seuils de détection sont notamment 18 caractères pour une valeur Bearer, 16 pour une affectation et 24 après le préfixe de clé de modèle. Ce sont des paramètres du contrôle heuristique. L’absence de clé de comptage signifie zéro correspondance pour cette règle. Les traces Omnitest sont des projections. Le code de filtrage de N se lit dans `scripts/qa/campaign_trace_evidence.py` 325–402, 618–640 et 695–709.

### Retour sur l’alerte V2C

**[T, C]** Le [reçu historique](../../experimental-evidence/legacy/docs/qa/campagne_v2_capture_20261209/rejeu-traces-rapport.txt), lignes 1–9, indique quatre alertes sur S2 cognition Luna, répétition 1. La lecture successive des objets JSON du journal concerné, indices 49–52 à partir de zéro, donne deux occurrences du préfixe par objet. Les huit sont entièrement contenues dans le marqueur de masquage. Une seconde passe sans condition de frontière sur tous les journaux hérités retrouve 16 occurrences dans deux fichiers, toutes dans ce marqueur. Cette seconde passe évite de manquer un préfixe accolé à un mot. Sources `controle_local.json → controle_V2C, controle_prefixe_journaux`, et définition du marqueur dans `src/nimagent/utils/secret_redaction.nim` 5–22 du gel. Le verdict d’origine reste inchangé.

**[C]** Le décodage strict successif de chaque journal hérité, en sautant uniquement les espaces entre objets, rencontre 19 premiers échecs. Les 18 caractères de contrôle non admis et l’erreur de structure figurent sous `legacy_journaux.erreurs_journaux`. Les localisateurs du premier échec par fichier figurent dans [ecarts.jsonl](ecarts.jsonl), `nature=v2c_json_invalide`. Une lecture à raison d’un objet par ligne physique ne convient pas à ces journaux multilignes.

**[J] Limites.** Un chemin peut être synthétique, une adresse fictive, un texte public. Des valeurs transformées, fractionnées, encodées ou dépourvues de motif connu peuvent échapper au contrôle. Les archives possèdent aussi des identifiants et des horaires corrélables. La revue ne certifie ni l’anonymat ni l’absence de donnée sensible dans les sources non exportées. Les garanties de publication proposées figurent dans le [document d’implémentation](propositions.md).
