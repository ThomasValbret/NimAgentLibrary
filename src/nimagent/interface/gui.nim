## Opt-in native window inside one Agent. No terminal device, remote endpoint or WebView required.
import std/[json, os, strutils, times]
import ../agent
import ../composition
import ../controls/declarations
import ../runtime/errors
import ../utils/async_compat
import ./tui_port
when not defined(nimagentNoGuiTerminal):
  import ../cli/agentcli
import ./gui_widgets
import ../cli/terminal_style
import ./gui_views
import ../core/features
import ../storage/session_copy
import ../runtime/recording_level
import ../diagnostics/pricing
when NimAgentWithSkills:
  import ../skills/skill_manager
  import ../context/presentation

type
  ResumeWindow* = proc(directory, sessionId: string): Agent {.closure.}
  WindowOptions = object
    fullTraces, skillFolders, apiKeys, save: bool
    load: ResumeWindow
    pricePath: string
  Screen = ref object
    options: WindowOptions
    prices: PriceBook
    refreshAt: float
    tab: Action
    page: int
    theme: VisualTheme
    release: proc() {.closure.}
    openedSession: bool
    commands: seq[ControlDescriptor]
    commandOutput, sessionNote, terminalText: string
    requested: Action
    skillPresentation: PresentationBinding
    window: Window
    agent: Agent
    lines: seq[string]
    settings: seq[SettingInfo]
    providers: seq[string]
    paired: bool
    closing: bool
    activityAvailable: bool

proc chatText(s: Screen) =
  let w = s.window
  if s.lines.len == 0:
    var welcome = if s.agent.provider == nil: "Agent hors ligne" else: "La session est prête"
    if s.agent.provider != nil: welcome.add("\nDécrivez votre objectif pour commencer.")
    welcome.add("\n\nContexte   ·   Vérifiez les informations transmises au modèle." &
      "\nTraces   ·   Retrouvez les étapes, les outils et leurs résultats.")
    if s.agent.embeddedTerminal() != nil:
      welcome.add("\nTerminal   ·   Tapez / pour consulter les commandes disponibles.")
    w.set(conversation,welcome)
    w.highlight(0,hlTitle)
    for line in 3..welcome.count('\n'): w.highlight(line,hlDetail)
  else:
    w.set(conversation,s.lines.join("\n\n"))
    var line = 0
    for message in s.lines:
      w.highlight(line,if message.startsWith("Vous\n"): hlVoice else: hlTitle)
      line += message.count('\n')+2

proc sectionText(w: Window, text: string) =
  w.set(conversation,text)
  var line = 0
  var heading = true
  for row in text.splitLines:
    if heading and row.len > 0: w.highlight(line,hlTitle)
    heading = row.len == 0
    inc line

proc terminalTextView(s:Screen) =
  s.window.set(conversation,s.terminalText)
  var line = 0
  for row in s.terminalText.splitLines:
    if row.startsWith("◆") or row.startsWith("NIMAGENT"): s.window.highlight(line,hlTitle)
    elif row.startsWith("─") or row.startsWith("User: "): s.window.highlight(line,hlVoice)
    elif row.startsWith("! "): s.window.highlight(line,hlWarning)
    elif row.startsWith("· rsCompleted"): s.window.highlight(line,hlSuccess)
    inc line

proc switchTheme(s: Screen) =
  let pos = s.window.index(themePicker)
  if pos notin 0..ord(high(VisualTheme)): return
  try:
    s.agent.setLocalPreference(ThemePreference,$VisualTheme(pos))
    s.theme = VisualTheme(pos)
  except ValueError:
    s.window.set(status,"Thème inchangé. Vérifiez les actions en attente.")
  s.window.applyTheme(s.theme)
  if s.tab in {showTerminal,showChat}: s.window.focus()

proc say(s: Screen, label, content: string) =
  # Display bounded plain text. The session, tool calls and journal remain with the host.
  var text = content.replace("\0","�")
  if text.len > 16_384:
    var cut = 16_384
    while cut > 0 and (ord(text[cut]) and 0xc0) == 0x80: dec cut
    text.setLen(cut)
    text.add("… [affichage abrégé]")
  s.lines.add(label & "\n" & text)
  if s.lines.len > 40: s.lines.delete(0)
  if s.tab == showChat: s.chatText()

proc showSetting(s: Screen) =
  let w = s.window
  let i = w.index(setting)
  if s.tab == showCommands:
    let valid = i >= 0 and i < s.commands.len
    w.visible(choice,valid and s.commands[i].choices.len > 0)
    w.visible(Field.value,valid and s.commands[i].parameter.len > 0 and s.commands[i].choices.len == 0)
    if not valid: return
    let row = s.commands[i]
    w.items(choice,row.choices,row.choices.find(row.defaultArgument))
    w.set(Field.value,row.defaultArgument)
    w.set(status,row.description & "   " & row.parameter)
    return
  let valid = i >= 0 and i < s.settings.len
  let list = valid and s.settings[i].choices.len > 0
  w.visible(choice,list)
  w.visible(Field.value,valid and not list)
  if not valid: return
  let row = s.settings[i]
  if list:
    w.items(choice,row.choices,row.choices.find(row.value))
  else:
    w.set(Field.value,row.value)
  w.set(status,row.label & " · " & row.value & (if row.hint.len > 0: "  ·  " & row.hint else: ""))

proc showProvider(s: Screen) =
  let w = s.window
  let a = s.agent
  let i = w.index(provider)
  if not s.paired and i >= 0 and i < s.providers.len:
    let same = a.provider != nil and cmpIgnoreCase(s.providers[i],a.provider.providerKind().replace("OpenAICompatible","openai")) == 0
    w.set(model, if same: a.provider.resolvedModel() else: "")

proc refreshChat(s: Screen) =
  let w = s.window
  let a = s.agent
  w.set(namePlate,a.name)
  w.set(heading, (if a.provider == nil: "Hors ligne"
                  else: a.provider.providerKind() & "  /  " & a.provider.resolvedModel()) &
      "    ·    " & $a.session.entries.len & " messages")
  w.visible(send,a.provider != nil)
  w.visible(prompt,a.provider != nil)
  let pos = w.index(setting)
  let previous = if pos >= 0 and pos < s.settings.len: s.settings[pos].id else: ""
  s.settings = a.settingList(cmGraphical,a.detailLevel)
  var labels: seq[string]
  var selected = 0
  for i, row in s.settings:
    labels.add(row.label)
    if row.id == previous: selected = i
  w.items(setting,labels,if labels.len > 0: selected else: -1)
  w.visible(setting,labels.len > 0)
  w.visible(apply,labels.len > 0)
  w.visible(activity,s.activityAvailable)
  s.showSetting()
  s.providers.setLen(0)
  if a.provider != nil and (a.canConfigure(cfgProvider,cmGraphical) or a.canConfigure(cfgModel,cmGraphical)):
    s.providers = a.controlModels()
    s.paired = s.providers.len > 0
    if not s.paired:
      if a.canConfigure(cfgProvider,cmGraphical): s.providers = a.controlProviderKinds()
      if s.providers.len == 0 and a.canConfigure(cfgModel,cmGraphical):
        s.providers = @[a.provider.providerKind()]
  var active = -1
  for i, item in s.providers:
    let pair = item.split(':',maxsplit=1)
    if cmpIgnoreCase(pair[0],a.provider.providerKind().replace("OpenAICompatible","openai")) == 0 and
        (not s.paired or pair[1] == a.provider.resolvedModel()): active = i
  w.items(provider,s.providers,active)
  w.visible(provider,s.providers.len > 0)
  w.visible(change,s.providers.len > 0)
  w.visible(model,s.providers.len > 0 and not s.paired)
  w.set(model,"")
  s.showProvider()

proc setProvider(s: Screen) =
  let w = s.window
  let i = w.index(provider)
  if i < 0 or i >= s.providers.len: raise newException(ValueError,"Select a provider")
  let pair = s.providers[i].split(':',maxsplit=1)
  let name = if s.paired: pair[1] else: w.read(model).strip()
  let cfg = if s.agent.canConfigure(cfgProvider,cmGraphical):
              %*{"provider":{"kind":pair[0],"model":name}}
            else: %*{"model":name}
  s.agent.applyRuntimeConfig(cfg,cmGraphical)

proc keyAllowed(s: Screen): bool =
  let a = s.agent
  s.options.apiKeys and a.canConfigure(cfgProvider, cmGraphical) and a.activeInference.len == 0 and
    a.provider != nil and a.provider.providerKind() != "ConsoleRelay" and a.provider.publicPriceFamily.len > 0

proc refresh(s: Screen) =
  let w = s.window
  let a = s.agent
  w.set(password,"")
  for f in [activity,prompt,send,setting,choice,Field.value,apply,provider,model,change,
      backPage,nextPage,skillFolder,saveCopy,loadCopy,setKey,password]: w.visible(f,false)
  w.set(activity,"Activité")
  w.set(setKey,"Appliquer la clé")
  w.visible(terminalTab,a.embeddedTerminal() != nil)
  for f in chatTab..terminalTab:
    w.enabled(f,ord(f)-ord(chatTab) != ord(s.tab)-ord(showChat))
  let current = if a.provider == nil: "Hors ligne"
                else: a.provider.providerKind() & " · " & a.provider.resolvedModel()
  w.selectPage(s.tab)
  w.set(namePlate,a.name)
  w.set(heading,current & "    ·    " & $a.session.entries.len & " messages")
  w.set(status, "Session " & a.session.sessionId & "    ·    " & $a.journal.events.len & " événements")
  case s.tab
  of showChat:
    s.chatText()
    w.set(apply,"Appliquer")
    s.refreshChat()
    w.focus()
  of showStats: w.sectionText(a.telemetryText(s.prices))
  of showContext: w.sectionText(a.contextText())
  of showTrace:
    let data = a.tracePage(s.page,s.options.fullTraces)
    w.set(conversation,data.text)
    w.highlight(0,hlTitle)
    w.visible(backPage,s.page > 0)
    w.visible(nextPage,s.page < data.last)
  of showCommands:
    let old = w.index(setting)
    s.commands.setLen(0)
    var names: seq[string]
    for item in a.controlCatalog(cmGraphical):
      if item.secureInput or item.prompted or item.startupSetting: continue
      names.add(item.name)
      s.commands.add(item)
    w.items(setting,names,if names.len > 0: max(0,min(old,names.high)) else: -1)
    w.visible(setting,names.len > 0)
    w.visible(apply,names.len > 0)
    w.set(apply,"Exécuter")
    w.set(conversation,if names.len == 0: "Aucune commande déclarée."
      elif s.commandOutput.len > 0: s.commandOutput
      else: "Choisissez une commande autorisée. Son résultat apparaîtra ici.")
    s.showSetting()
  of showTerminal:
    w.visible(prompt,true)
    w.visible(send,true)
    w.visible(activity,true)
    w.set(activity,"Compléter")
    s.terminalTextView()
    w.focus()
  of showSession:
    let enabled = a.recordingLevel != rlAnonymous
    w.visible(saveCopy,s.options.save and enabled)
    w.visible(loadCopy,s.options.load != nil and enabled)
    w.visible(password,s.keyAllowed)
    w.visible(setKey,s.keyAllowed)
    var info = "SESSION LOCALE    /    " & a.session.sessionId & "\n" & current
    if s.keyAllowed: info.add("\nClé API masquée pour le fournisseur actif. Elle reste en mémoire.")
    when NimAgentWithSkills:
      w.visible(skillFolder,s.options.skillFolders)
      if s.options.skillFolders:
        info.add("\n\nSKILLS   /   fichiers Markdown du dossier sélectionné")
        if a.skills != nil:
          info.add("\n" & a.skills.skillDir)
          for sk in a.skills.skills: info.add("\n•  " & sk.name)
        else: info.add("\nSélectionnez uniquement des instructions de confiance.")
    if enabled and (s.options.load != nil or s.options.save):
      info.add("\n\nSAUVEGARDES   /   choisissez un dossier privé. Les conversations restent lisibles sur disque.")
      if s.options.load != nil:
        info.add("\nCharger ouvre la copie choisie en écriture. Sauvegardez vos changements avant de quitter cette session.")
    w.sectionText(info & "\n\n" & s.sessionNote)
  else: discard
  if s.tab notin {showChat,showTerminal}: w.scrollStart()

proc navigate(s: Screen, action: Action) =
  if action == goBack: s.page = max(0,s.page-1)
  elif action == goNext: inc s.page
  else:
    s.tab = action
    s.page = -1
  s.refresh()

proc refreshPrices(s: Screen) =
  if epochTime() < s.refreshAt: return
  s.refreshAt = epochTime() + 60
  if s.agent.session.isSessionRunBusy or s.agent.journal.indeterminateActions.len > 0: return
  if s.options.pricePath.len > 0 and s.prices.refreshPrices(s.options.pricePath):
    s.agent.trackPrices(s.prices)

proc closeLoaded(s: Screen) =
  if s.release != nil:
    s.release()
    s.release = nil
    s.agent.storage.close()

proc loadHistory(s: Screen) =
  s.lines.setLen(0)
  s.activityAvailable = false
  for item in s.agent.declaredControls(cmGraphical):
    if item.id == "activity" and item.isQuery(): s.activityAvailable = true
  let session = s.agent.session
  for i in max(0,session.entries.len-40)..<session.entries.len:
    let msg = session.entries[i].message
    if msg.role == Role.Assistant and msg.content.len == 0 and msg.toolCalls.len > 0: continue
    if msg.role in {Role.User,Role.Assistant}:
      s.say(if msg.role == Role.User: "Vous" else: s.agent.name,msg.content)

proc loadSelected(s: Screen, path: string): Future[void] {.async.} =
  let selected = sessionCopyLocation(path)
  let id = selected.id
  let next = s.options.load(selected.folder,id)
  if next == nil or next == s.agent or next.storage == s.agent.storage:
    raise newException(ValueError,"Expected a fresh agent for this copy")
  var release: proc() {.closure.}
  var opened = false
  try:
    next.requireControl(cmGraphical)
    if next.session.sessionId != id or next.name != s.agent.name:
      raise newException(ValueError,"Different agent or session")
    release = next.claimOperator()
    next.trackPrices(s.prices)
    opened = await next.beginSession()
    if s.openedSession: discard await s.agent.endSession()
    s.closeLoaded()
  except:
    try:
      if opened: discard await next.endSession()
    finally:
      if release != nil: release()
      next.storage.close()
    raise
  s.openedSession = opened
  s.release = release
  s.agent = next
  next.setLocalPreference(ThemePreference,$s.theme)
  s.window.set(prompt,"")
  s.skillPresentation = nil
  s.commandOutput = ""
  s.sessionNote = "Session reprise · " & id
  s.loadHistory()
  if next.presentation == nil and next.session.getFact("_nimagent.presentation").len > 0:
    s.say("Reprise", "Rattachez les mêmes skills ou la présentation d’origine avant de poursuivre.")
  s.tab = showChat

when NimAgentWithSkills:
  proc selectSkills(s: Screen, path: string) =
    let a = s.agent
    let root = verifiedDirectory(path)
    var bytes = 0'i64
    var names: seq[string]
    for kind, file in walkDir(root):
      if not file.endsWith(".md"): continue
      if kind != pcFile or symlinkExists(file): raise newException(ValueError,"Expected plain files")
      let name = file.extractFilename.changeFileExt("")
      if name.len notin 1..120 or names.len >= 128: raise newException(ValueError,"Skill list too long")
      names.add(name)
      bytes += getFileSize(file)
      if bytes > 2_097_152: raise newException(ValueError,"Skill folder too large")
    if names.len == 0: raise newException(ValueError,"No Markdown instructions")
    let replacement = newSkillManager(root)
    replacement.loadSkills()
    names.setLen(0)
    for sk in replacement.skills:
      if a.presentation == nil or a.presentation == s.skillPresentation or a.presentation.skillSelected(sk.name):
        names.add(sk.name)
    if names.len == 0: raise newException(ValueError,"No permitted skills")
    a.prepareSetting(cmGraphical,"skill-folder","","")
    if a.presentation == nil or a.presentation == s.skillPresentation:
      a.exposeSkills(names)
      s.skillPresentation = a.presentation
    a.skills = replacement
    s.sessionNote = if names.len == 1: "Une skill autorisée pour le prochain tour."
                    else: $names.len & " skills autorisées pour le prochain tour."

proc perform(s: Screen, action: Action): Future[void] {.async.} =
  let a = s.agent
  let w = s.window
  a.requireModuleIdle()
  case action
  of submit:
    let text = w.read(prompt).strip()
    if a.provider == nil or text.len == 0: return
    w.set(prompt,"")
    s.say("Vous",text)
    let reply = await a.runResult(text)
    let label = case reply.status
      of rsCompleted: a.name
      of rsPartial: "Réponse partielle"
      of rsSuspended: "Session suspendue"
      of rsBlocked: "Exécution bloquée"
      of rsFailed: "Échec de l’exécution"
    s.say(label, if reply.text.len > 0: reply.text else: reply.code)
    if a.journal.indeterminateActions.len > 0:
      s.say("Vérification nécessaire","Consultez le journal avant de poursuivre. Aucune action n’a été rejouée.")
  of inspect:
    if s.activityAvailable: s.say("Activité",await a.invokeControl("activity","",cmGraphical))
  of updateSetting:
    let idx = w.index(setting)
    if s.tab == showCommands:
      if idx notin 0..<s.commands.len: return
      let item = s.commands[idx]
      let pos = w.index(choice)
      if item.choices.len > 0 and pos notin 0..<item.choices.len: return
      let raw = if item.choices.len > 0: item.choices[pos]
                elif item.parameter.len > 0: w.read(Field.value)
                else: ""
      s.commandOutput = await a.invokeControl(item.id,raw,cmGraphical)
      return
    if idx notin 0..<s.settings.len: return
    let row = s.settings[idx]
    let pos = w.index(choice)
    if row.choices.len > 0 and pos notin 0..<row.choices.len: return
    let raw = if row.choices.len == 0: w.read(Field.value) else: row.choices[pos]
    if raw != row.value:
      s.say("Réglages",await a.invokeControl(row.id,raw,cmGraphical))
  of updateModel:
    s.setProvider()
    s.say("Modèle actif",a.provider.providerKind() & " · " & a.provider.resolvedModel())
  of saveSession:
    if not s.options.save or a.recordingLevel == rlAnonymous: return
    let path = w.chooseFolder("Sauvegarder dans un dossier privé")
    if path.len > 0:
      a.prepareSetting(cmGraphical,"save-session","","")
      s.sessionNote = "Copie créée · " & (path / a.saveSessionCopy(path))
  of loadSession:
    if s.options.load == nil or a.recordingLevel == rlAnonymous: return
    let path = w.chooseFolder("Choisir une copie de confiance contenant COMPLETE")
    if path.len > 0: await s.loadSelected(path)
  of pickSkills:
    when NimAgentWithSkills:
      if s.options.skillFolders:
        let path = w.chooseFolder("Choisir un dossier de skills de confiance")
        if path.len > 0: s.selectSkills(path)
  of updateKey:
    if not s.keyAllowed: return
    var key = w.read(password)
    w.set(password,"")
    defer: clearSecureInput(key)
    if key.len notin 1..4096 or key.contains({'\0','\r','\n'}):
      raise newException(ValueError,"Invalid key")
    a.prepareSetting(cmGraphical,"provider-secret","","")
    if not s.keyAllowed: raise newException(ValueError,"Provider locked")
    a.provider.setApiKey(key)
    s.sessionNote = "Clé appliquée en mémoire · " & a.provider.providerKind()
  else: discard

proc execute(s: Screen, action: Action): Future[void] {.async.} =
  let a = s.agent
  let w = s.window
  let prior = a.runCancellation
  let turn = action == submit or (action == updateSetting and s.tab == showCommands)
  if turn: a.runCancellation = newRunCancellation(proc(): bool = prior.cancellationRequested())
  defer:
    if turn: a.runCancellation = prior
  for field in [themePicker,prompt,setting,Field.value,choice,apply,provider,model,change,activity,
      skillFolder,saveCopy,loadCopy,setKey,password]: w.enabled(field,false)
  w.enabled(send,turn)
  w.set(send,"Arrêter")
  w.set(status,"Exécution en cours…")
  try:
    let work = s.perform(action)
    while not work.finished:
      let event = w.step()
      if event == closeWindow: s.closing = true
      if event in {showChat..showTrace,goBack,goNext}:
        s.navigate(event)
        w.visible(send,turn)
        w.set(status,"Exécution en cours…")
      if turn and event in {closeWindow,submit}:
        a.runCancellation.requestCancellation()
        w.enabled(send,false)
        w.set(status,"Interruption demandée. Attente du résultat…")
      await sleepAsync(15)
    await work
  except CatchableError:
    let reason = case action
      of saveSession,loadSession: "Vérifiez le dossier, son marqueur COMPLETE et le verrou de session."
      of pickSkills: "Choisissez un dossier de fichiers .md autorisés, sans liens et de 2 Mio au maximum."
      of updateKey: "Clé refusée. Vérifiez le fournisseur et les droits."
      else: "Vérifiez les droits, les limites et le journal. Aucun renvoi automatique."
    if s.tab == showSession: s.sessionNote = reason
    elif s.tab == showCommands: s.commandOutput = reason
    else: s.say("Opération interrompue",reason)
  if not s.closing:
    for field in [themePicker,prompt,send,setting,Field.value,choice,apply,provider,model,change,activity,
        skillFolder,saveCopy,loadCopy,setKey,password]: w.enabled(field,true)
    w.set(send,"Envoyer")
    w.set(status,"Prêt")
    s.refresh()

proc runTerminal(s: Screen): Future[void] {.async.} =
  ## The installed chatLoop owns command parsing, approvals, queues and lifecycle.
  ## The native widgets only supply text and drain the UI on the same thread.
  let a = s.agent
  let enter = a.embeddedTerminal()
  if enter == nil: return
  let w = s.window
  let draft = w.read(prompt)
  # Looking up commands or changing the theme must not replace the visible
  # conversation with the intermediate planner and tool messages in history.
  let previousSession = a.session
  let previousCount = previousSession.entries.len
  let previousLast = if previousCount > 0: previousSession.entries[^1].messageId else: ""
  proc syncTheme() =
    let current = visualTheme(a.localPreference(ThemePreference))
    if current != s.theme:
      s.theme = current
      w.applyTheme(current)
  w.set(prompt,"")
  s.requested = showChat
  s.navigate(showTerminal)
  let prior = a.runCancellation
  a.runCancellation = newRunCancellation(proc(): bool = prior.cancellationRequested())
  proc append(text: string) =
    s.terminalText.add(text.replace("\0","�"))
    if s.terminalText.len > 128*1024:
      var cut = s.terminalText.len - 96*1024
      while (ord(s.terminalText[cut]) and 0xc0) == 0x80: inc cut
      s.terminalText = s.terminalText[cut..^1]
    s.terminalTextView()
  proc consume(): string =
    result = w.read(prompt)
    w.set(prompt,"")
  proc ask(label: string, secret: bool, value: var string): bool =
    syncTheme()
    # Secondary TUI prompts are modal. Discard partial lines before approval.
    w.set(prompt,"")
    w.set(password,"")
    w.enabled(themePicker,false)
    w.visible(password,secret)
    w.visible(setKey,secret)
    w.set(setKey,"Valider")
    w.visible(prompt,not secret)
    w.visible(send,not secret)
    w.visible(activity,false)
    if secret: w.focusPassword()
    else: w.focus()
    append("\n" & label & "\n")
    w.set(status,if secret: "Saisie masquée · Entrée pour valider" else: "Réponse requise")
    defer:
      w.set(password,"")
      w.set(prompt,"")
      w.enabled(themePicker,true)
      w.visible(setKey,false)
      w.visible(password,false)
      w.visible(prompt,true)
      w.visible(send,true)
      w.visible(activity,true)
      w.focus()
    while not s.closing:
      let event = w.step()
      if event == closeWindow: s.closing = true
      if event in {showChat..showSession}: return false
      if (secret and event == updateKey) or (not secret and event == submit):
        value = if secret: w.read(password) else: consume()
        return not secret or value.len > 0
      sleep(15)
  proc readLine(label: string, suggest: Completion): Future[TerminalLine] {.async.} =
    syncTheme()
    w.enabled(themePicker,true)
    w.set(heading,a.config.model & "    ·    " & $a.session.entries.len & " messages")
    let hint = "Terminal   ·   Compléter propose les commandes   ·   /quit retour"
    w.set(status,hint)
    var candidates:seq[string]
    proc closeSuggestions() =
      candidates.setLen(0)
      w.visible(setting,false)
      w.visible(apply,false)
      w.set(status,hint)
    defer:
      if candidates.len > 0:
        w.visible(setting,false)
        w.visible(apply,false)
    w.focus()
    while not s.closing:
      s.refreshPrices()
      let event = w.step()
      case event
      of closeWindow: s.closing = true
      of showChat..showSession:
        s.requested = event
        break
      of selectTheme: s.switchTheme()
      of inspect:
        let prefix = w.read(prompt)
        closeSuggestions()
        candidates = suggest(if prefix.len == 0: "/" else: prefix)
        if candidates.len == 1:
          w.set(prompt,candidates[0])
          w.focus()
        elif candidates.len > 1:
          w.items(setting,candidates,0)
          w.set(apply,"Insérer")
          w.visible(setting,true)
          w.visible(apply,true)
          w.set(status,"Choisissez une commande puis cliquez sur Insérer. Entrée valide le texte.")
        else:
          w.set(status,"Aucune suggestion. Tapez / pour consulter les commandes.")
          w.focus()
      of updateSetting:
        let i = w.index(setting)
        if i >= 0 and i < candidates.len:
          w.set(prompt,candidates[i])
        closeSuggestions()
        w.focus()
      of submit:
        w.enabled(themePicker,false)
        let line = consume()
        append(label & line & "\n")
        w.set(status,"Exécution   ·   /interrupt suivi de votre consigne pour intervenir")
        return (true,line)
      else: discard
      await sleepAsync(20)
    return (false,"")
  proc pollLine(): string =
    let event = w.step()
    case event
    of closeWindow:
      s.closing = true
      a.runCancellation.requestCancellation()
    of submit: return consume()
    of showChat..showSession:
      w.set(status,"Attendez la fin du tour ou utilisez /interrupt avec une consigne.")
    else: discard
  let port = TuiPort(write:append,ask:ask,read:readLine,poll:pollLine,
    clear:proc() =
      s.terminalText = ""
      w.set(conversation,""))
  try:
    await enter(a,port)
  finally:
    a.runCancellation = prior
    w.set(password,"")
    w.set(prompt,draft)
    if not s.closing:
      w.enabled(themePicker,true)
      syncTheme()
      if a.session != previousSession or a.session.entries.len != previousCount or
          (previousCount > 0 and a.session.entries[^1].messageId != previousLast):
        s.loadHistory()
      s.navigate(s.requested)

proc runWindow(a: Agent, options: WindowOptions): Future[void] {.async.} =
  a.requireControl(cmGraphical)
  let s = Screen(agent:a,window:openWindow("NimAgent · " & a.name), options:options,
    prices:bundledPrices(),tab:showChat,page: -1)
  defer:
    s.window.set(password,"")
    s.window.dispose()
    try:
      if s.openedSession: discard await s.agent.endSession()
    finally:
      s.closeLoaded()
  s.openedSession = await a.beginSession()
  s.loadHistory()
  s.refreshPrices()
  s.refresh()
  s.theme = visualTheme(a.localPreference(ThemePreference))
  s.window.applyTheme(s.theme)
  while not s.closing:
    let action = s.window.step()
    case action
    of idle:
      s.refreshPrices()
      await sleepAsync(20)
    of selectTheme: s.switchTheme()
    of selectSetting: s.showSetting()
    of selectProvider: s.showProvider()
    of closeWindow: break
    of showTerminal: await s.runTerminal()
    of showChat..showSession,goBack,goNext: s.navigate(action)
    else: await s.execute(action)

proc gui*(settings = true, level = dlSimple, fullTraces = false, skillFolders = false,
    apiKeys = false, save = true, load: ResumeWindow = nil, pricePath = defaultPricePath(),
    terminal = not defined(nimagentNoGuiTerminal)): ControlModule =
  ## Local GTK/Win32 window. No connections or tool grants. Reload requires
  ## a factory so the host, never the copy, selects capabilities and credentials.
  when not NimAgentWithSkills:
    if skillFolders: raise newException(ValueError, "Enable skills with -d:withSkills")
  let opts = WindowOptions(fullTraces:fullTraces, skillFolders:settings and skillFolders,
    apiKeys:settings and apiKeys, save:save, load:load, pricePath:pricePath)
  proc open(a: Agent): Future[void] = runWindow(a,opts)
  proc attach(a: Agent) =
    var prices = bundledPrices()
    if pricePath.len > 0: discard prices.refreshPrices(pricePath)
    a.trackPrices(prices)
  var embedded: EmbeddedTerminal
  when not defined(nimagentNoGuiTerminal):
    if terminal:
      embedded = proc(a: Agent, port: TuiPort): Future[void] =
        a.chatLoop(tui = TuiOptions(enabled:true,color:false,compact:true,port:port))
  else:
    if terminal: raise newException(ValueError, "Terminal excluded by this build")
  localWindowInterface(settings,level,open,attach,embedded)
