"use strict";
function makePanel(host, agent, tab) {
  const $ = id => host.shadowRoot.getElementById(id);
  const show = (id, yes) => { $(id).hidden = !yes; };
  const text = (id, value) => { $(id).textContent = value; };
  const notice = message => text("panelNotice",message);
  const primary = online(agent)[0]?.info;
  const instance = primary?.instance;
  const routes = {control:available(agent,"control")[0], trace:available(agent,"trace")[0]};
  let hello = null, after = 0, nextRequest = 0, active = 0, pending = false, approval = null;
  let working = false, timer, heartbeat, closed = false, signature = "", latest = null;
  let lastReceipt = 0, mode = "agent", previousMode = "agent", traceStart = 0;
  let switching = null;
  let sampling = null, inventory = routes.control?.info?.inventory;
  const privacyNames = {anonymous:"Anonyme",summary:"Résumé",actions:"Actions",detailed:"Détaillé"};
  const monitor = makeMonitor($, () => routes.trace, instance, primary.session);
  const tester = makeTester($, {
    send:(prompt,values) => command("test",{text:prompt,sampling:values}),
    stop:() => { if (active && hello?.capabilities.cancel) command("cancel",{target:active}); },
    state:() => ({agent:agent.id,session:hello?.session,settings:latest?.settings,
      model:inventory?.model,recording:inventory?.recording}),
    ui:sync
  });

  function renderInventory() {
    const info = routes.control?.info ?? routes.trace?.info ?? primary;
    text("identity",[info.name, info.role, info.location].filter(Boolean).join("   /   "));
    text("agentName",agent.label);
    text("session",hello?.session ?? info.session);
    text("agentBadge",hello ? "Contrôle actif" : "Consultation");
    const rows = inventory ? [
      ["Modèle actif", [inventory.provider, inventory.model].filter(Boolean).join(" · ") || "Hors ligne"],
      ["Modèles proposés",inventory.models.length ? inventory.models : [inventory.model || "Aucun"]],
      ["Mémoire",[inventory.memory,inventory.vector ? "Vectorielle" : "",inventory.messages + " messages",inventory.recent ? inventory.recent + " tours récents" : ""].filter(Boolean)],
      ["Outils", inventory.tools], ["Utilitaires",inventory.modules], ["Skills",inventory.skills],
      ["Étapes maximum", inventory.steps]
    ] : [["Accès","Informations limitées par les droits de cet agent."]];
    $("inventory").replaceChildren();
    for (const [label, value] of rows) {
      const field = element("dd");
      if (Array.isArray(value)) {
        for (const entry of value) field.append(element("span",entry,"chip"));
        if (!value.length) field.textContent = "Aucun";
      } else field.textContent = value;
      $("inventory").append(element("dt",label),field);
    }
    text("runModel",[inventory?.profile,inventory?.model].filter(Boolean).join(" · ") || "Session");
    text("privacyInfo","Niveau actuel · " + (privacyNames[inventory?.recording] || "Défini par l’hôte"));
  }

  function renderLinks() {
    $("links").replaceChildren();
    for (const kind of ["control","trace"]) {
      const choices = agent.routes.filter(r => r.kind === kind);
      if (!choices.length) continue;
      const title = kind === "control" ? "Contrôle" : "Télémétrie";
      const field = element("label",title);
      const select = element("select");
      select.id = "route-" + kind;
      for (const r of choices) {
        const name = r.info?.profile || protocol(r);
        const label = name.includes(protocol(r)) ? name : name + " · " + protocol(r);
        const item = option(select,r.id,label + " · " + protection(r));
        item.disabled = !r.info || r.info.instance !== instance;
      }
      select.value = routes[kind]?.id ?? "";
      select.onchange = () => {
        const choice = choices.find(r => r.id === select.value);
        select.value = routes[kind]?.id ?? "";
        if (!choice || choice.info?.instance !== instance || locked()) return;
        if (!confirm("Utiliser " + protocol(choice) + " · " + protection(choice) + " pour " + title.toLowerCase() +
          " ? Le changement de liaison de contrôle libère la session de pilotage.")) return;
        exclusive(async () => {
          const status = await api("status",choice.id);
          if (status.instance !== instance) throw new Error();
          if (kind === "control") await release();
          routes[kind] = choice;
          if (kind === "trace") monitor.switchRoute();
          renderLinks();
          renderInventory();
          notice("Liaison sélectionnée · " + protocol(choice) + " · " + protection(choice));
        });
      };
      field.append(select);
      $("links").append(field);
    }
    $("editNetwork").disabled = !!hello;
    text("routeHint",agent.routes.some(r => r.info?.instance !== instance) ?
      "Une liaison est indisponible ou l’agent a redémarré. Vérifiez la flotte avant de rouvrir sa fiche." :
      "Seuls les profils préconfigurés par l’hôte sont disponibles. Les clés restent hors du navigateur.");
  }

  function locked() { return working || !!active || pending || tester.running; }
  function sync() {
    const c = hello?.capabilities ?? {}, readonly = locked(), connected = !!hello;
    const canControl = !!routes.control, canTest = c.calibration ?? routes.control?.info?.calibration;
    show("controlTab",canControl);
    show("testTab",!!canTest);
    show("openTelemetry",!!routes.trace);
    show("acquire",canControl && !connected);
    show("release",connected);
    $("acquire").disabled = working;
    $("savePreferences").disabled = $("loadPreferences").disabled = readonly;
    show("preferences",!!routes.trace || !!canTest);
    $("editNetwork").disabled = connected || readonly;
    $("release").disabled = readonly;
    $("testTab").disabled = readonly && mode !== "tests";
    $("overviewBtn").disabled = working || tester.running;
    $("controlTab").disabled = working || tester.running;
    for (const select of $("links").querySelectorAll("select"))
      select.disabled = readonly || !Array.from(select.options).some(o => !o.disabled && !o.selected);
    for (const id of ["setPrivacy","privacy","backup","invoke"]) $(id).disabled = readonly || !connected;
    for (const input of host.shadowRoot.querySelectorAll("#settings input,#settings select,#settings button,#files button,#shortcuts button"))
      input.disabled = readonly || !connected;
    if (inventory?.recording === "anonymous") $("backup").disabled = true;
    $("turn").disabled = readonly || !c.turn;
    $("intervene").disabled = working || !active || pending || !!approval;
    $("cancel").disabled = working || !active;
    $("continue").disabled = $("discard").disabled = working || !!active;
    $("approve").disabled = $("deny").disabled = working || !approval;
    show("approval", !!approval);
    show("turn",c.turn && !pending);
    show("turnBox",!!(c.turn || c.cancel || c.intervention));
    show("intervene",c.intervention && !!active);
    show("cancel",c.cancel && !!active);
    show("continue",pending);
    show("discard",pending);
    show("noActions",hello && !c.turn && !c.controls.length);
    text("runState",active ? "Demande " + active + " en cours" : pending ? "Intervention en attente" :
      connected ? "Contrôle actif" : "Consultation");
    inference(hello && latest,readonly,mode !== "telemetry");
    tester.sync(readonly || !canTest || !connected,inventory?.recording === "anonymous");
    updateNav();
  }

  function display(next) {
    if (mode !== "telemetry") previousMode = mode;
    const split = next === "run" || next === "tests";
    if (split && mode !== next && mode !== "telemetry") traceStart = monitor.cursor;
    mode = next;
    if (mode !== "agent") relay.clear();
    if (mode === "agent" && hello) relay.refresh();
    show("agent",mode === "agent");
    show("control",split);
    show("tests",mode === "tests");
    show("run",mode === "run");
    show("commands",mode === "run" && !!$("command").children.length);
    show("telemetry",!!routes.trace && (split || mode === "telemetry"));
    $("desk").classList.toggle("split",split && !!routes.trace);
    for (const [id,value] of [["overviewBtn","agent"],["controlTab","run"],["testTab","tests"],["openTelemetry","telemetry"]])
      $(id).classList.toggle("primary",mode === value);
    $(mode === "tests" ? "testSettings" : "runSettings").append($("settingsBox"));
    if (split && routes.trace) monitor.focus(traceStart);
    if (mode === "telemetry") monitor.full();
    renderSettings(latest, true);
    sync();
  }
  async function connect() {
    if (hello) return;
    if (!routes.control) throw new Error();
    const status = await api("status",routes.control.id);
    if (status.instance !== instance || closed) throw new Error();
    if (status.occupied && !confirm("Un autre terminal ou onglet contrôle cet agent. Reprendre le contrôle peut interrompre son tour. Continuer ?")) return;
    hello = await api("connect",routes.control.id);
    if (hello.instance !== instance || closed) { await release(); throw new Error(); }
    after = hello.latestSeq;
    nextRequest = hello.nextRequest;
    active = hello.activeRequest;
    latest = hello;
    signature = "";
    displayReceipt(hello.lastReceipt);
    renderSettings(hello,true);
  }
  async function release() {
    clearTimeout(timer);
    const connection = hello?.connection;
    switching = hello = latest = approval = null;
    active = 0;
    pending = false;
    signature = "";
    if (connection) await api("disconnect",routes.control.id,{connection});
  }
  function open(next) {
    if (next === "telemetry") { if (routes.trace) display(next); return; }
    if (next === "agent") { if (!tester.running) display(next); return; }
    if (hello) { display(next); return; }
    exclusive(async () => {
      await connect();
      if (!hello) return;
      if (next === "tests" && !hello.capabilities.calibration) return;
      display(next);
    });
  }

  async function exclusive(fn, background = false) {
    if (!background && heartbeat) await heartbeat;
    if (closed || working || !token) return;
    working = true;
    clearTimeout(timer);
    if (!background) sync();
    try { await fn(); }
    catch {
      tester.end("Connexion interrompue. Vérifiez le dernier reçu.");
      switching = hello = approval = latest = null;
      active = 0;
      pending = false;
      notice("Contrôle indisponible. Aucune commande renvoyée. Vérifiez le dernier reçu et la liaison.");
      if (mode !== "telemetry") display("agent");
      else previousMode = "agent";
    } finally {
      working = false;
      if (!closed) {
        sync();
        if (hello) timer = setTimeout(poll, tester.running ? 260 : 650);
      }
    }
  }

  function poll() {
    heartbeat = exclusive(async () => {
      const data = await api("poll",routes.control.id,{connection:hello.connection,after});
      if (closed) return;
      for (const ev of data.events) {
        after = ev.seq;
        if (ev.kind === "text" && !tester.running) text("response",($("response").textContent + ev.data.text).slice(-65536));
        $("controlEvents").prepend(element("li",ev.seq + " · " + ev.kind + " · " + ev.request));
        if ($("controlEvents").children.length > 100) $("controlEvents").lastChild.remove();
      }
      active = data.activeRequest;
      pending = data.interventionPending;
      approval = data.pendingApproval;
      text("approvalInfo",approval ? JSON.stringify(approval,null,2) : "");
      if (approval && tester.running) {
        tester.end("Autorisation requise. Série arrêtée, demande refusée.");
        await submit("approval",{...approval,approved:false});
      }
      if (data.inventory || data.settings) {
        latest = data;
        renderSettings(data);
      }
      displayReceipt(data.lastReceipt);
      if (switching && !active && data.lastReceipt?.request === switching.request) {
        const {target} = switching;
        switching = null;
        if (data.lastReceipt.status === "returned" && data.inventory && (data.inventory.profile || "") === target) {
          if (!await relay.commit(target))
            notice("Modèle changé sur l’agent. Vérifiez le relais dans la fiche avant le prochain tour.");
        } else notice("Changement refusé. Vérifiez le modèle actif et les contraintes de contexte.");
      }
      if (data.gap) notice("Événements de contrôle manquants. Vérifiez le dernier reçu.");
    },true).finally(() => { heartbeat = null; });
  }

  async function submit(kind,extra) {
    if (!hello || closed) return;
    const frame = {version:1,session:hello.session,connection:hello.connection,request:nextRequest,kind,...extra};
    const ack = await api("submit",routes.control.id,{connection:hello.connection,frame});
    if (["request_sequence","stale_connection_or_session"].includes(ack.code)) throw new Error();
    nextRequest++;
    if (ack.kind !== "ack") {
      notice("Demande refusée · " + ack.code);
      if (kind === "test") tester.end("Demande refusée · " + ack.code);
      return;
    }
    if (["turn","test","control","continue"].includes(kind)) {
      active = frame.request;
      if (kind === "test") tester.accepted(frame.request);
      text("response","");
      notice("Demande reçue, en attente du résultat…");
    }
    if (kind === "turn" || kind === "intervene") {
      historyLine("Vous",frame.text);
      $("instruction").value = "";
    }
    if (kind === "control") signature = "";
    if (kind === "approval") approval = null;
  }
  function command(kind,extra={}) {
    return exclusive(() => submit(kind,extra));
  }
  function historyLine(title,content) {
    const item = element("li");
    item.append(element("strong",title),element("pre",content));
    $("conversation").append(item);
    if ($("conversation").children.length > 40) $("conversation").firstChild.remove();
    $("conversation").scrollTop = $("conversation").scrollHeight;
  }
  function displayReceipt(receipt) {
    if (!receipt || receipt.request === lastReceipt) return;
    lastReceipt = receipt.request;
    text("receipt",JSON.stringify(receipt,null,2));
    if (receipt.sampling) tester.receipt(receipt);
    else historyLine(receipt.control ? "/" + receipt.control : "Agent",receipt.text ?? receipt.status);
    if (receipt.control === "backup-now") text("backupStatus",receipt.text ?? receipt.status);
    text("response","");
    if (receipt.reconciliationRequired) notice("Une action reste à vérifier côté hôte.");
    else if (receipt.status === "exception") notice("La demande a échoué. Vérifiez les limites et les droits de l’agent.");
    else notice(receipt.cancellationRequested ? "Interruption demandée. Vérifiez le résultat dans le reçu." : "");
  }

  function configureOptions(entries) {
    const privacy = entries.find(e => e.id === "recording");
    show("privacyBox",!!privacy);
    if (privacy) {
      $("privacy").replaceChildren();
      for (const choice of privacy.choices) option($("privacy"),choice,privacyNames[choice]);
      $("privacy").value = inventory?.recording || "detailed";
    }
    const folders = entries.filter(e => e.id.endsWith("-folder"));
    show("filesBox",!!folders.length);
    $("files").replaceChildren();
    for (const entry of folders) {
      const row = element("div","","folder");
      const title = element("div");
      title.append(element("small",entry.description),element("div",entry.value || "Non sélectionné"));
      row.append(title,button("Parcourir…",() => {
        text("pickerTitle",entry.description);
        text("pickerInfo",agent.label + " / Dossiers autorisés");
        $("folders").replaceChildren();
        for (const name of entry.choices) {
          $("folders").append(button("▱   " + name, () => {
            $("picker").close();
            command("control",{control:entry.id,text:name});
          }));
        }
        $("picker").showModal();
      }));
      $("files").append(row);
    }
    show("backup",folders.some(e => e.id === "backup-folder" && e.value));
  }

  function renderSettings(data,force=false) {
    if (!hello || !data) return;
    const rows = data.settings ?? [], controls = hello.capabilities.controls;
    const key = JSON.stringify([mode,rows,data.inventory,data.sampling]);
    if (!force && signature === key) return;
    signature = key;
    inventory = data.inventory ?? inventory;
    renderInventory();
    if (JSON.stringify(sampling) !== JSON.stringify(data.sampling)) {
      sampling = data.sampling;
      tester.configure(sampling);
    }
    const levels = {simple:0,detailed:1,expert:2};
    const names = {simple:"Simple",detailed:"Détaillé",expert:"Expert",true:"Actif",false:"En pause",
      direct:"Réponse directe",react:"Avec outils",plan:"Planifier"};
    $("settings").replaceChildren();
    const options = [];
    for (const row of rows) {
      const entry = controls.find(e => e.id === row.id);
      if (!entry || ["inference","model-choice"].includes(row.id)) continue;
      if (row.id === "recording" || row.id.endsWith("-folder")) {
        options.push({...entry,value:row.value});
        continue;
      }
      if (mode !== "tests" && levels[row.level] > levels[data.level]) continue;
      const field = element("div");
      const label = element("label",entry.description + (row.hint ? " · " + row.hint : ""));
      const input = element(entry.choices.length ? "select" : "input");
      input.id = "value-" + row.id;
      label.htmlFor = input.id;
      if (!entry.choices.length && entry.parameter === "int") {
        input.type = "number";
        const range = /^(\d+)\.\.(\d+)$/.exec(row.hint);
        if (range) {input.min = range[1]; input.max = range[2];}
      }
      for (const choice of entry.choices) option(input,choice,Object.hasOwn(names,choice) ? names[choice] : choice);
      input.value = row.value;
      input.required = true;
      field.append(label,input,button("Appliquer",() => {
        if (input.reportValidity() && input.value !== row.value)
          command("control",{control:entry.id,text:input.value});
      }));
      $("settings").append(field);
    }
    configureOptions(options);
    show("settingsBox",!!$("settings").children.length);
    $("command").replaceChildren();
    $("shortcuts").replaceChildren();
    for (const entry of controls) {
      if (rows.some(row => row.id === entry.id) || ["backup-now","inference","model-choice"].includes(entry.id)) continue;
      option($("command"),entry.id,entry.description);
      if (["settings","activity"].includes(entry.id)) $("shortcuts").append(
        button(entry.id === "settings" ? "État de l’agent" : "Activité récente",() => command("control",{control:entry.id,text:""})));
    }
    show("commands",mode === "run" && !!$("command").children.length);
    refreshArgument();
  }

  function refreshArgument() {
    const entry = hello?.capabilities.controls.find(c => c.id === $("command").value);
    $("argument").value = "";
    show("argument",!!entry?.parameter);
    $("argument").placeholder = entry?.parameter ?? "";
    text("commandHelp",entry ? "/" + entry.id + "  " + entry.choices.join(" · ") : "");
  }

  // Persist only explicit, bounded preferences. A restore never starts a test.
  async function preferences(save) {
    if (locked()) return;
    const desktop = document.documentElement.dataset.desktop === "true";
    const frontend = desktop ? "desktop" : "gui", label = desktop ? "du bureau" : "Web";
    const payload = {frontend}, endpoint = routes.control || routes.trace;
    const numbers = [...$("sampling").querySelectorAll('input[type="number"]')];
    if (save) {
      payload.values = {view:$("view").value};
      if (sampling) {
        const sample = {};
        for (const input of numbers) {
          if (!input.checkValidity()) {text("preferenceStatus","Vérifiez les valeurs dans Tests."); return;}
          if (input.value !== "") sample[input.dataset.key] = input.valueAsNumber;
        }
        Object.assign(payload.values,{sampling:sample,repeat:$("repeat").valueAsNumber,onMismatch:$("onMismatch").value});
      }
    }
    try {
      if (save && !sampling && routes.control?.info?.calibration) {
        const previous = await api("preferences-load",endpoint.id,{frontend});
        if (closed || locked()) return;
        payload.values = {...previous.values,...payload.values};
      }
      const result = await api(save ? "preferences-save" : "preferences-load",endpoint.id,payload);
      if (closed) return;
      if (save) { text("preferenceStatus","Réglages " + label + " enregistrés."); return; }
      if (!result.saved) { text("preferenceStatus","Aucun réglage " + label + " enregistré pour cet agent."); return; }
      const v = result.values;
      if (v.view) { $("view").value = v.view; $("view").onchange(); }
      if (v.sampling && !sampling) {text("preferenceStatus","Affichage restauré. Ouvrez Tests puis restaurez les paramètres.");return;}
      if (v.sampling) {
        if (tester.running || numbers.some(input => {
          const value = v.sampling[input.dataset.key];
          return value != null && (value < Number(input.min) || value > Number(input.max));
        })) {text("preferenceStatus","Paramètres de test incompatibles avec le modèle actif.");return;}
        for (const input of numbers) input.value = v.sampling[input.dataset.key] ?? "";
        $("repeat").value = v.repeat ?? 1;
        $("onMismatch").value = v.onMismatch ?? "continue";
        $("repeat").oninput();
      }
      text("preferenceStatus","Réglages " + label + " restaurés.");
    } catch {text("preferenceStatus","Préférences indisponibles. Vérifiez les valeurs et le dossier de configuration.");}
  }
  $("savePreferences").onclick = () => preferences(true);
  $("loadPreferences").onclick = () => preferences(false);
  $("editNetwork").onclick = () => editNetwork(agent);
  const relay = makeRelay($,agent,() => locked(),sync);
  const inference = makeInference($,relay,item => exclusive(async () => {
    if (!hello || active || pending || tester.running) return;
    const target = item.source === "console" ? item.name : "";
    if (target && !await relay.prepare(target)) {
      notice("Profil indisponible. Vérifiez la clé dans la fiche.");
      return;
    }
    const text = item.control === "model-choice" ? item.name : target ? "console/" + target : "agent";
    const request = nextRequest;
    await submit("control",{control:item.control,text});
    if (active === request && item.source !== "fixed" && (target || inventory?.profile)) switching = {request,target};
  }));
  $("acquire").onclick = () => exclusive(connect);
  $("release").onclick = () => exclusive(async () => {await release(); display("agent"); renderInventory();});
  $("overviewBtn").onclick = () => open("agent");
  $("controlTab").onclick = () => open("run");
  $("testTab").onclick = () => open("tests");
  $("openTelemetry").onclick = () => open("telemetry");
  $("setPrivacy").onclick = () => command("control",{control:"recording",text:$("privacy").value});
  $("backup").onclick = () => command("control",{control:"backup-now",text:""});
  $("closePicker").onclick = () => $("picker").close();
  $("turn").onclick = () => command("turn",{text:$("instruction").value});
  $("instruction").onkeydown = event => {
    if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) $("turn").click();
  };
  $("intervene").onclick = () => command("intervene",{target:active,text:$("instruction").value});
  $("cancel").onclick = () => command("cancel",{target:active});
  $("continue").onclick = () => command("continue");
  $("discard").onclick = () => command("discard-intervention");
  $("command").onchange = refreshArgument;
  $("invoke").onclick = () => command("control",{control:$("command").value,text:$("argument").value});
  $("approve").onclick = () => command("approval",{...approval,approved:true});
  $("deny").onclick = () => command("approval",{...approval,approved:false});

  renderInventory();
  renderLinks();
  configureOptions(routes.control?.info?.options ?? []);
  display("agent");
  return {agent,host,tab,open,clearSecrets:relay.clear,get mode(){return mode;},get busy(){return !!active || tester.running || pending;},
    get hasTrace(){return !!routes.trace;},
    back(){display(previousMode);},
    updated() {
      if (closed) return;
      for (const kind of ["control","trace"]) {
        if (routes[kind]) continue;
        const restored = available(agent,kind).find(r=>r.info.instance === instance);
        if (!restored) continue;
        routes[kind] = restored;
        if (kind === "trace" && ["run","tests"].includes(mode)) display(mode);
      }
      if (!hello && routes.control?.info?.instance === instance) {
        inventory = routes.control.info.inventory;
        renderInventory();
        configureOptions(routes.control.info.options ?? []);
      }
      if (!host.shadowRoot.activeElement?.id.startsWith("route-")) renderLinks();
      sync();
    },
    get connected(){return !!hello || working;},
    async close() {
      closed = true;
      relay.close();
      clearTimeout(timer);
      tester.end("Onglet fermé");
      monitor.close();
      try { await release(); } catch { /* the operator lease also expires */ }
    },
    detach() {
      if (hello) fetch("/api",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer " + token},
        body:JSON.stringify({action:"disconnect",endpoint:routes.control.id,payload:{connection:hello.connection}}),
        keepalive:true,credentials:"omit"}).catch(() => {});
    }};
}
