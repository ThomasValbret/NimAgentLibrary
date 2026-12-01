# Mission trace (hors ligne)

Import opt-in : `import nimagent/mission_trace`.

Helpers récupérés depuis l’assistant heritage, sans dépendre du daemon :

- `redactTrace` / `redactTraceNode` / `projectMissionTraceSummary`
- `compareMissionTracesJson` — booléens de sécurité en tri-état (`absent` / `false` / `true`)
- `replayMissionTraceJson` / `validateJournalEventNode` — jamais d’exécution d’outil

Un document JSON non reconnu (ni mission-trace, ni événement de journal connu) produit la décision `trdUnverified` / `"unverified"`, jamais un succès silencieux.

Le journal opérationnel existant (`ExecutionJournal`, `nimagent/runtime/trace`) reste le chemin courant pour les runs d’agent ; ce namespace sert la validation et la comparaison de documents de mission hors ligne. Les événements embarqués passent par `eventToDiagnosticJson` / `journalEventsToDiagnosticArray` (schéma canonique) ; `lab/comparison` consomme `compareMissionTracesJson` sans diff JSON local.
