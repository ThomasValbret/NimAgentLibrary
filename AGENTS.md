# Travail sur NimAgentLibrary

- Lire `CONTRIBUTING.md`, puis la carte `docs/sdk_capabilities.md` et l'index `docs/README.md` avant de
  reconstruire une capacité. Code Zero désigne les briques SDK d’agent codeur.
  Réutiliser registre/dispatch, fragments/manifeste, politiques/état des tâches,
  preuves, sessions et journal. Garder le parcours courant sur `import nimagent`
  et les capacités spécialisées opt-in.
- Vérifier HEAD, branches, worktrees et modifications avant d’écrire. Préserver
  les travaux et ressources présents. Une branche non fusionnée peut contenir un
  apport déjà repris par squash : comparer contenu et comportement.
- Pour une mission parallèle, lire `docs/parallel_development.md` et l’issue
  https://github.com/ThomasValbret/NimAgentLibrary/issues/10. L’intégrateur tient
  seul l’état commun ; ne pas substituer un suivi local à cette source.
  Respecter la base figée, le périmètre d’écriture, les ressources isolées et la
  revue distincte de l’auteur avant fusion. Demander les changements de contrat
  commun avant de les coder.
- `build/recovery-20261117` contient des sauvegardes privées restaurées et des
  preuves de récupération : ce ne sont pas des caches jetables. Ne pas les
  nettoyer, les committer ou exposer leur contenu. Le rapport public se trouve
  dans `docs/qa/recovery_20261117.md` ; ses limites de couverture restent explicites.
- Les archives définitives privées en lecture seule sont dans
  `/opt/NimAgentLibrary-archives/20261117-wave1`. Ne pas les nettoyer, committer
  ou exposer ; conserver aussi les sauvegardes originales ci-dessus. Les reçus
  publics sont dans `docs/qa/heritage_wave1.md`.
- Les extensions de vague 2 sont opt-in : `nimagent/memory`, `nimagent/mcp`,
  `nimagent/delegation`. Lire leurs contrats sous `docs/contracts/` ; préserver
  portées/CAS, quotas durables et états indéterminés. Annulation demandée ne vaut
  pas arrêt confirmé. Les dépendances Node de recette MCP sont hors du SDK Nim.
- Compiler avec Nim >= 2.4.0. Réutiliser les suites et recettes installées existantes,
  compléter seulement les preuves nécessaires. Distinguer compilation, test de
  comportement simulé et campagne réelle. La CI décrit les contrôles communs.

- `nimagent/optional_tools` est **gelé** hors façade : ne pas l’importer depuis
  `src/nimagent.nim` ni `tools/builtin.nim`. Les futures intégrations passent par
  `nimagent/mcp/client` ou un paquet externe ; voir `docs/optional_tools.md`.


- **Aucun constructeur d'agent par métier/rôle.** Conserver les constructeurs génériques, `defaultConfig()`, les profils de rôle et les modules de capacités explicites. Un rôle (codeur, documentaliste, etc.) est une configuration composée, jamais un type d'agent ou un second runtime. Le nom du rôle n'octroie aucune permission. Les limites propres au modèle sont orthogonales au rôle.

- Préférer `roleConfig(role = coder)` et les fiches YAML de rôle, puis `newAgent(config = config)`. Les fiches déclarent les instructions et réglages, jamais les droits d'accès. Ne pas multiplier les fonctions par rôle.

- **Composition ergonomique des capacités.** Lorsqu'un module n'a pas ou peu
  d'usage autonome et s'utilise normalement avec d'autres modules, fournir
  une entrée publique nommée pour cette combinaison : configuration réutilisable
  acceptée par un constructeur générique, paramètre typé ou module composite.
  Le parcours usuel ne doit pas obliger à assembler les composants ni à
  connaître leur ordre d'installation. Une capacité standard doit pouvoir
  être déclarée sans arguments quand des valeurs normales existent ; seuls
  les écarts sont configurés. Résoudre les ressources depuis l'agent et sa
  configuration hôte, sans registre global ni provider caché. Les remplacements
  séparés sont indépendants de l'ordre et les conflits sont refusés. Un seul
  catalogue de providers déclarés par agent : le constructeur générique
  choisit automatiquement l'unique provider ; avec plusieurs, nommer le
  principal. Les modules héritent du principal, sauf référence nommée au
  même catalogue. Aucun constructeur de provider spécialisé par module.
  Réutiliser les mécanismes existants,
  conserver l'assemblage fin et les choix de l'hôte (providers, droits,
  confirmation, budgets, stockage, etc.). Ne pas activer implicitement une
  capacité payante ou à effets ; ne pas créer un type d'agent par métier.
  Tester le parcours composé et son équivalence avec l'assemblage explicite,
  ainsi que les prérequis invalides et les refus d'autorité. Appliquer cette
  règle aux nouvelles capacités et lors de la revue des capacités existantes ;
  ne pas inventer de combinaisons sans usage récurrent.

- **Harnais consommateurs et qualification.** Privilégier un fichier agent
  court avec le seul `import nimagent`, les constructeurs génériques, les
  modules déclaratifs choisis et les seuls écarts aux valeurs par défaut.
  Les profils de compilation allégés restent possibles. Distinguer le
  fichier agent, les sources/documentations à traiter, les missions et
  oracles des testeurs, et le collecteur de preuves. Aucune mission de
  recette ni instruction système spécifique au test dans l'agent. Tester
  plusieurs compositions, dont un binaire TUI seul sans gestion d'arguments,
  piloté par un PTY externe, et les entrées argument/CLI. Omnitest reste le
  lanceur et collecteur de campagnes ; ne pas lui ajouter de logique
  spécifique à Nimagent. Les mécanismes actifs pendant le run restent dans
  leur domaine SDK ; les outils d'analyse réutilisables hors run appartiennent
  à `nimagent/diagnostics` ou au domaine d'apprentissage correspondant.
  Distinguer systématiquement la qualification simulée de la mesure cloud.
  Par défaut, les canaux locaux ouverts permettent le choix du provider et du
  modèle. Respecter les listes explicites, les verrous, le hors-ligne et les
  contrôles désactivés ; aucun choix libre de connexion distante.
  Exception NimML : uniquement pour des modules internes hors core, opt-in.
  Le fichier .nim du harnais doit importer explicitement le module dépendant
  de NimML et l’invoquer ; aucune dépendance NimML transitive de la façade
  standard ni de son installation.

- Maintenir les guides, contrats et preuves séparés ; les documents historiques
  sont indexés dans `docs/archive/README.md`. Ne pas réintroduire leurs bilans
  comme exigences courantes. Le wiki est une navigation dérivée de `docs/wiki/`.
