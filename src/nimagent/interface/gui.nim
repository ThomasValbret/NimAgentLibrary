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
from ./window_port import TerminalPump, WindowPort, pumpTerminal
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

proc connectTerminal(s: Screen, enter: EmbeddedTerminal, pump: TerminalPump,
                     tick: proc() {.closure.}): Future[void] {.async.} =
  let w = s.window
  let host = WindowPort(transcript: s.terminalText, requested: s.requested, tick: tick)
  host.read = proc(f: Field): string = w.read(f)
  host.put = proc(f: Field, text: string) = w.set(f, text)
  host.visible = proc(f: Field, flag: bool) = w.visible(f, flag)
  host.enabled = proc(f: Field, flag: bool) = w.enabled(f, flag)
  host.index = proc(f: Field): int = w.index(f)
  host.items = proc(f: Field, values: seq[string], i: int) = w.items(f, values, i)
  host.step = proc(): Action = w.step()
  host.focus = proc() = w.focus()
  host.focusPassword = proc() = w.focusPassword()
  host.display = proc(text: string) =
    s.terminalText = text
    s.terminalTextView()
  host.switchTheme = proc() = s.switchTheme()
  host.syncTheme = proc() =
    let current = visualTheme(s.agent.localPreference(ThemePreference))
    if current != s.theme:
      s.theme = current
      w.applyTheme(current)
  try:
    await pump(s.agent, host, enter)
  finally:
    s.closing = host.closing
    s.requested = host.requested
    s.terminalText = host.transcript

proc runTerminal(s: Screen): Future[void] {.async.} =
  ## The installed chatLoop owns command parsing, approvals, queues and lifecycle.
  ## The native widgets only supply text and drain the UI on the same thread.
  let a = s.agent
  let enter = a.embeddedTerminal()
  if enter == nil: return
  # Looking up commands or changing the theme must not replace the visible
  # conversation with the intermediate planner and tool messages in history.
  let previousSession = a.session
  let previousCount = previousSession.entries.len
  let previousLast = if previousCount > 0: previousSession.entries[^1].messageId else: ""
  s.requested = showChat
  s.navigate(showTerminal)
  await s.connectTerminal(enter, pumpTerminal, proc() = s.refreshPrices())
  if not s.closing:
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
    terminal = not defined(nimagentNoGuiTerminal), theme = visualTheme()): ControlModule =
  ## Local GTK/Win32 window. No connections or tool grants. Reload requires
  ## a factory so the host, never the copy, selects capabilities and credentials.
  when not NimAgentWithSkills:
    if skillFolders: raise newException(ValueError, "Enable skills with -d:withSkills")
  let opts = WindowOptions(fullTraces:fullTraces, skillFolders:settings and skillFolders,
    apiKeys:settings and apiKeys, save:save, load:load, pricePath:pricePath)
  proc open(a: Agent): Future[void] =
    if a.localPreference(ThemePreference).len == 0: a.setLocalPreference(ThemePreference, $theme)
    runWindow(a,opts)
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

# Explicit layouts share the native shell and terminal port with gui(), but
# dispatch only through the callbacks supplied by the selected components.
from ./panels import nil
export panels

type PanelWindow = ref object
  screen: Screen
  state: panels.PanelState
  view: panels.PanelFrame
  menu: seq[int]
  buttons: seq[int]
  drafts: seq[string]
  note: string

proc editSelection(p: PanelWindow) =
  let w = p.screen.window
  let i = w.index(setting)
  w.visible(choice, false)
  w.visible(Field.value, false)
  if i notin 0..<p.menu.len: return
  let row = p.view.actions[p.menu[i]]
  if row.choices.len > 0:
    w.items(choice, row.choices, row.choices.find(row.initial))
    w.visible(choice, true)
  elif row.editable:
    w.set(Field.value, row.initial)
    w.visible(Field.value, true)
  w.set(status, panels.panelText(row.label & "   " & row.hint))

proc groupStart(p: PanelWindow): int =
  if p.state.layout.tabs.len > 7: (p.state.index div 6) * 6 else: 0

proc draw(p: PanelWindow, delta = 0) =
  let s = p.screen
  let a = s.agent
  let w = s.window
  let item = panels.current(p.state)
  let tabs = p.state.layout.tabs
  let start = p.groupStart()
  let selected = p.state.index - start
  let previous = w.index(setting)
  for f in [activity,prompt,send,setting,choice,Field.value,apply,provider,model,change,
      backPage,nextPage,skillFolder,saveCopy,loadCopy,setKey,password]: w.visible(f, false)
  w.set(password, "")
  w.set(Field.value, "")
  w.set(namePlate, a.name)
  w.set(heading, item.title & "    ·    " & $a.session.entries.len & " messages")
  w.set(status, "Session " & a.session.sessionId)
  for slot in 0..6:
    let field = Field(ord(chatTab) + slot)
    let more = tabs.len > 7 and slot == 6
    let visible = more or start + slot < tabs.len
    w.visible(field, visible)
    if not visible: continue
    w.enabled(field, slot != selected)
    if more:
      w.set(field, "Autres →")
      w.setIcon(slot, ord(panels.iconFolder))
    else:
      w.set(field, tabs[start + slot].title)
      w.setIcon(slot, ord(tabs[start + slot].icon))
  s.tab = Action(ord(showChat) + selected)
  w.selectPage(s.tab, Action(ord(showChat) + ord(item.icon)))
  w.visible(activity, true)
  w.set(activity, "Actualiser")
  p.buttons.setLen(0)
  p.menu.setLen(0)
  p.view = panels.PanelFrame()
  if item.enter != nil:
    w.visible(prompt, true)
    w.visible(send, true)
    w.set(activity, "Compléter")
    s.terminalTextView()
    return
  try: p.view = panels.frame(p.state, delta)
  except CatchableError: p.view.body = "Affichage indisponible."
  var body = p.view.body
  if body.len == 0: body = "Aucun élément disponible."
  if p.note.len > 0: body.add("\n\n" & panels.panelText(p.note))
  w.sectionText(body)
  w.visible(backPage, p.view.last > 0 and p.view.page > 0)
  w.visible(nextPage, p.view.last > 0 and p.view.page < p.view.last)
  var names: seq[string]
  for i, row in p.view.actions:
    if not row.editable and p.buttons.len < 3:
      let field = Field(ord(skillFolder) + p.buttons.len)
      w.set(field, panels.panelText(row.label))
      w.visible(field, true)
      p.buttons.add(i)
    else:
      names.add(panels.panelText(row.label))
      p.menu.add(i)
  if names.len > 0:
    w.items(setting, names, clamp(previous, 0, names.high))
    w.visible(setting, true)
    w.visible(apply, true)
    w.set(apply, "Appliquer")
    p.editSelection()
  if item.sendMessage != nil and a.provider != nil:
    w.visible(prompt, true)
    w.visible(send, true)
    w.focus()
  else: w.scrollStart()

proc switchPanel(p: PanelWindow, event: Action) =
  let slot = ord(event) - ord(showChat)
  let tabs = p.state.layout.tabs
  var next = p.groupStart() + slot
  if tabs.len > 7 and slot == 6 and next >= tabs.len: next = 0
  if next notin 0..<tabs.len: return
  let w = p.screen.window
  p.drafts[p.state.index] = w.read(prompt)
  p.state.index = next
  w.set(prompt, p.drafts[next])
  w.items(setting, @[], -1)
  p.note = ""
  p.draw()

proc performPanel(p: PanelWindow, event: Action): Future[string] =
  let w = p.screen.window
  if event == submit:
    let sendMessage = panels.current(p.state).sendMessage
    let line = w.read(prompt).strip()
    if sendMessage == nil or line.len == 0: raise newException(ValueError, "No message")
    w.set(prompt, "")
    return sendMessage(p.screen.agent, cmGraphical, line)
  if event in {pickSkills..loadSession}:
    let i = ord(event) - ord(pickSkills)
    if i notin 0..<p.buttons.len: raise newException(ValueError, "No button")
    return p.view.actions[p.buttons[i]].invoke("")
  let i = w.index(setting)
  if i notin 0..<p.menu.len: raise newException(ValueError, "No action")
  let row = p.view.actions[p.menu[i]]
  var value: string
  if row.choices.len > 0:
    let j = w.index(choice)
    if j notin 0..<row.choices.len: raise newException(ValueError, "Select a value")
    value = row.choices[j]
  elif row.editable: value = w.read(Field.value)
  row.invoke(value)

proc executePanel(p: PanelWindow, event: Action): Future[void] {.async.} =
  let s = p.screen
  let w = s.window
  let a = s.agent
  let prior = a.runCancellation
  a.runCancellation = newRunCancellation(proc(): bool = prior.cancellationRequested())
  defer: a.runCancellation = prior
  for f in [themePicker,prompt,setting,Field.value,choice,apply,activity,skillFolder,saveCopy,loadCopy]:
    w.enabled(f, false)
  w.visible(prompt, true)
  w.visible(send, true)
  w.set(send, "Arrêter")
  w.set(status, "Exécution en cours…")
  try:
    let work = p.performPanel(event)
    while not work.finished:
      let next = w.step()
      if next == closeWindow: s.closing = true
      if next in {submit, closeWindow}:
        a.runCancellation.requestCancellation()
        w.enabled(send, false)
        w.set(status, "Interruption demandée. Attente du résultat…")
      await sleepAsync(15)
    p.note = await work
  except CatchableError:
    p.note = "Opération interrompue. Vérifiez les droits et le journal avant de réessayer."
  if not s.closing:
    for f in [themePicker,prompt,send,setting,Field.value,choice,apply,activity,skillFolder,saveCopy,loadCopy]:
      w.enabled(f, true)
    w.set(send, "Envoyer")
    p.draw()

proc runPanels(a: Agent, layout: panels.PanelLayout): Future[void] {.async.} =
  let state = panels.openPanels(layout, a, cmGraphical)
  let w = openWindow("NimAgent · " & a.name, defaults = false)
  w.set(backPage, "Précédent")
  w.set(nextPage, "Suivant")
  defer:
    w.set(password, "")
    w.dispose()
  let opened = await a.beginSession()
  defer:
    if opened: discard await a.endSession()
  let s = Screen(agent: a, window: w, theme: visualTheme(a.localPreference(ThemePreference)))
  let p = PanelWindow(screen: s, state: state, drafts: newSeq[string](layout.tabs.len))
  w.applyTheme(s.theme)
  p.draw()
  while not s.closing:
    if panels.current(state).enter != nil:
      let enter = a.embeddedTerminal()
      if enter == nil: raise newException(ValueError, "Terminal disabled")
      s.requested = idle
      await s.connectTerminal(enter, panels.current(state).pump, proc() = panels.tick(state))
      if s.closing: break
      if s.requested == idle:
        if layout.tabs.len == 1: break
        s.requested = if state.index == 0: showStats else: showChat
        if p.groupStart() > 0: s.requested = showTerminal
      p.switchPanel(s.requested)
      continue
    let event = w.step()
    case event
    of idle:
      panels.tick(state)
      await sleepAsync(20)
    of selectTheme: s.switchTheme()
    of closeWindow: break
    of showChat..showTerminal: p.switchPanel(event)
    of selectSetting: p.editSelection()
    of submit,updateSetting,pickSkills..loadSession: await p.executePanel(event)
    of inspect,goNext,goBack:
      p.note = ""
      p.draw(if event == goNext: 1 elif event == goBack: -1 else: 0)
    else: discard

proc gui*(tabs: openArray[panels.UiTab], theme = visualTheme(), settings = true,
          level = dlSimple): ControlModule =
  ## Link only the requested panel implementations. No implicit terminal.
  let layout = panels.panelLayout(tabs, theme)
  var embedded: EmbeddedTerminal
  for item in layout.tabs:
    if item.enter != nil:
      when defined(nimagentNoGuiTerminal):
        raise newException(ValueError, "Terminal excluded by this build")
      else:
        let enter = item.enter
        embedded = proc(a: Agent, port: TuiPort): Future[void] =
          enter(a, port, nil, false, false, false)
  localWindowInterface(settings, level, proc(a: Agent): Future[void] = runPanels(a, layout),
    layout.attach, embedded)
