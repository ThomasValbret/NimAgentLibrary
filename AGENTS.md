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

- Maintenir les guides, contrats et preuves séparés ; les documents historiques
  sont indexés dans `docs/archive/README.md`. Ne pas réintroduire leurs bilans
  comme exigences courantes. Le wiki est une navigation dérivée de `docs/wiki/`.
