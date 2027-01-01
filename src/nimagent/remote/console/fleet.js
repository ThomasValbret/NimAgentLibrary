"use strict";
const byId = id => document.getElementById(id);
// Only presentation changes. The shadow roots inherit the palette without
// replacing any forms, open tabs, pending confirmations or running sessions.
byId("theme").onchange = event => {
  document.documentElement.dataset.theme = event.target.value;
};
function element(tag, value = "", cls = "") {
  const node = document.createElement(tag);
  node.textContent = value;
  if (cls) node.className = cls;
  return node;
}
function option(parent, value, label) {
  const item = element("option", label);
  item.value = value;
  parent.append(item);
  return item;
}
function button(label, call, cls = "") {
  const node = element("button", label, cls);
  node.type = "button";
  node.onclick = call;
  return node;
}
function metric(label, number, id) {
  const node = element("div"), n = element("strong", String(number));
  if (id) n.id = id;
  node.append(element("small", label), n);
  return node;
}
function downloadJson(value, name) {
  const url = URL.createObjectURL(new Blob([JSON.stringify(value, null, 2)], {type:"application/json"}));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  URL.revokeObjectURL(url);
}
const fleet = new Map(), panels = new Map();
let token = "", selected = "", refreshTimer, refreshing = false, loginEpoch = 0;
async function api(action, endpoint, payload = {}) {
  const body = action === "catalog" ? {action} : {action, endpoint, payload};
  const res = await fetch("/api", {method:"POST",
    headers:{"Content-Type":"application/json","Authorization":"Bearer " + token},
    body:JSON.stringify(body),cache:"no-store",credentials:"omit",redirect:"error",signal:AbortSignal.timeout(8000)});
  if (!res.ok) throw new Error("Échange refusé");
  return res.json();
}
const protocol = r => r.transport === "http" ? "HTTP" : "Socket TCP";
function protection(r) {
  if (!r.info) return "Indisponible";
  const {incoming, outgoing} = r.info;
  return incoming && outgoing ? "Chiffré" : incoming ? "Retour chiffré" : outgoing ? "Envoi chiffré" : "En clair";
}
function online(agent) {
  return agent.routes.filter(r => r.info);
}
function available(agent, kind) {
  return online(agent).filter(r => r.kind === kind);
}
function updateNav() {
  const current = panels.get(selected);
  byId("endpoint").value = selected;
  byId("fleet").hidden = !!current;
  byId("fleetTab").setAttribute("aria-current", current ? "false" : "page");
  byId("telemetryTab").hidden = !current?.hasTrace;
  byId("telemetryTab").setAttribute("aria-current",current?.mode === "telemetry" ? "page" : "false");
  byId("status").textContent = current ? current.agent.label : "Flotte";
  for (const [id, view] of panels) {
    if (id !== selected) view.clearSecrets();
    view.host.hidden = id !== selected;
    view.tab.setAttribute("aria-current",id === selected && view.mode !== "telemetry" ? "page" : "false");
    view.tab.textContent = view.agent.label + (view.busy ? " •" : "");
  }
}
function selectTab(id) {
  selected = id;
  updateNav();
}
async function closePanel(id, force = false) {
  const view = panels.get(id);
  if (!view) return;
  if (!force && view.busy && !confirm("Arrêter la série et demander l’interruption de l’activité de cet agent ?")) return;
  await view.close();
  panels.delete(id);
  view.host.remove();
  view.tab.parentElement.remove();
  if (selected === id) selectTab("");
}
function openAgent(agent, mode = "") {
  if (!agent) return;
  let view = panels.get(agent.id);
  if (!view) {
    const host = element("div");
    host.dataset.agent = agent.id;
    host.attachShadow({mode:"open"}).append(byId("panelTemplate").content.cloneNode(true));
    byId("panels").append(host);
    const group = element("div", "", "tabGroup");
    const tab = button(agent.label, () => {
      selectTab(agent.id);
      if (view.mode === "telemetry") view.back();
    });
    const close = button("×", () => closePanel(agent.id), "close");
    close.setAttribute("aria-label", "Fermer " + agent.label);
    group.append(tab,close);
    byId("agentTabs").append(group);
    view = makePanel(host, agent, tab);
    panels.set(agent.id, view);
  }
  selectTab(agent.id);
  if (mode) view.open(mode);
}
function drawFleet() {
  const agents = [...fleet.values()];
  const linked = agents.filter(a => online(a).length);
  byId("fleetNumbers").replaceChildren(
    metric("Agents joignables", linked.length + " / " + agents.length),
    ...["control","trace"].filter(kind => agents.some(a => a.routes.some(r => r.kind === kind)))
      .map(kind => metric(kind === "control" ? "Contrôle disponible" : "Flux de données",
        agents.filter(a => available(a,kind).length).length)),
    metric("Liaisons chiffrées", agents.flatMap(online).filter(r => r.info.incoming && r.info.outgoing).length)
  );
  byId("cards").replaceChildren();
  const search = byId("search").value.trim().toLowerCase();
  for (const a of agents) {
    const routes = online(a), meta = routes[0]?.info ?? {};
    const state = !a.checked ? "Vérification…" : !routes.length ? "Injoignable" :
      routes.length < a.routes.length ? "Partiel" : "Connecté";
    const mixed = new Set(routes.map(r => r.info.instance)).size > 1;
    const card = element("article","","panel fleetCard");
    const identity = element("div","","identity");
    const title = element("div");
    title.append(element("h2",a.label),element("span", [meta.name !== a.label ? meta.name : "",a.id].filter(Boolean).join(" · ")));
    identity.append(element("strong",a.label.slice(0,1).toUpperCase(),"avatar"),title);
    const badge = element("span",mixed ? "Identités différentes" : state,
      "badge " + (mixed || !routes.length ? "muted" : routes.length < a.routes.length ? "warning" : "ok"));
    card.append(identity,badge);
    const fields = element("dl");
    for (const [key, val] of [["Rôle",meta.role || "Non défini"],["Emplacement",meta.location || "—"]]) {
      fields.append(element("dt",key),element("dd",val));
    }
    card.append(fields);
    for (const r of a.routes) {
      const row = element("div","","route");
      row.append(element("span",r.kind === "control" ? "Contrôle" : "Télémétrie"),
        element("code",protocol(r) + (r.info?.network ? (r.info.network.direction === "agent" ? " · Agent → console" : " · Console → agent") : "")),element("span",protection(r),r.info?.incoming && r.info?.outgoing ? "green" : "sub"));
      card.append(row);
    }
    const actions = element("div","","actions");
    const open = button("Ouvrir l’agent →",() => openAgent(a),"primary");
    open.disabled = !routes.length || mixed;
    actions.append(open);
    if (available(a,"trace").length && !mixed) actions.append(button("Observer", () => openAgent(a,"telemetry")));
    actions.append(button("Connexions",() => editNetwork(a)));
    card.append(actions);
    if (card.textContent.toLowerCase().includes(search)) byId("cards").append(card);
    a.option.disabled = !routes.length || mixed;
  }
  if (!byId("cards").children.length) byId("cards").append(element("p","Aucun agent ne correspond à la recherche."));
}
async function refreshFleet() {
  if (!token || refreshing) return;
  const epoch = loginEpoch;
  clearTimeout(refreshTimer);
  refreshing = true;
  byId("refresh").disabled = true;
  await Promise.all([...fleet.values()].map(async agent => {
    await Promise.all(agent.routes.map(async route => {
      try { route.info = await api("status",route.id); }
      catch { route.info = null; }
    }));
    if (epoch !== loginEpoch) return;
    agent.checked = true;
    panels.get(agent.id)?.updated();
    drawFleet();
  }));
  if (epoch !== loginEpoch) return;
  refreshing = false;
  byId("refresh").disabled = false;
  refreshTimer = setTimeout(refreshFleet, 15000);
}
byId("login").onsubmit = async ev => {
  ev.preventDefault();
  if (byId("loginBtn").disabled) return;
  byId("loginBtn").disabled = true;
  token = byId("token").value.trim();
  byId("token").value = "";
  try {
    const {endpoints} = await api("catalog");
    ++loginEpoch;
    byId("endpoint").replaceChildren();
    option(byId("endpoint"),"","Choisir un agent");
    for (const e of endpoints) {
      if (!fleet.has(e.agent)) fleet.set(e.agent, {id:e.agent, label:e.label, routes:[],
        option:option(byId("endpoint"),e.agent,e.label + " · " + e.agent)});
      fleet.get(e.agent).routes.push(e);
    }
    byId("error").textContent = "";
    byId("login").hidden = true;
    byId("workspace").hidden = byId("disconnectBtn").hidden = false;
    selectTab("");
    drawFleet();
    refreshFleet();
  } catch {
    token = "";
    byId("error").textContent = "Accès refusé. Vérifiez le jeton du terminal.";
  } finally { byId("loginBtn").disabled = false; }
};
byId("disconnectBtn").onclick = async () => {
  if ([...panels.values()].some(p => p.busy) && !confirm("Déconnecter tous les agents et interrompre les demandes en cours ?")) return;
  ++loginEpoch;
  clearTimeout(refreshTimer);
  refreshing = false;
  byId("disconnectBtn").hidden = byId("workspace").hidden = true;
  await Promise.all([...panels.keys()].map(id => closePanel(id, true)));
  token = "";
  fleet.clear();
  byId("cards").replaceChildren();
  byId("endpoint").replaceChildren();
  byId("search").value = "";
  byId("status").textContent = "Accès local";
  byId("login").hidden = false;
};
byId("refresh").onclick = refreshFleet;
byId("search").oninput = drawFleet;
byId("fleetTab").onclick = () => selectTab("");
byId("telemetryTab").onclick = () => panels.get(selected)?.open("telemetry");
byId("endpoint").onchange = () => {
  const agent = fleet.get(byId("endpoint").value);
  if (agent) openAgent(agent);
  else selectTab("");
};
window.addEventListener("pagehide", () => {
  for (const panel of panels.values()) panel.detach();
});
