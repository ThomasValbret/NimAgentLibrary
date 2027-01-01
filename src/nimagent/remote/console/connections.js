"use strict";
// Console-local operations. Only the authenticated bridge can change its own routes.
async function editNetwork(agent) {
  const box = byId("networkDialog"), rows = byId("networkRows"), status = byId("networkStatus");
  const current = panels.get(agent.id);
  byId("networkTitle").textContent = "Connexions · " + agent.label;
  rows.replaceChildren();
  status.textContent = "";
  box.showModal();
  if (current?.busy || current?.connected) {
    status.textContent = "Terminez l’activité et libérez le contrôle depuis la fiche avant de modifier les liaisons.";
    return;
  }
  for (const route of agent.routes) {
    const row = element("section");
    rows.append(row);
    try {
      const net = await api("network",route.id);
      if (!row.isConnected || !box.open) return;
      row.append(element("strong",(route.kind === "control" ? "Contrôle" : "Télémétrie") + " · " + net.profile));
      const direction = element("select"), address = element("select");
      const modeLabel = element("label","Sens de la connexion"), targetLabel = element("label");
      modeLabel.append(direction);
      for (const mode of net.directions) option(direction,mode,mode === "agent" ? "Agent → console" : "Console → agent");
      for (const value of net.addresses) option(address,value,value);
      direction.value = net.direction;
      address.value = net.address;
      direction.disabled = net.directions.length < 2;
      address.disabled = net.addresses.length < 2;
      const save = button("Appliquer",async () => {
        if (current?.busy || current?.connected || !confirm("Appliquer ce choix sur le poste opérateur et fermer la fiche de cet agent ?")) return;
        save.disabled = true;
        try {
          await api("configure",route.id,{direction:direction.value,address:address.value});
          if (current) await closePanel(agent.id);
          route.info = null;
          drawFleet();
          box.close();
          refreshFleet();
        } catch {status.textContent = "Adresse indisponible ou liaison occupée. Vérifiez le port et les profils de la flotte.";}
        finally {save.disabled = false;}
      });
      function update() {
        targetLabel.textContent = direction.value === "agent" ? "Écoute sur la console" : "Agent à joindre";
        targetLabel.append(address);
        save.disabled = direction.value === net.direction && address.value === net.address;
      }
      direction.onchange = address.onchange = update;
      update();
      row.append(modeLabel,targetLabel,save);
      if (address.disabled) row.append(element("p","Pour proposer d’autres adresses, ajoutez-les au fichier de flotte."));
    } catch {row.append(element("p","Profil indisponible."));}
  }
}
byId("closeNetwork").onclick = () => byId("networkDialog").close();

function makeRelay($,agent,locked,updated) {
  const route = agent.routes.find(r => r.kind === "control" && r.info?.relay);
  const clear = () => { $("relayKey").value = $("profileSecret").value = ""; };
  let info, closed = false, sending = false;
  function show() {
    const p = info.providers.find(item => item.name === $("relayProfile").value);
    const active = !!info.active;
    $("newProfile").disabled = sending || info.providers.length >= info.limit;
    $("refreshProfiles").hidden = !$("profileForm").hidden;
    $("refreshProfiles").disabled = sending;
    $("createProfile").disabled = sending;
    $("existingProfiles").hidden = !p || !$("profileForm").hidden;
    if (!p) return;
    $("relayState").textContent = active ? "Actif · " + info.active : "Désactivé";
    $("relayState").className = "badge " + (active ? "ok" : "muted");
    $("relayProfile").disabled = active || sending;
    $("relayTarget").textContent = p.family + " · " + p.model + " · " + p.destination;
    $("keyLabel").textContent = (p.stored ? "Remplacer la clé " : "Nouvelle clé ") + p.keyName;
    $("enroll").hidden = !p.keyName || active;
    $("storeKey").disabled = sending;
    $("enableRelay").hidden = active;
    $("enableRelay").disabled = sending || (!!p.keyName && !p.stored);
    $("stopRelay").hidden = !active;
    $("stopRelay").disabled = sending;
  }
  async function change(action,data={},switching=false) {
    if (sending || closed || !route) return;
    if (!switching && action !== "relay-info" && locked()) {
      $("relayStatus").textContent = "Attendez la fin de la demande en cours.";
      return;
    }
    const selected = action === "relay-create" ? data.name : $("relayProfile").value;
    sending = true;
    if (info) show();
    try {
      const request = api(action,route.id,data);
      delete data.secret;
      info = await request;
      if (closed) return;
      $("relayBox").hidden = false;
      $("relayProfile").replaceChildren();
      for (const p of info.providers) option($("relayProfile"),p.name,p.name + " · " + p.family + " · " + p.model);
      if (info.active || selected) $("relayProfile").value = info.active || selected;
      $("relayStatus").textContent = action === "relay-store" ? "Clé enregistrée." :
        action === "relay-create" ? "Profil créé · " + selected + ". Sélectionnez-le dans Inférence pour l’utiliser." : "";
    } catch {
      $("relayStatus").textContent = action === "relay-create" ?
        "Création refusée. Vérifiez les noms uniques, le modèle, les limites et la configuration du coffre." :
        "Opération refusée. Vérifiez le profil, le coffre et les demandes en cours.";
      return false;
    } finally {sending = false; if (info && !closed) { show(); updated(); }}
    return true;
  }
  const family = $("profileFamily"), origin = $("profileOrigin"), form = $("profileForm");
  function destination() {
    return info.destinations.find(d => d.family === family.value && d.origin === origin.value);
  }
  function preview() {
    const d = destination();
    const optional = d.local && ["openai","ollama","lmstudio","llamacpp"].includes(d.family);
    $("profileSecret").required = !optional;
    $("profileSecret").placeholder = optional ? "Facultative pour ce serveur local" : "Clé du fournisseur";
    $("profileUrl").textContent = d.url.replace("{model}",() => $("profileModel").value || "{modèle}");
    $("profileLifetime").textContent = info.persistent ?
      "Le profil et sa clé chiffrée seront conservés dans le coffre de la console." :
      "Session uniquement. Le profil et sa clé seront perdus à l’arrêt de la console.";
  }
  function destinations() {
    clear();
    origin.replaceChildren();
    for (const d of info.destinations.filter(d => d.family === family.value))
      option(origin,d.origin,d.origin === "sdk" ? "Adresse standard" : "Flotte · " + d.origin.slice(6));
    preview();
  }
  function toggleForm(open) {
    clear();
    form.reset();
    form.hidden = !open;
    $("newProfile").hidden = open;
    if (open) {
      $("relayStatus").textContent = "";
      family.replaceChildren();
      for (const name of new Set(info.destinations.map(d => d.family))) option(family,name,name);
      destinations();
      $("profileName").focus();
    }
    show();
  }
  $("newProfile").onclick = () => toggleForm(true);
  $("refreshProfiles").onclick = () => { clear(); change("relay-info"); };
  $("cancelProfile").onclick = () => toggleForm(false);
  family.onchange = destinations;
  origin.onchange = () => { clear(); preview(); };
  $("profileModel").oninput = preview;
  form.onsubmit = async event => {
    event.preventDefault();
    const data = {name:$("profileName").value, family:family.value, model:$("profileModel").value.trim(),
      origin:origin.value, contextTokens:Number($("profileContext").value), maxTokens:Number($("profileCap").value)};
    if ($("profileSecret").value) data.keyName = $("profileAlias").value || data.name;
    if (data.maxTokens > data.contextTokens || info.providers.some(p => p.name === data.name ||
        (data.keyName && p.keyName === data.keyName))) {
      $("relayStatus").textContent = "Choisissez des noms uniques et une sortie inférieure ou égale au contexte.";
      clear();
      return;
    }
    if (!confirm("Créer " + data.name + " pour " + $("profileUrl").textContent + " ? Aucun appel ne sera effectué.")) {
      clear(); return;
    }
    data.secret = $("profileSecret").value;
    clear();
    const request = change("relay-create",data);
    delete data.secret;
    if (await request) toggleForm(false);
  };
  $("relayProfile").onchange = () => {clear(); show();};
  $("enroll").onsubmit = event => {
    event.preventDefault();
    const p = info.providers.find(v => v.name === $("relayProfile").value);
    if (!p.stored || confirm("Remplacer la clé chiffrée de " + p.keyName + " ?"))
      change("relay-store",{name:p.name,secret:$("relayKey").value});
    clear();
  };
  $("enableRelay").onclick = () => {
    if (confirm("Autoriser cet agent à envoyer ses messages et schémas d’outils au fournisseur sélectionné ? Les appels peuvent être facturés."))
      change("relay-enable",{name:$("relayProfile").value});
  };
  $("stopRelay").onclick = () => change("relay-stop");
  if (route) change("relay-info");
  return {clear,refresh(){if (route && !sending && form.hidden) change("relay-info");},close(){closed = true; clear();},get info(){return info;},
    prepare:name => change("relay-prepare",{name},true),
    commit:name => name ? change("relay-enable",{name},true) : change("relay-stop",{},true)};
}

// Keep drafts per agent. Only public aliases cross the control channel.
function makeInference($,relay,apply) {
  const source = $("inferenceSource"), provider = $("inferenceProvider"), model = $("inferenceModel");
  let choices = [], signature = "", active, direct, busy;
  const selected = () => choices.find(x => x.source === source.value && x.name === model.value);
  function refresh() {
    const item = selected();
    const missing = item?.keyName && !item.stored;
    $("applyInference").disabled = busy || !item || missing || (item === active &&
      (item.source !== "console" || relay.info?.active === item.name));
    for (const select of [source,provider,model]) select.disabled = busy || select.options.length < 2;
    const stopped = item === active && item?.source === "console" && relay.info?.active !== item.name;
    $("inferenceHint").textContent = stopped ? "Le relais de ce profil est arrêté. Appliquez le profil pour le réactiver ou revenez sur Agent." :
      missing ? "Enregistrez d’abord la clé dans Fiche → Relais d’inférence." :
      item?.source === "fixed" ? "Ce modèle utilise un relais fixe. Vérifiez le profil actif dans la fiche." :
      item?.source === "console" ? "La console transmettra l’historique utile et les schémas d’outils au fournisseur sélectionné." : "";
  }
  function models(initial) {
    model.replaceChildren();
    for (const entry of choices.filter(x => x.source === source.value && x.provider === provider.value))
      option(model,entry.name,entry.model + (entry.name ? " · " + entry.name : ""));
    if (initial) model.value = initial.name;
    refresh();
  }
  function providers(initial) {
    provider.replaceChildren();
    for (const name of new Set(choices.filter(x => x.source === source.value).map(x => x.provider)))
      option(provider,name,name);
    if (initial) provider.value = initial.provider;
    models(initial);
  }
  source.onchange = () => providers(source.value === "agent" ? direct :
    choices.find(x => x.source === source.value && x.name === relay.info?.active));
  provider.onchange = () => models();
  model.onchange = refresh;
  $("applyInference").onclick = () => {
    const item = selected();
    if (!item || busy) return;
    if (item.source === "console" && !confirm("Transmettre le contexte à " + item.provider + " · " +
      item.model + " sur " + item.destination + " ? Les appels peuvent être facturés.")) return;
    apply(item);
  };
  return (data, readonly, visible) => {
    const inv = data?.inventory, rows = data?.settings ?? [];
    const named = rows.find(row => row.id === "model-choice");
    const delegated = rows.some(row => row.id === "inference");
    const allowed = inv?.profiles ?? [];
    const remote = delegated ? (relay.info?.providers ?? []).filter(p => !allowed.length || allowed.includes(p.name)) : [];
    $("inferenceBox").hidden = !visible || !inv || !(named || remote.length || inv.profile);
    if ($("inferenceBox").hidden) return;
    busy = readonly;
    const key = JSON.stringify([inv.provider,inv.model,inv.profile,inv.choices,inv.direct,named,remote]);
    if (signature === key) { refresh(); return; }
    signature = key;
    choices = (named ? inv.choices ?? [] : []).map(x => ({...x,
      source:x.provider === "ConsoleRelay" ? "fixed" : "agent",control:"model-choice"}));
    if (!choices.length && inv.direct) choices.push({...inv.direct,name:"",source:"agent",control:"inference"});
    direct = choices.find(x => x.source === "agent" && x.provider === inv.direct?.provider && x.model === inv.direct?.model);
    for (const p of remote) choices.push({...p,source:"console",provider:p.family,control:"inference"});
    active = choices.find(x => inv.profile ? x.source === "console" && x.name === inv.profile :
      x.source !== "console" && x.name === (named?.value ?? ""));
    $("activeInference").textContent = [inv.profile || active?.source === "fixed" ? "Console" : "Agent",active?.provider || inv.provider,inv.model].join(" · ");
    source.replaceChildren();
    const labels = {agent:"Agent",console:"Console",fixed:"Console · relais fixe"};
    for (const kind of new Set(choices.map(x => x.source))) option(source,kind,labels[kind]);
    if (active) source.value = active.source;
    providers(active);
  };
}
