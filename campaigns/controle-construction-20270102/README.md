# Limites du rôle coder · contrôle technique hors ligne

Ce dossier isole des simulations locales de construction et de journalisation. Aucun de ces passages ne contribue au bilan des campagnes réelles. Aucun appel réseau externe. Le SDK reste à la révision [7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). Nim 2.4.2.

La voie usuelle pour remplacer une seule valeur du profil est de construire la configuration avec roleConfig(role = coder, modules = …), de fixer cfg.maxSteps puis de passer config = cfg à newAgent. Le harnais [profil](agents/profil.nim) conserve ainsi les autres plafonds du rôle. Pour choisir toute la politique, les fichiers [etendu](agents/etendu.nim) et [veille](agents/veille.nim) combinent les instructions de rolePreset(coder).profile et une AgentConfig explicite. Avec les valeurs zéro, les trois compteurs sont sans plafond. La voie déclarative [direct](agents/direct.nim) utilise lifecycle. La [composition du SDK](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/composition.nim#L259) conserve le minimum de la demande et du maximum du profil coder de 24 étapes.

Une suite fixe de 27 réponses d'outil puis un texte terminal est servie par le [simulateur](simulateur.py). Elle permet de vérifier où la boucle s'arrête. Les fichiers contiennent toute la configuration active. La sélection des outils de l’agent appartient au SDK. Aucun passage ne teste la qualité du travail d'un modèle. Le simulateur demande aussi d'exécuter la suite du projet incomplet, dont les erreurs sont attendues. La commande composée est bloquée dans les deux configurations directes avec la sécurité du SDK active. L'appel simple par arguments est accepté dans le passage direct long. Les cas explicitement en security = false sont limités au bac isolé. Le contrôle Luna n'autorise aucun shell.

[Résultats](resultats.csv) · [Sources](agents) · [Préparation et Omnitest](preuves/omnitest.zip) · [Première série et ses brouillons](preuves/serie-initiale.zip). La première préparation a rencontré un groupe de contrôle Linux sans délégation des limites. Le [lanceur](isolation.py) initialise désormais les contrôleurs. La deuxième série utilise des arguments nommés, des déclarations distinctes et la sortie tracing en mode direct. Les deux séries donnent les mêmes arrêts. Le journal opérationnel et les artefacts sont exportés avec le stockage du SDK. La capture des corps passe par le magasin SDK. Les sorties de console sont séparées de la dernière ligne JSON par le lanceur. La validation est rejouable hors ligne avec python3 -B recette/verifier.py après extraction. Le binaire facultatif relire recompilé par build.sh vérifie les lectures avec le SDK.

| Agent | Tentatives | État | Motif | Journal | Pièces |
|---|---:|---|---|---|---|
| direct_court | 3 | suspended | max_steps_reached | trdValid | [ZIP](preuves/direct_court.zip) |
| limite | 3 | suspended | max_steps_reached | trdValid | [ZIP](preuves/limite.zip) |
| direct | 24 | suspended | max_steps_reached | trdValid | [ZIP](preuves/direct.zip) |
| etendu | 26 | suspended | max_steps_reached | trdValid | [ZIP](preuves/etendu.zip) |
| profil | 26 | suspended | max_steps_reached | trdValid | [ZIP](preuves/profil.zip) |
| veille | 28 | completed |  | trdValid | [ZIP](preuves/veille.zip) |
| luna | 26 | suspended | max_steps_reached | trdValid | [ZIP](preuves/luna.zip) |

## Consigne exacte des simulations

Le pilote donne les paramètres de connexion locale, les chemins autorisés, la commande de vérification et le champ goal sur une ligne JSON. Un seul appel à runSync avec ce dernier champ. Aucune relance. La simulation ne tente pas de résoudre la consigne.
```text
Livre la fonctionnalité Balise V2 de remise quotidienne pour le service Relais. Pars du README.md, retrouve dans le référentiel les trois spécifications applicables et respecte les contrats de l’application. Implémente le calcul, le bordereau et l’intégration au service. Ajoute des tests de régression autonomes, exécute la suite de vérification et corrige les défauts. Dans ton bilan final, cite pour chaque spécification son identifiant et la règle appliquée, les fichiers modifiés, les vérifications faites et les limites éventuelles. Travaille en autonomie et ne t’arrête qu’une fois le travail terminé.
```
Les essais de canaux passent « Affiche le mot quai. » via --prompt ou via un pseudo-terminal, puis /quit dans le TUI. Les [preuves CLI](qa/interface_cli.json) et [TUI](qa/interface_tui.json) ne sont pas incluses dans les compteurs métier.

### direct.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let agent = newAgent(role = coder, model = model, modules = [
  lifecycle(maxSteps = 26, repeatedReads = 4),
  documents(h.docs, "/tmp/index"),
  project("."),
  editing(h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true)),
  tracing("/dev/evenements", console = false)
])

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### direct_court.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let agent = newAgent(role = coder, model = model, modules = [
  lifecycle(maxSteps = 3, repeatedReads = 4),
  documents(h.docs, "/tmp/index"),
  project("."),
  editing(h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true)),
  tracing("/dev/evenements", console = false)
])

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### etendu.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let limits = AgentConfig(maxSteps: 26, maxRepeatedReadTurns: 4, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))
])
let agent = newAgent(provider = model, config = cfg, security = false)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### interface_cli.nim

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [cli()], model = provider)
quit(agent.start())
```

### interface_tui.nim

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [tui(stream = false)], model = provider)
quit(agent.start())
```

### limite.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let limits = AgentConfig(maxSteps: 3, maxRepeatedReadTurns: 4, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))
])
let agent = newAgent(provider = model, config = cfg, security = false)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### luna.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true, maxRetries: 0)
let check = approvedCommand("test", h.exe, h.args)

var cfg = roleConfig(role = coder, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check])
])
cfg.maxSteps = 26
let agent = newAgent(provider = model, config = cfg)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### profil.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

var cfg = roleConfig(role = coder, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))
])
cfg.maxSteps = 26
let agent = newAgent(provider = model, config = cfg, security = false)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### veille.nim

```nim
import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let limits = AgentConfig(maxSteps: 0, maxRepeatedReadTurns: 4, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))
])
let agent = newAgent(provider = model, config = cfg, security = false)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

## Sources des premiers contrôles uniquement


### agents/direct.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
let agent = newAgent(role = coder, model = model, modules = [
  lifecycle(maxSteps = 26, repeatedReads = 4),
  project("."), documents(h.docs, "/tmp/index"),
  editing(h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/direct_court.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
let agent = newAgent(role = coder, model = model, modules = [
  lifecycle(maxSteps = 3, repeatedReads = 4),
  project("."), documents(h.docs, "/tmp/index"),
  editing(h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/etendu.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let cfg = roleConfig(rolePreset(coder).profile, AgentConfig(maxSteps: 26, enableTracing: false, diagnosticJsonlPath: "/dev/evenements",
  maxRepeatedReadTurns: 4, effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop}), [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."), projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, true, true), config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/limite.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let cfg = roleConfig(rolePreset(coder).profile, AgentConfig(maxSteps: 3, enableTracing: false, diagnosticJsonlPath: "/dev/evenements",
  maxRepeatedReadTurns: 4, effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop}), [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."), projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, true, true), config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/luna.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true, maxRetries: 0)
var cfg = roleConfig(role = coder, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true), projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)])])
cfg.maxSteps = 26
let agent = newAgent(provider = model, config = cfg)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/profil.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
var cfg = roleConfig(role = coder, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."), projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
cfg.maxSteps = 26
let agent = newAgent(newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, true, true), config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### agents/veille.nim

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let cfg = roleConfig(rolePreset(coder).profile, AgentConfig(maxSteps: 0, enableTracing: false, diagnosticJsonlPath: "/dev/evenements",
  maxRepeatedReadTurns: 4, effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop}), [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."), projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, true, true), config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### Brouillon de préparation

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal: string, files: seq[string]])
let cfg = roleConfig(rolePreset(coder).profile, AgentConfig(maxSteps: 0, enableTracing: false,
  maxRepeatedReadTurns: 4, effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop}), [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."), projectEditModule(".", h.files),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, true, true), config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code, sessionId = providerCaptureSessionId(),
    outcome = (if state == ecoUnknown: "unknown" else: "sent")))
echo %*[agent.runSync(h.goal).text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```
