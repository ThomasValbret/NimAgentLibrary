## Toolkit-independent terminal I/O. Only a terminal component supplies
## the input loop. The native shell binds these callbacks on entry.
import std/[os, strutils]
import ../agent
import ../runtime/errors
import ../composition
import ../utils/async_compat
import ./tui_port

type
  Field* = enum
    heading, conversation, prompt, send, setting, value, choice, apply,
    provider, model, change, activity, status,
    chatTab, statsTab, contextTab, traceTab, commandTab, sessionTab, terminalTab,
    backPage, nextPage, skillFolder, saveCopy, loadCopy, setKey, password, namePlate, themePicker
  Action* = enum
    idle, submit, updateSetting, updateModel, inspect, selectSetting, selectProvider, closeWindow,
    showChat, showStats, showContext, showTrace, showCommands, showSession, showTerminal,
    goBack, goNext, pickSkills, saveSession, loadSession, updateKey, selectTheme

  WindowPort* = ref object
    transcript*: string
    closing*: bool
    requested*: Action
    read*: proc(field: Field): string {.closure.}
    put*: proc(field: Field, text: string) {.closure.}
    visible*, enabled*: proc(field: Field, flag: bool) {.closure.}
    index*: proc(field: Field): int {.closure.}
    items*: proc(field: Field, values: seq[string], selected: int) {.closure.}
    display*: proc(text: string) {.closure.}
    step*: proc(): Action {.closure.}
    tick*, focus*, focusPassword*, syncTheme*, switchTheme*: proc() {.closure.}
  TerminalPump* = proc(a: Agent, w: WindowPort, enter: EmbeddedTerminal): Future[void] {.closure.}

proc pumpTerminal*(a: Agent, w: WindowPort, enter: EmbeddedTerminal): Future[void] {.async.} =
  let draft = w.read(prompt)
  w.put(prompt,"")
  let prior = a.runCancellation
  a.runCancellation = newRunCancellation(proc(): bool = prior.cancellationRequested())
  proc append(text: string) =
    w.transcript.add(text.replace("\0","�"))
    if w.transcript.len > 128*1024:
      var cut = w.transcript.len - 96*1024
      while (ord(w.transcript[cut]) and 0xc0) == 0x80: inc cut
      w.transcript = w.transcript[cut..^1]
    w.display(w.transcript)
  proc consume(): string =
    result = w.read(prompt)
    w.put(prompt,"")
  proc ask(label: string, secret: bool, value: var string): bool =
    w.syncTheme()
    # Secondary TUI prompts are modal. Discard partial lines before approval.
    w.put(prompt,"")
    w.put(password,"")
    w.enabled(themePicker,false)
    w.visible(password,secret)
    w.visible(setKey,secret)
    w.put(setKey,"Valider")
    w.visible(prompt,not secret)
    w.visible(send,not secret)
    w.visible(activity,false)
    if secret: w.focusPassword()
    else: w.focus()
    append("\n" & label & "\n")
    w.put(status,if secret: "Saisie masquée · Entrée pour valider" else: "Réponse requise")
    defer:
      w.put(password,"")
      w.put(prompt,"")
      w.enabled(themePicker,true)
      w.visible(setKey,false)
      w.visible(password,false)
      w.visible(prompt,true)
      w.visible(send,true)
      w.visible(activity,true)
      w.focus()
    while not w.closing:
      let event = w.step()
      if event == closeWindow: w.closing = true
      if event in {showChat..showTerminal}: return false
      if (secret and event == updateKey) or (not secret and event == submit):
        value = if secret: w.read(password) else: consume()
        return not secret or value.len > 0
      sleep(15)
  proc readLine(label: string, suggest: Completion): Future[TerminalLine] {.async.} =
    w.syncTheme()
    w.enabled(themePicker,true)
    w.put(heading,a.config.model & "    ·    " & $a.session.entries.len & " messages")
    let hint = "Terminal   ·   Compléter propose les commandes   ·   /quit retour"
    w.put(status,hint)
    var candidates:seq[string]
    proc closeSuggestions() =
      candidates.setLen(0)
      w.visible(setting,false)
      w.visible(apply,false)
      w.put(status,hint)
    defer:
      if candidates.len > 0:
        w.visible(setting,false)
        w.visible(apply,false)
    w.focus()
    while not w.closing:
      w.tick()
      let event = w.step()
      case event
      of closeWindow: w.closing = true
      of showChat..showTerminal:
        w.requested = event
        break
      of selectTheme: w.switchTheme()
      of inspect:
        let prefix = w.read(prompt)
        closeSuggestions()
        candidates = suggest(if prefix.len == 0: "/" else: prefix)
        if candidates.len == 1:
          w.put(prompt,candidates[0])
          w.focus()
        elif candidates.len > 1:
          w.items(setting,candidates,0)
          w.put(apply,"Insérer")
          w.visible(setting,true)
          w.visible(apply,true)
          w.put(status,"Choisissez une commande puis cliquez sur Insérer. Entrée valide le texte.")
        else:
          w.put(status,"Aucune suggestion. Tapez / pour consulter les commandes.")
          w.focus()
      of updateSetting:
        let i = w.index(setting)
        if i >= 0 and i < candidates.len:
          w.put(prompt,candidates[i])
        closeSuggestions()
        w.focus()
      of submit:
        w.enabled(themePicker,false)
        let line = consume()
        append(label & line & "\n")
        w.put(status,"Exécution   ·   /interrupt suivi de votre consigne pour intervenir")
        return (true,line)
      else: discard
      await sleepAsync(20)
    return (false,"")
  proc pollLine(): string =
    let event = w.step()
    case event
    of closeWindow:
      w.closing = true
      a.runCancellation.requestCancellation()
    of submit: return consume()
    of showChat..showTerminal:
      w.put(status,"Attendez la fin du tour ou utilisez /interrupt avec une consigne.")
    else: discard
  let port = TuiPort(write:append,ask:ask,read:readLine,poll:pollLine,
    clear:proc() =
      w.transcript = ""
      w.put(conversation,""))
  try:
    await enter(a,port)
  finally:
    a.runCancellation = prior
    w.put(password,"")
    w.put(prompt,draft)
    if not w.closing:
      w.enabled(themePicker,true)
      w.syncTheme()
