## Companion-only terminal client of the same authenticated loopback API as the Web UI.
import std/[httpclient, json, os, strutils, tables, terminal]
import ../cli/[secure_terminal, terminal_style, tool_preview]
import ../controls/secure_input
import ../utils/platform
when NimAgentPlatformPosix:
  from std/posix import TPollfd, POLLIN, poll

type
  TerminalLogin* = tuple[url, token: string]
  Panel = ref object
    id, control, trace, relay, instance: string
    routes: seq[JsonNode]
    settings: JsonNode
  Desk = ref object
    login: TerminalLogin
    panels: seq[Panel]
    selected: Panel
    hello: JsonNode
    request, after: int64

proc stop() {.noreturn.} = raise newException(ValueError, "Console request refused")

var appearance {.threadvar.}: VisualTheme

proc safe(value: string): string = printableOutput(value)

proc style(ink: Ink, value:string):string =
  appearance.paint(ink,safe(value),supportsPaint())

proc heading(label: string) =
  echo "\n", style(inkMark," NIMAGENT "), "  ", style(inkGold,label)

proc ask(prompt: string): string =
  stdout.write(style(inkBlue,prompt & " > "))
  stdout.flushFile()
  if not stdin.readLine(result): raise newException(EOFError, "Terminal closed")
  result = result.strip()

proc choose(prompt: string, choices: seq[string]): int =
  if choices.len == 0: return -1
  for i, item in choices: echo "  ", style(inkGold, $(i+1)), "  ", safe(item)
  let s = ask(prompt & " · Entrée pour revenir")
  if s.len == 0 or s == "0": return -1
  let n = parseInt(s)
  if n notin 1..choices.len: stop()
  n-1

proc pickTheme() =
  heading("Apparence  /  " & ThemeLabels[ord(appearance)])
  let index = choose("Thème", @ThemeLabels)
  if index >= 0: appearance = VisualTheme(index)

proc hidden(): string =
  case readSecureTerminal(result)
  of sisAccepted: discard
  of sisUnsafe: raise newException(EOFError, "Unsafe terminal")
  else: stop()

proc api(d: Desk, action: string, endpoint = "", payload: JsonNode = nil): JsonNode =
  let frame = %*{"action": action}
  if endpoint.len > 0:
    frame["endpoint"] = %endpoint
    frame["payload"] = if payload == nil: newJObject() else: payload
  let client = newHttpClient(maxRedirects = 0, timeout = 9000)
  defer: client.close()
  client.headers = newHttpHeaders({"Content-Type":"application/json",
    "Origin":d.login.url, "Authorization":"Bearer " & d.login.token})
  var body = $frame
  defer: clearSecureInput(body)
  let response = client.request(d.login.url & "/api", httpMethod = HttpPost, body = body)
  if response.code != Http200: stop()
  result = parseJson(response.body)

proc loadFleet(d: Desk) =
  let catalog = d.api("catalog")
  var groups = initOrderedTable[string, Panel]()
  for route in catalog["endpoints"]:
    let agent = route["agent"].getStr
    if agent notin groups:
      groups[agent] = Panel(id:agent, settings: %*{"view":"timeline", "rows":12, "repeat":1, "sampling":{}})
    let p = groups[agent]
    p.routes.add(route)
    if route["kind"].getStr == "control":
      if p.control.len == 0:
        p.control = route["id"].getStr
        p.relay = p.control
    elif p.trace.len == 0: p.trace = route["id"].getStr
  for p in groups.values: d.panels.add(p)

proc fleet(d: Desk) =
  heading("NimAgent  /  Flotte")
  var choices: seq[string]
  for p in d.panels:
    var links: seq[string]
    var name = p.id
    for route in p.routes:
      var state = "hors ligne"
      try:
        let info = d.api("status", route["id"].getStr)
        name = info{"name"}.getStr & "  " & info{"role"}.getStr & "  " & info{"location"}.getStr
        let incoming = info{"incoming"}.getBool
        let outgoing = info{"outgoing"}.getBool
        state = if incoming and outgoing: "chiffré"
                elif incoming: "retour chiffré"
                elif outgoing: "envoi chiffré"
                else: "en clair"
        if info{"occupied"}.getBool: state.add(" · occupé")
      except CatchableError: discard
      links.add(route["kind"].getStr & "/" & route["transport"].getStr & " " & state)
    choices.add(p.id & " · " & name & "  " & links.join(" | "))
  var index = -1
  while true:
    index = choose("Agent", choices & @["Thème · " & ThemeLabels[ord(appearance)]])
    if index != choices.len: break
    pickTheme()
  if index >= 0:
    d.selected = d.panels[index]
    d.selected.instance = ""

proc release(d: Desk) =
  if d.hello != nil:
    try: discard d.api("disconnect", d.selected.control, %*{"connection":d.hello["connection"]})
    except CatchableError: discard
    d.hello = nil

proc acquire(d: Desk) =
  let p = d.selected
  if p.control.len == 0: stop()
  let info = d.api("status",p.control)
  if info{"instance"}.getStr != p.instance: stop()
  if info{"occupied"}.getBool:
    echo "Contrôle occupé. Libérez-le dans l’autre interface avant de continuer."
    stop()
  d.hello = d.api("connect",p.control)
  if d.hello{"instance"}.getStr != p.instance or d.hello{"activeRequest"}.getBiggestInt != 0:
    d.release()
    stop()
  d.request = d.hello["nextRequest"].getBiggestInt
  d.after = d.hello["latestSeq"].getBiggestInt

proc submit(d: Desk, frame: JsonNode): int64 =
  result = d.request
  frame["version"] = %1
  frame["request"] = %result
  frame["session"] = d.hello["session"]
  frame["connection"] = d.hello["connection"]
  let ack = d.api("submit",d.selected.control,%*{"connection":d.hello["connection"],"frame":frame})
  inc d.request
  if ack{"kind"}.getStr != "ack": stop()

proc perform(d: Desk, frame: JsonNode): JsonNode =
  let id = d.submit(frame)
  when NimAgentPlatformPosix:
    var interrupted = false
    let canStop = d.hello{"capabilities","cancel"}.getBool and frame["kind"].getStr in ["turn","test","continue"]
    let canIntervene = d.hello{"capabilities","intervention"}.getBool and frame["kind"].getStr in ["turn","continue"]
    if canStop: echo "En cours · /stop puis Entrée pour interrompre"
    if canIntervene: echo "/intervenir suivi de votre consigne pour proposer une correction"
  while true:
    let state = d.api("poll",d.selected.control,%*{"connection":d.hello["connection"], "after":d.after})
    d.after = state["latestSeq"].getBiggestInt
    if state{"activeRequest"}.getBiggestInt == 0:
      let receipt = state["lastReceipt"]
      if receipt{"request"}.getBiggestInt != id: stop()
      echo safe(receipt{"text"}.getStr(receipt{"status"}.getStr))
      if receipt.hasKey("elapsedMs"):
        echo safe(receipt{"model"}.getStr), " · ", receipt["elapsedMs"].getInt, " ms · ", safe(receipt["status"].getStr)
      if receipt{"reconciliationRequired"}.getBool: echo "Action à vérifier côté hôte."
      return state
    let pending = state{"pendingApproval"} != nil and state["pendingApproval"].kind == JObject
    if pending:
      let approval = state["pendingApproval"].copy()
      approval["kind"] = %"approval"
      approval["approved"] = %(frame["kind"].getStr != "test" and
        ask("Autoriser " & approval{"action"}.getStr & " · oui/non") == "oui")
      discard d.submit(approval)
    when NimAgentPlatformPosix:
      if (canStop or canIntervene) and not interrupted and not pending:
        var fd = TPollfd(fd: 0, events: POLLIN)
        if poll(addr fd, 1, 0) > 0 and (fd.revents and POLLIN) != 0:
          var line: string
          if stdin.readLine(line):
            if canStop and line.strip == "/stop":
              discard d.submit(%*{"kind":"cancel", "target":id})
              interrupted = true
            elif canIntervene and line.startsWith("/intervenir ") and line[12..^1].strip.len > 0:
              discard d.submit(%*{"kind":"intervene", "target":id, "text":line[12..^1].strip})
              interrupted = true
            else: echo "Ligne ignorée pendant l’exécution."
    sleep(150)

proc telemetry(d: Desk) =
  let p = d.selected
  if p.trace.len == 0: return
  let limit = p.settings["rows"].getInt
  let status = d.api("status",p.trace)
  if status{"instance"}.getStr != p.instance: stop()
  let last = status{"latestSeq"}.getBiggestInt
  var cursor = max(0'i64, last - limit)
  var counts = initOrderedTable[string,int]()
  heading("Télémétrie · " & p.id)
  for page in 0..<limit:
    let data = d.api("read",p.trace,%*{"after": cursor})
    if data{"instance"}.getStr != p.instance: stop()
    if data{"gap"}.getBool: echo "Historique partiel."
    if data["records"].len == 0: break
    for row in data["records"]:
      cursor = row["sequence"].getBiggestInt
      let kind = row{"event","kind"}.getStr("omis")
      counts[kind] = counts.getOrDefault(kind)+1
      case p.settings["view"].getStr
      of "json": echo safe($row)
      of "summary": discard
      else: echo "#", cursor, "  ", safe(kind), "  ", safe(row{"event","runId"}.getStr),
        "  ", row{"event","durationMs"}.getInt, " ms"
    if cursor >= last: break
  if counts.len == 0: echo "Aucun événement disponible."
  elif p.settings["view"].getStr == "summary":
    for kind, count in counts: echo safe(kind), "  ", count

proc conversation(d: Desk, test: bool) =
  let p = d.selected
  var prompts: seq[string]
  if test:
    echo "Plan de test · une consigne par tour, ligne vide pour démarrer."
    while prompts.len < 12:
      let line = ask("Tour " & $(prompts.len+1))
      if line.len == 0: break
      prompts.add(line)
    let total = prompts.len * p.settings["repeat"].getInt
    if total notin 1..30: stop()
    echo "Les appels peuvent être facturés et les outils autorisés peuvent agir."
    if ask($total & " tours · lancer le test ? oui/non") != "oui": return
  while true:
    let prompt = if test: prompts[0] else: ask("Run · Entrée pour revenir")
    if prompt.len == 0: return
    if not test and (prompt == "/stop" or prompt.startsWith("/intervenir ")):
      echo "Aucun tour actif. La commande n’a pas été envoyée."
      continue
    d.acquire()
    try:
      if test:
        for i in 1..p.settings["repeat"].getInt:
          for text in prompts:
            let reply = d.perform(%*{"kind":"test","text":text,"sampling":p.settings["sampling"]})
            if reply{"lastReceipt","status"}.getStr != "rsCompleted" or
                reply{"lastReceipt","reconciliationRequired"}.getBool or
                reply{"lastReceipt","cancellationRequested"}.getBool: return
      else:
        var state = d.perform(%*{"kind":"turn","text":prompt})
        while state{"interventionPending"}.getBool:
          if state{"lastReceipt","reconciliationRequired"}.getBool or
              ask("Démarrer un nouveau tour avec cette correction ? oui/non") != "oui":
            discard d.submit(%*{"kind":"discard-intervention"})
            break
          state = d.perform(%*{"kind":"continue"})
    finally: d.release()
    if p.trace.len > 0:
      try: d.telemetry()
      except CatchableError: echo "Télémétrie indisponible."
    if test: return

proc controls(d: Desk) =
  d.acquire()
  defer: d.release()
  var rows: seq[JsonNode]
  var labels: seq[string]
  for item in d.hello["capabilities"]["controls"]:
    let id = item["id"].getStr
    if id in ["model-choice","inference"]: continue
    var value: string
    var visible = true
    if d.hello.hasKey("settings"):
      const levels = ["simple","detailed","expert"]
      for row in d.hello["settings"]:
        if row["id"].getStr != id: continue
        visible = levels.find(row["level"].getStr) <= levels.find(d.hello{"level"}.getStr)
        value = " · " & row["value"].getStr
        if row{"hint"}.getStr.len > 0: value.add(" (" & row["hint"].getStr & ")")
    if not visible: continue
    rows.add(item)
    labels.add(item["description"].getStr & value)
  let index = choose("Réglage",labels)
  if index < 0: return
  let item = rows[index]
  var raw = ""
  if item["choices"].len > 0:
    labels.setLen(0)
    for choice in item["choices"]: labels.add(choice.getStr)
    let n = choose("Valeur",labels)
    if n < 0: return
    raw = labels[n]
  elif item["parameter"].getStr.len > 0:
    raw = ask("Nouvelle valeur")
    if raw.len == 0: return
  if not item{"inspection"}.getBool and ask("Appliquer ? oui/non") != "oui": return
  discard d.perform(%*{"kind":"control","control":item["id"],"text":raw})

proc addProfile(d: Desk, info: JsonNode) =
  let name = ask("Nom du profil")
  if name.len == 0: return
  var targets: seq[string]
  for item in info["destinations"]:
    targets.add(item["family"].getStr & " · " & item["origin"].getStr & " · " & item["url"].getStr)
  let index = choose("Fournisseur et destination",targets)
  if index < 0: return
  let dest = info["destinations"][index]
  let model = ask("Identifiant du modèle")
  if model.len == 0: return
  let payload = %*{"name": name, "model":model, "family":dest["family"], "origin":dest["origin"]}
  let cap = ask("Jetons de sortie · 2048 par défaut")
  let context = ask("Contexte · 8192 par défaut")
  if cap.len > 0: payload["maxTokens"] = %parseInt(cap)
  if context.len > 0: payload["contextTokens"] = %parseInt(context)
  echo if info["persistent"].getBool: "Stockage dans le coffre." else: "Session uniquement."
  echo safe(name & " · " & model & " · " & dest["url"].getStr.replace("{model}", model))
  let optional = dest["local"].getBool and dest["family"].getStr in ["openai","ollama","llamacpp","lmstudio"]
  if not optional or ask("Ajouter une clé ? oui/non") == "oui":
    let alias = ask("Nom de clé · Entrée pour reprendre le nom du profil")
    payload["keyName"] = %(if alias.len == 0: name else: alias)
    var secret = hidden()
    defer: clearSecureInput(secret)
    payload["secret"] = %secret
  defer:
    if payload.hasKey("secret"): payload.delete("secret")
  discard d.api("relay-create",d.selected.relay,payload)
  echo "Profil créé. Activation séparée dans Inférence."

proc profiles(d: Desk) =
  let endpoint = d.selected.relay
  let info = d.api("relay-info",endpoint)
  echo if info["persistent"].getBool: "Coffre de la console" else: "Session uniquement"
  for p in info["providers"]:
    var label = p["name"].getStr & " · " & p["family"].getStr & " · " & p["model"].getStr
    if p["keyName"].getStr.len > 0:
      label.add(" · " & p["keyName"].getStr & (if p["stored"].getBool: " (clé présente)" else: " (clé manquante)"))
    if info["active"] == p["name"]: label.add(" · actif")
    echo safe(label)
  let action = ask("[A] Ajouter  [C] Clé  [D] Désactiver  [F] Activer un relais fixe").toLowerAscii()
  if action == "a": d.addProfile(info)
  elif action == "d": discard d.api("relay-stop",endpoint)
  elif action in ["c","f"]:
    var names: seq[string]
    for p in info["providers"]: names.add(p["name"].getStr)
    let n = choose("Profil",names)
    if n < 0: return
    let dest = info["providers"][n]["destination"].getStr
    if ask("Confirmer " & dest & " ? oui/non") != "oui": return
    if action == "f":
      discard d.api("relay-enable",endpoint,%*{"name":names[n]})
      echo "Relais activé."
    else:
      var secret = hidden()
      defer: clearSecureInput(secret)
      discard d.api("relay-store",endpoint,%*{"name":names[n],"secret":secret})
      echo "Clé enregistrée."

proc inference(d: Desk, relay: bool) =
  let p = d.selected
  d.acquire()
  defer: d.release()
  let inv = d.hello{"inventory"}
  if inv == nil or not d.hello.hasKey("settings"): stop()
  var labels, names, controls: seq[string]
  for row in d.hello["settings"]:
    case row["id"].getStr
    of "model-choice":
      for entry in inv["choices"]:
        labels.add("Agent · " & entry["provider"].getStr & " · " & entry["model"].getStr)
        names.add(entry["name"].getStr)
        controls.add("model-choice")
    of "inference":
      if inv{"profile"}.getStr.len > 0:
        labels.add("Agent · retour au modèle précédent")
        names.add("agent")
        controls.add("inference")
      if relay:
        let info = d.api("relay-info",p.relay)
        for profile in info["providers"]:
          let name = profile["name"].getStr
          if inv{"profiles"} != nil and inv["profiles"].len > 0 and %name notin inv["profiles"]: continue
          if profile["keyName"].getStr.len > 0 and not profile["stored"].getBool: continue
          labels.add("Console · " & name & " · " & profile["family"].getStr & " · " &
            profile["model"].getStr & " · " & profile["destination"].getStr)
          names.add("console/" & name)
          controls.add("inference")
    else: discard
  if names.len == 0:
    echo "Sélection indisponible ou verrouillée."
    return
  let n = choose("Inférence",labels)
  if n < 0: return
  let delegated = controls[n] == "inference" and names[n].startsWith("console/")
  if delegated:
    if ask("Envoyer le contexte à ce fournisseur au prochain tour ? oui/non") != "oui": return
    discard d.api("relay-prepare",p.relay,%*{"name":names[n][8..^1]})
  let state = d.perform(%*{"kind":"control","control":controls[n],"text":names[n]})
  if state{"lastReceipt","status"}.getStr != "returned": return
  if delegated:
    if state{"inventory","profile"}.getStr != names[n][8..^1]: stop()
    discard d.api("relay-enable",p.relay,%*{"name":names[n][8..^1]})
  elif inv{"profile"}.getStr.len > 0 and relay and state{"inventory","profile"}.getStr == "":
    discard d.api("relay-stop",p.relay)

proc network(d: Desk) =
  let p = d.selected
  var choices: seq[string]
  for route in p.routes: choices.add(route["kind"].getStr & " · " & route["transport"].getStr & " · " & route["id"].getStr)
  let index = choose("Liaison",choices)
  if index < 0: return
  let endpoint = p.routes[index]["id"].getStr
  let net = d.api("network",endpoint)
  var modes, addresses: seq[string]
  for item in net["directions"]: modes.add(item.getStr)
  for item in net["addresses"]: addresses.add(item.getStr)
  echo safe("Connexion · " & net["direction"].getStr & " · " & net["address"].getStr)
  if ask("Modifier cette liaison ? oui/non") == "oui":
    let mode = choose("Initiateur",modes)
    if mode < 0: return
    let address = choose("Adresse",addresses)
    if address < 0: return
    discard d.api("configure",endpoint,%*{"direction":modes[mode],"address":addresses[address]})
  if p.routes[index]["kind"].getStr == "control": p.control = endpoint
  else: p.trace = endpoint

const SamplingFields = [("temperature","Température"),("topP","Top P"),("maxTokens","Jetons de sortie"),
                       ("timeoutMs","Délai en ms"),("maxRetries","Réessais")]

proc showPreferences(p: Panel, calibration: bool) =
  if p.trace.len > 0:
    let view = case p.settings["view"].getStr
      of "summary": "Par type"
      of "json": "JSON détaillé"
      else: "Chronologie"
    echo view, " · ", p.settings["rows"].getInt, " événements récents"
  if calibration:
    echo "Répétitions du plan · ", p.settings["repeat"].getInt
    for (field, label) in SamplingFields:
      let value = p.settings{"sampling",field}
      echo "  ", label, " · ", (if value == nil: "défaut du modèle" else: safe($value))

proc preferences(d: Desk, calibration: bool) =
  let p = d.selected
  let endpoint = if p.control.len > 0: p.control else: p.trace
  heading("Réglages propres au TUI")
  p.showPreferences(calibration)
  let choice = ask("[M] Modifier  [S] Sauvegarder  [R] Restaurer").toLowerAscii()
  if choice == "s":
    discard d.api("preferences-save",endpoint,%*{"frontend":"tui","values":p.settings})
    echo "Réglages TUI enregistrés."
  elif choice == "r":
    let saved = d.api("preferences-load",endpoint,%*{"frontend":"tui"})
    if saved["saved"].getBool:
      for k, v in saved["values"]: p.settings[k] = v
      echo "Réglages TUI restaurés."
      p.showPreferences(calibration)
    else: echo "Aucun réglage TUI enregistré."
  elif choice == "m":
    let changed = p.settings.copy()
    if p.trace.len > 0:
      let view = choose("Affichage",@["Chronologie","Par type","JSON détaillé"])
      if view >= 0: changed["view"] = %(["timeline","summary","json"][view])
      let count = ask("Événements récents · 1 à 100")
      if count.len > 0:
        let n = parseInt(count)
        if n notin 1..100: stop()
        changed["rows"] = %n
    if calibration:
      let count = ask("Répétitions du plan · 1 à 10")
      if count.len > 0:
        let n = parseInt(count)
        if n notin 1..10: stop()
        changed["repeat"] = %n
      for (key, label) in SamplingFields:
        let input = ask(label & " · vide pour le défaut du modèle")
        if input.len == 0:
          if changed["sampling"].hasKey(key): changed["sampling"].delete(key)
        elif key in ["temperature","topP"]:
          let number = parseFloat(input)
          if not (number >= 0 and number <= 2) or (key == "topP" and (number == 0 or number > 1)): stop()
          changed["sampling"][key] = %number
        else:
          let number = parseInt(input)
          let upper = case key
            of "timeoutMs": 600000
            of "maxRetries": 100
            else: high(int32).int
          if number > upper or number < 0 or (number == 0 and key != "maxRetries"): stop()
          changed["sampling"][key] = %number
    p.settings = changed
    echo "Modifications en mémoire. Utilisez P puis S pour conserver ces réglages."

proc details(info: JsonNode) =
  heading("Fiche de l’agent")
  for (key,label) in [("role","Rôle"),("location","Emplacement"),("session","Session"),("profile","Liaison")]:
    if info{key}.getStr.len > 0: echo label, " · ", safe(info[key].getStr)
  if info{"inventory"} == nil:
    echo "Inventaire non communiqué par l’hôte."
    return
  let inventory = info["inventory"]
  for (key,label) in [("models","Modèles"),("tools","Outils"),("skills","Skills"),("modules","Modules")]:
    var items: seq[string]
    if inventory{key} != nil:
      for item in inventory[key]: items.add(item.getStr)
    echo label, " · ", (if items.len > 0: safe(items.join(", ")) else: "—")
  echo "Étapes maximum · ", inventory{"steps"}.getInt
  echo "Trace · ", safe(inventory{"recording"}.getStr)
  if info{"options"} != nil:
    for option in info["options"]:
      echo safe(option{"description"}.getStr & " · " & option{"value"}.getStr)

proc home(d: Desk) =
  let p = d.selected
  let control = p.control.len > 0
  let endpoint = if control: p.control else: p.trace
  var info: JsonNode
  try: info = d.api("status",endpoint)
  except CatchableError:
    echo "Agent indisponible · ", safe(p.id)
    case ask("[F] Flotte  [L] Liaisons  [Q] Quitter  Entrée pour réessayer").toLowerAscii()
    of "f": d.fleet()
    of "l": d.network()
    of "q": raise newException(EOFError, "Quit")
    else: discard
    return
  if p.instance.len > 0 and p.instance != info{"instance"}.getStr:
    d.selected = nil
    echo "Agent redémarré. Sélectionnez-le à nouveau."
    return
  p.instance = info{"instance"}.getStr
  let relay = control and d.api("network",p.relay){"relay"}.getBool
  heading(p.id & "  /  " & info{"name"}.getStr & "  ·  " & info{"location"}.getStr)
  let inv = info{"inventory"}
  if inv != nil:
    echo safe(inv{"provider"}.getStr & " · " & inv{"model"}.getStr & "  " & inv{"profile"}.getStr &
      "   /   Mémoire " & inv{"memory"}.getStr & "  ·  " & $inv{"messages"}.getInt & " messages")
  let canSave = p.trace.len > 0 or info{"calibration"}.getBool
  var line = "[F] Flotte  [A] Fiche  [L] Liaisons  [Q] Quitter"
  if canSave: line.add("  [P] Préférences")
  if control:
    line.add("\n[I] Inférence  [G] Réglages")
    if info{"turn"}.getBool: line.add("  [R] Run")
    if info{"calibration"}.getBool: line.add("  [T] Tests")
    if relay: line.add("  [+] Profils")
  if p.trace.len > 0: line.add("  [V] Télémétrie")
  line.add("  [D] Thème")
  echo style(inkGold,line)
  case ask("Console").toLowerAscii()
  of "d": pickTheme()
  of "q": raise newException(EOFError, "Quit")
  of "f": d.fleet()
  of "a": details(info)
  of "l": d.network()
  of "p":
    if canSave: d.preferences(info{"calibration"}.getBool)
  of "+":
    if relay: d.profiles()
  of "r":
    if info{"turn"}.getBool: d.conversation(false)
  of "t":
    if info{"calibration"}.getBool: d.conversation(true)
  of "i":
    if control: d.inference(relay)
  of "g":
    if control: d.controls()
  of "v": d.telemetry()
  else: discard

proc runRemoteTerminal*(login: TerminalLogin) {.thread.} =
  appearance = visualTheme()
  var d = Desk(login:login)
  defer: clearSecureInput(d.login.token)
  try:
    if not stdin.isatty or not stdout.isatty: stop()
    const base = "http://127.0.0.1:"
    if not login.url.startsWith(base): stop()
    let port = login.url[base.len..^1]
    if port.len notin 1..5 or not port.allCharsInSet(Digits) or parseInt(port) notin 1..65535: stop()
    if login.token.len == 0:
      echo "Jeton temporaire de la console"
      d.login.token = hidden()
    if d.login.token.len != 64 or not d.login.token.allCharsInSet(HexDigits): stop()
    d.loadFleet()
    while true:
      try:
        if d.selected == nil:
          d.fleet()
          if d.selected == nil: return
        d.home()
      except EOFError: break
      except CatchableError:
        d.release()
        echo "Opération indisponible. Vérifiez la liaison, les droits et le dernier reçu. Aucun renvoi automatique."
  except EOFError: discard
  except CatchableError: echo "Connexion refusée. Vérifiez le terminal, l’adresse locale et le jeton."
  finally: d.release()
