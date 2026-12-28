# Rapport d’audit QA — NimAgents

**Destinataire :** client / direction produit  
**Rôle :** Expert QA digital product  
**Date :** 2026-11-13  
**Référentiel audité :** dépôt `ThomasValbret/NimAgentLibrary`  
**SHA :** `76be4e0537c95eb26968581e51f637b38bccc8c2` (`main`)  
**Statut produit :** SDK public `v0.2.0` + agents spécialisés *opt-in* (pas de revendication « production hardening » globale)

> **Note de suivi (2026-11-15) :** ce rapport conserve la photographie historique auditée sur `76be4e0` ; depuis cette date, `main` intègre `RunResult` typé (`runResult`), la projection `demMetadata` par défaut des exports de diagnostic, le fournisseur `openai_compatible` dans `code_zero_cli` et la télémétrie générique `usage_costs` (voir le [manuel provisoire](./manuel_utilisateur_provisoire.md)).

---

## 1. Synthèse exécutive

NimAgents n’est pas un unique « chatbot ». C’est une **bibliothèque Nim** pour compiler des agents inspectables en binaire natif, plus **deux agents métier séparés** que l’on active explicitement à l’import :

| Nom client (ce rapport) | Nom technique | Mission |
|-------------------------|---------------|---------|
| **SDK NimAgent** | `nimagent` | Boucle agent, fournisseurs LLM, outils, sécurité, journal |
| **Réparateur local** | Code Zero (`nimagent/codezero`) | Corriger un défaut sur un dépôt Git sous mandat strict |
| **Enquête documentaire** | Deep (`nimagent/deep`) | Synthèse sourcée sur un corpus Markdown local |

**Verdict QA global :** la **qualité technique des procédures** (tests, fail-closed, artefacts, resume) est **élevée pour un pilote v0.2**. La **maturité documentaire et produit** (runbooks unifiés, SLA modèle réel, périmètre compliance) est **moyenne**. Le produit est **prêt pour des pilotes contrôlés** ; il n’est **pas** positionnable comme plateforme d’audit ou d’autonomie générale sans cadrage.

| Dimension | Note indicative | Commentaire |
|-----------|-----------------|-------------|
| Clarté du positionnement SDK vs agents | Bon | Imports séparés : le SDK de base ne lie pas Code Zero et Deep |
| Preuves automatisées | Bon | Suites dédiées + CI Nim 2.4.0 |
| Sécurité opératoire (mandats, sandbox) | Bon sur agents spécialisés | Assistive / early-stage sur le SDK général (`SECURITY.md`) |
| Documentation utilisateur final | À renforcer | Manuals fragmentés ; version Nim incohérente dans `getting_started.md` |
| Portabilité | Linux / Git / Nim | Hypothèses POSIX fortes (surtout Réparateur) |

---

## 2. Périmètre et méthode

### 2.1 Inclus

- Code et exemples sous `src/nimagent`, `examples/`, `tests/`, `docs/`
- Procédures Code Zero et Deep
- Signaux qualité : tests, recettes, profils de compilation, CI

### 2.2 Exclus / hors portée de ce rapport

- Déploiement SaaS, multi-tenant, SOC2, chiffrement at-rest managé
- Évaluation exhaustive de la qualité des modèles LLM payants
- Branches non fusionnées (ex. fournisseur OpenAI-compatible Code Zero en PR ouverte)
- Copies locales `.worktrees/` (bruit d’environnement, hors `main`)

### 2.3 Méthode

Revue structurée des modules, des contrats CLI, des suites de tests et des recettes existantes ; classification risques / écarts / recommandations pour les prochaines itérations. Aucune inférence payante n’a été requise pour ce livrable documentaire.

---

## 3. Cartographie produit

Le SDK fournit le runtime commun utilisé par le Réparateur local et par l’Enquête documentaire.

**Principe d’architecture important pour le client :** chaque agent spécialisé est un **pack procédure** réutilisant le runtime commun (checkpoints, budgets, mandats, journal), sans polluer les binaires qui n’en ont pas besoin.

---

## 4. Spécificités par produit

### 4.1 SDK NimAgent — plateforme de construction

**Ce que c’est.** Un SDK Nim (`>= 2.4.0` selon package/CI) pour assembler des agents : boucle ReAct, streaming SSE, sorties structurées typées, multi-fournisseurs (OpenAI-compatible, Anthropic, Gemini, Ollama, LM Studio, llama.cpp), registre d’outils, mémoire vectorielle locale, hooks runtime.

**Ce que ce n’est pas.** Une plateforme managée, un orchestrateur multi-agents mature (roadmap v0.3), ni une garantie de sécurité « enterprise grade ».

**Profils de build (spécificité critique).**

| Profil | Flags | Usage |
|--------|-------|--------|
| Standard | `-d:ssl` | SDK complet, CLI absente |
| CLI | `-d:withCli` | Ajoute l’interface ligne de commande |
| Minimal | `-d:nimagentMinimal` | Retire RAG, skills, outils intégrés |
| Hors-réseau | `-d:nimagentNoNetwork -u:ssl` | Profils de test hors réseau |

**Points QA positifs.** Compilation native ; surface d’attaque réduite par exclusion CLI par défaut ; retries / timeouts fournisseurs ; compaction de contexte documentée.

**Écarts.** `docs/getting_started.md` annonce encore Nim `1.6.14+` alors que le package exige `2.4.0`. La checklist de publication et certaines notes de sélection de contexte citent des artefacts absents ou obsolètes.

---

### 4.2 Réparateur local (Code Zero)

**Mission client.** Sur un dépôt Git, sous **mandat opérateur** (chemins autorisés, commandes de test pré-approuvées, commit de base), reproduire un défaut, proposer un correctif minimal, valider, livrer un rapport avec empreintes et preuves.

**Spécificités différenciantes.**

1. **Fail-closed :** refus de démarrer sans sécurité active et vérificateur de mandat.
2. **Patches restrictifs :** fichiers suivis listés uniquement ; pas de création / suppression / rename / binaire.
3. **Exécution de tests sandboxée :** pas de shell libre ; environnement épuré ; verrou de worktree.
4. **Reprise multi-processus :** checkpoint durable ; reprise possible **sans nouveau appel modèle** (`provider=none`).
5. **Preuve indépendante :** ré-application du diff sur checkout propre + rejeu des commandes approuvées (pattern des tests / campagne).

**Limites à communiquer au client.**

- CLI de référence : fournisseurs **simulated / ollama / none** (pas un panneau cloud « out of the box » sur `main`).
- Couplage **Linux + Git + Nim** fort.
- Qualité réelle dépend du modèle et du mandat ; la campagne v1 est un **harness**, pas un SLA.
- Peu de documentation produit dédiée dans le README racine.

**Signaux qualité.** Suites `test_code_zero`, `test_code_zero_v1`, recovery / format-retry, experience cards ; scénarios simulés négatifs (traversal, symlink, patch ambigu, etc.).

---

### 4.3 Enquête documentaire (Deep)

**Mission client.** Investiguer un **corpus Markdown local**, répondre à des questions configurées, produire une synthèse **JSON + Markdown** avec citations et statut de conclusion (soutenu / contredit / preuves insuffisantes).

**Spécificités différenciantes.**

1. Mode **déterministe** (sans modèle) pour recettes de non-régression.
2. Mode **LLM optionnel** (ex. Ollama, température 0) pour évaluation assistée.
3. **Reprise** avec détection de révision de contenu (SHA) et réouverture des conclusions devenues caduques.
4. **Vérificateur indépendant** qui relit le disque (extraits, révisions) hors ledger interne.
5. Politique de sélection de contexte (fenêtres / passages) — risque documenté de **manquer** une preuve tardive dans un long fichier si la politique reste en `head_window`.

**Limites.** Pas de recette opérateur dédiée ; pas d’édition de code ; discovery de sources encore partielle ; divergence possible déterministe vs LLM.

---

## 5. Matrice de risques

| ID | Risque | Produit | Impact | Probabilité | Mitigation proposée |
|----|--------|---------|--------|-------------|---------------------|
| R3 | Fenêtre de contexte Deep masque une preuve | Deep | Moyen | Moyen | `selectionPolicy` adaptée + tests context |
| R4 | Déploiement Code Zero hors Linux / sans Git | Code Zero | Élevé | Faible–Moyen | Prérequis infrastructure dans le runbook |
| R5 | Confusion sécurité SDK « true by default » vs hardening | SDK | Moyen | Moyen | Guide intégrateur + `SECURITY.md` |
| R6 | Doc version Nim / artefacts manquants | Transverse | Faible | Élevé | Alignement docs (ce lot) |
| R7 | Qualité modèle réel non bornée | Code Zero / Deep | Moyen | Moyen | Budgets, campagnes archivées, pas de SLA implicite |
| R8 | Branches feature non fusionnées prises pour `main` | Transverse | Moyen | Moyen | Livrer uniquement sur SHA `main` signé |

---

## 6. État des preuves (qualité)

| Preuve | État sur `76be4e0` |
|--------|---------------------|
| CI GitHub Actions (Nim 2.4.0, tests + examples + profils) | Présente |
| Suites Code Zero (v0, v1, recovery, experience) | Présentes |
| Suites Deep + sélection de contexte | Présentes |
| Recette Deep équivalente | Absente |
| Chapitre README « agents spécialisés » | Absent |
| Manuel utilisateur unifié développeurs | Livré dans ce lot (`manuel_utilisateur_provisoire.md`) |

---

## 7. Modifications recommandées — prochaines étapes

Priorisation proposée pour la feuille de route produit (indépendante de la nomenclature interne de production).

### 7.1 Court terme (1–2 itérations)

1. **Aligner la documentation de version** (`getting_started.md` → Nim 2.4.0 / CI).
2. **Publier un index agents** (déjà amorcé ici) et le lier depuis le README.
4. **Recette Deep** : un page build / init-demo / run / resume / vérif indépendante.
5. **Clarifier la CLI Code Zero** : ce que couvre `main` vs extensions fournisseur encore en revue.

### 7.2 Moyen terme

6. **Guide sécurité intégrateur** : niveaux d’outil, HITL, racines workspace, coût de `secCognitif`.
7. **Matrice des profils de build** dans `docs/` (standard / CLI / minimal / no-network).
8. **Campagne Code Zero** : cadence, archive JSON, critères de non-régression modèle.
9. **Deep** : politique de sélection par défaut plus sûre pour longs documents ; outillage de pagination si retenu.

### 7.3 Plus tard / stratégique

11. Packages séparés « procedure packs » (roadmap) pour garder le cœur auditables et léger.
12. MCP / multi-agents (candidats v0.3) — hors chemin critique des pilotes actuels.

---

## 8. Recommandations de cadrage client

1. **Contrats séparés** : SDK, Réparateur et Enquête.
2. **SHA figé** pour toute recette d’acceptation ; pas de « dernière main » flottante.
3. **Critères d’acceptation** mesurables : exit codes, `independentVerification.passed`, tamper test, empreintes.
4. **Ne pas promettre** : autonomie générale, conformité réglementaire complète, portabilité Windows first-class, SLA LLM.
5. **Promettre** : procédures bornées, artefacts inspectables, reprise, vérificateurs indépendants là où ils existent.

---

## 9. Conclusion

Sur le SHA audité, NimAgents présente une **architecture saine** (cœur léger + agents opt-in) et des **procédures sérieuses** pour deux cas d’usage distincts. Le principal travail restant pour un client n’est pas « ajouter de l’IA », mais **cadrer le périmètre**, **unifier l’expérience opérateur/développeur**, et **enchaîner des recettes d’acceptation sur SHA figés** avant d’élargir les contrôles ou les fournisseurs.

**Livrable associé :** [Manuel d’utilisation provisoire](./manuel_utilisateur_provisoire.md).

---
