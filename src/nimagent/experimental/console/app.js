"use strict";
const $ = id => document.getElementById(id);
const show = (id, yes) => { $(id).hidden = !yes; };
const text = (id, value) => { $(id).textContent = value; };
function element(tag, value) {
  const node = document.createElement(tag);
  node.textContent = value;
  return node;
}
function option(parent, value, label) {
  const item = element("option", label);
  item.value = value;
  parent.append(item);
}

let token = "", fleet = new Map(), current = null, hello = null;
let generation = 0, after = 0, nextRequest = 0, active = 0, pending = false, approval = null;
let working = false, timer, traceTimer, traceAfter = 0, paused = false, traceFailed = false;
let records = [], visible = [];
let lastSettings = "", lastReceipt = 0, level = "simple";
const levels = {simple:"Simple", detailed:"Détaillé", expert:"Expert"};

async function api(action, endpoint, payload = {}) {
  const body = action === "catalog" ? {action} : {action, endpoint, payload};
  const res = await fetch("/api", {method:"POST",
    headers:{"Content-Type":"application/json", "Authorization":"Bearer " + token},
    body:JSON.stringify(body), cache:"no-store", credentials:"omit", redirect:"error",
    signal:AbortSignal.timeout(8000)});
  if (!res.ok) throw new Error("Échange refusé");
  return res.json();
}

function tab(name) {
  for (const id of ["fleet","control","telemetry"]) {
    show(id, name === id);
    if (name === id) $(id + "Tab").setAttribute("aria-current","page");
    else $(id + "Tab").removeAttribute("aria-current");
  }
}

function ui() {
  const c = hello?.capabilities ?? {};
  const locked = working || !!active || pending;
  $("controlTab").disabled = !current?.control || working;
  $("telemetryTab").disabled = !current?.trace || working;
  $("endpoint").disabled = locked;
  $("disconnectBtn").disabled = working;
  for (const button of $("cards").querySelectorAll("button")) button.disabled = locked;
  for (const input of $("settings").querySelectorAll("input,select,button")) input.disabled = locked;
  $("turn").disabled = locked || !c.turn;
  $("intervene").disabled = working || !active || pending || !!approval;
  $("cancel").disabled = working || !active;
  $("continue").disabled = working || !!active;
  $("discard").disabled = working || !!active;
  $("invoke").disabled = locked || !$("command").value;
  show("turn", c.turn && !pending);
  show("intervene", c.intervention && !!active);
  show("cancel", c.cancel && !!active);
  show("continue", pending);
  show("discard", pending);
  show("approval", !!approval);
  $("approve").disabled = $("deny").disabled = working || !approval;
  show("noActions", hello && !c.turn && !c.controls.length);
  text("runState", active ? "Demande " + active + " en cours" : pending ? "Intervention en attente" : "Disponible");
}

function renderFleet(entries) {
  fleet.clear();
  $("cards").replaceChildren();
  $("endpoint").replaceChildren();
  option($("endpoint"), "", "Choisir un agent");
  for (const e of entries) {
    const id = e.agent ?? e.id;
    if (!fleet.has(id)) fleet.set(id, {id, label:e.label});
    fleet.get(id)[e.kind] = e;
  }
  show("controlTab", entries.some(e => e.kind === "control"));
  show("telemetryTab", entries.some(e => e.kind === "trace"));
  text("count", fleet.size + (fleet.size === 1 ? " agent" : " agents"));
  for (const agent of fleet.values()) {
    option($("endpoint"), agent.id, agent.label + " · " + agent.id);
    const card = document.createElement("article");
    card.className = "panel";
    card.append(element("small", agent.id), element("h2",agent.label));
    for (const kind of ["control","trace"]) {
      const endpoint = agent[kind];
      if (!endpoint) continue;
      const button = element("button", kind === "control" ? "Piloter" : "Observer");
      const transport = endpoint.transport === "socket" ? "TCP" : endpoint.transport ? "HTTP" : "Local";
      button.append(element("span", transport + "  →"));
      button.addEventListener("click", () => selectAgent(agent, kind));
      card.append(button);
    }
    $("cards").append(card);
  }
  ui();
}

function resetAgent() {
  ++generation;
  clearTimeout(timer);
  clearTimeout(traceTimer);
  current = hello = approval = null;
  pending = paused = traceFailed = false;
  after = active = traceAfter = lastReceipt = 0;
  records = visible = [];
  lastSettings = "";
  $("instruction").value = $("argument").value = $("filter").value = $("endpoint").value = "";
  for (const id of ["receipt","response","conversation","controlEvents","approvalInfo","notice",
    "traceNotice","command","settings","traceState","session","commandHelp","agentName"]) text(id, "");
  text("omitted", "0");
  text("pause", "Pause");
  text("status", "Flotte");
  show("settingsBox", false);
  show("commands", false);
  renderTrace();
  tab("fleet");
}

async function disconnect() {
  if (hello) await api("disconnect", current.control.id, {connection:hello.connection});
}

// Control requests are serialized. A failed submit is never repeated.
let heartbeat = null;
async function exclusive(fn, background = false) {
  // A poll must not disable a focused input or discard a click over a slow link.
  if (!background && heartbeat) await heartbeat;
  if (working || !token) return;
  working = true;
  clearTimeout(timer);
  if (!background) ui();
  try {
    await fn();
  } catch {
    hello = approval = null;
    active = 0;
    pending = false;
    text("notice","Contrôle indisponible. Aucune commande renvoyée. Rouvrez l’agent et vérifiez le dernier reçu avant de poursuivre.");
    if (!$("control").hidden) tab("fleet");
  } finally {
    working = false;
    ui();
    if (hello) timer = setTimeout(poll, 550);
  }
}

function selectAgent(agent, kind) {
  if (!agent || active || pending) return;
  exclusive(async () => {
    if (current !== agent || (kind === "trace" && hello)) {
      await disconnect();
      resetAgent();
      current = agent;
      $("endpoint").value = agent.id;
      text("status", agent.label);
      text("agentName", agent.label);
      if (agent.trace) readTrace(generation);
    }
    if (kind === "trace") { tab("telemetry"); return; }
    if (!hello) {
      text("notice", "");
      hello = await api("connect", agent.control.id);
      nextRequest = hello.nextRequest;
      after = hello.latestSeq;
      active = hello.activeRequest;
      text("session", hello.session);
      const c = hello.capabilities;
      show("turnBox", c.turn || c.cancel || c.intervention);
      displayReceipt(hello.lastReceipt);
      renderSettings(hello, true);
    }
    tab("control");
  });
}

function renderSettings(data, force = false) {
  if (!force && !data.settings) return;
  const signature = JSON.stringify([data.level, data.settings]);
  if (!force && signature === lastSettings) return;
  lastSettings = signature;
  level = data.level ?? "simple";
  const controls = hello.capabilities.controls, rows = data.settings ?? [];
  const levelsInOrder = Object.keys(levels);
  $("settings").replaceChildren();
  for (const row of rows) {
    const entry = controls.find(e => e.id === row.id);
    if (!entry || levelsInOrder.indexOf(row.level) > levelsInOrder.indexOf(level)) continue;
    const field = document.createElement("div");
    const label = element("label",entry.description + (row.hint ? " · " + row.hint : ""));
    const input = document.createElement(entry.choices.length ? "select" : "input");
    input.id = "value-" + row.id;
    label.htmlFor = input.id;
    if (!entry.choices.length && entry.parameter === "int") {
      input.type = "number";
      const range = /^(\d+)\.\.(\d+)$/.exec(row.hint);
      if (range) { input.min = range[1]; input.max = range[2]; }
    }
    const names = {true:"Actif", false:"En pause", direct:"Réponse directe", react:"Avec outils", plan:"Planifier", ...levels};
    for (const choice of entry.choices) option(input, choice, Object.hasOwn(names,choice) ? names[choice] : choice);
    input.value = row.value;
    const apply = element("button","Appliquer");
    apply.addEventListener("click", () => {
      if (input.reportValidity() && input.value !== row.value)
        command("control", {control:row.id, text:input.value});
    });
    input.required = true;
    field.append(label,input,apply);
    $("settings").append(field);
  }
  show("settingsBox", $("settings").children.length > 0);
  $("command").replaceChildren();
  for (const entry of controls) {
    if (!rows.some(row => row.id === entry.id)) option($("command"),entry.id,entry.description);
  }
  show("commands", $("command").children.length > 0);
  refreshArgument();
}

function refreshArgument() {
  const entry = hello?.capabilities.controls.find(c => c.id === $("command").value);
  $("argument").value = "";
  show("argument", !!entry?.parameter);
  $("argument").placeholder = entry?.parameter ?? "";
  text("commandHelp", entry ? "/" + entry.id + "  " + entry.choices.join(" · ") : "");
}

function historyLine(title, content) {
  const item = element("li","");
  item.append(element("strong",title),element("pre",content));
  $("conversation").append(item);
  if ($("conversation").children.length > 40) $("conversation").firstChild.remove();
  $("conversation").scrollTop = $("conversation").scrollHeight;
}

function displayReceipt(receipt) {
  if (!receipt || receipt.request === lastReceipt) return;
  lastReceipt = receipt.request;
  text("receipt",JSON.stringify(receipt,null,2));
  if (receipt.text) historyLine(receipt.control ? "/" + receipt.control : "Agent",receipt.text);
  else historyLine("Reçu " + receipt.request,receipt.status);
  text("response","");
  if (receipt.reconciliationRequired) text("notice","Une action reste à vérifier côté hôte.");
  else if (receipt.status === "exception") text("notice","La demande a échoué. Vérifiez le reçu et les limites de l’agent.");
  else text("notice",receipt.cancellationRequested ? "Interruption demandée. Vérifiez le résultat dans le reçu." : "");
}

function poll() {
  heartbeat = exclusive(async () => {
    const data = await api("poll", current.control.id, {connection:hello.connection, after});
    for (const ev of data.events) {
      after = ev.seq;
      if (ev.kind === "text") text("response",($("response").textContent + ev.data.text).slice(-65536));
      $("controlEvents").prepend(element("li",ev.seq + " · " + ev.kind + " · " + ev.request));
      if ($("controlEvents").children.length > 100) $("controlEvents").lastChild.remove();
    }
    active = data.activeRequest;
    pending = data.interventionPending;
    approval = data.pendingApproval;
    text("approvalInfo",approval ? JSON.stringify(approval,null,2) : "");
    displayReceipt(data.lastReceipt);
    renderSettings(data);
    if (data.gap) text("notice","Événements de contrôle manquants. Vérifiez le dernier reçu.");
  }, true).finally(() => { heartbeat = null; });
}

function command(kind, extra = {}) {
  exclusive(async () => {
    if (!hello) return;
    const frame = {version:1, session:hello.session, connection:hello.connection, request:nextRequest, kind, ...extra};
    const ack = await api("submit", current.control.id, {connection:hello.connection, frame});
    if (["request_sequence","stale_connection_or_session"].includes(ack.code)) throw new Error();
    nextRequest++;
    if (ack.kind !== "ack") { text("notice","Demande refusée · " + ack.code); return; }
    if (["turn","continue","control"].includes(kind)) {
      active = frame.request;
      text("response","");
      text("notice","Demande reçue, en attente du résultat…");
    }
    if (kind === "turn" || kind === "intervene") {
      historyLine("Vous",frame.text);
      $("instruction").value = "";
    }
    if (kind === "control") lastSettings = "";
    if (kind === "approval") approval = null;
  });
}

// Independent cursor, error handling and polling. Late replies cannot cross agents.
async function readTrace(epoch) {
  if (epoch !== generation || paused || !current?.trace) return;
  try {
    const data = await api("read", current.trace.id, {after:traceAfter});
    if (epoch !== generation || paused) return;
    if (data.gap) text("traceNotice","Des événements ont quitté la mémoire du flux avant lecture.");
    text("traceState","En direct");
    text("omitted",String(data.omittedRecords));
    if (data.records.length) {
      records = records.concat(data.records).slice(-100);
      traceAfter = records.at(-1).sequence;
      renderTrace();
    }
  } catch {
    if (epoch !== generation || paused) return;
    paused = traceFailed = true;
    text("traceState","Flux indisponible");
    text("pause","Réessayer");
    return;
  }
  traceTimer = setTimeout(() => readTrace(epoch), 800);
}

function renderTrace() {
  const filter = $("filter").value.toLowerCase();
  visible = records.filter(r => JSON.stringify(r).toLowerCase().includes(filter));
  text("visible",String(visible.length));
  text("runs",String(new Set(visible.map(r => r.event?.runId).filter(Boolean)).size));
  text("last",String(traceAfter));
  $("eventList").replaceChildren();
  show("empty",!visible.length);
  text("empty",filter ? "Aucune ligne ne correspond au filtre." : "En attente d’événements…");
  const totals = new Map();
  for (const row of visible.slice().reverse()) {
    const e = row.event ?? row;
    const kind = String(e.kind).replace(/^jek/,"");
    totals.set(kind, (totals.get(kind) || 0) + 1);
    if ($("view").value === "summary") continue;
    const item = element("li","");
    const stamp = e.timestampMs ? new Date(e.timestampMs).toLocaleTimeString("fr-FR") : "Omis";
    item.append(element("time",stamp),element("strong",kind),
      element("span",[e.runId,e.actionId,e.durationMs ? e.durationMs + " ms" : ""].filter(Boolean).join(" · ")),
      element("code","#" + row.sequence));
    if ($("view").value === "json") item.append(element("pre",JSON.stringify(row,null,2)));
    $("eventList").append(item);
  }
  if ($("view").value === "summary") for (const [kind,count] of totals) {
    const item = element("li","");
    item.append(element("strong",kind),element("span",String(count)));
    const meter = document.createElement("meter");
    meter.max = visible.length;
    meter.value = count;
    item.append(meter);
    $("eventList").append(item);
  }
  $("download").disabled = !visible.length;
}

$("login").onsubmit = async event => {
  event.preventDefault();
  if (working) return;
  token = $("token").value.trim();
  $("token").value = "";
  working = true;
  try {
    const result = await api("catalog");
    resetAgent();
    renderFleet(result.endpoints);
    show("login",false);
    show("workspace",true);
    show("disconnectBtn",true);
    text("error","");
  } catch {
    token = "";
    text("error","Accès refusé. Vérifiez le jeton du terminal.");
  } finally { working = false; ui(); }
};
$("disconnectBtn").onclick = () => exclusive(async () => {
  try { await disconnect(); } finally {
    resetAgent();
    token = "";
    fleet.clear();
    $("cards").replaceChildren();
    $("endpoint").replaceChildren();
    text("status","Accès local");
    show("workspace",false);
    show("disconnectBtn",false);
    show("login",true);
  }
});
$("fleetTab").onclick = () => tab("fleet");
$("controlTab").onclick = () => hello ? tab("control") : selectAgent(current,"control");
$("telemetryTab").onclick = () => tab("telemetry");
$("endpoint").onchange = () => {
  const agent = fleet.get($("endpoint").value);
  if (agent) selectAgent(agent,agent.control ? "control" : "trace");
  else $("endpoint").value = current?.id ?? "";
};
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
$("filter").oninput = $("view").onchange = renderTrace;
$("pause").onclick = () => {
  ++generation;
  paused = !paused;
  clearTimeout(traceTimer);
  text("pause",paused ? "Reprendre" : "Pause");
  text("traceState",paused ? "En pause" : "Connexion…");
  if (traceFailed) {
    traceFailed = false;
    traceAfter = 0;
    records = [];
    renderTrace();
    text("traceNotice","Relecture du tampon après la coupure. Vérifiez les éventuelles lacunes.");
  }
  if (!paused) readTrace(generation);
};
$("clear").onclick = () => { records = []; renderTrace(); };
$("download").onclick = () => {
  const url = URL.createObjectURL(new Blob([JSON.stringify(visible,null,2)],{type:"application/json"}));
  const a = document.createElement("a");
  a.href = url;
  a.download = "nimagent-" + current.id + ".json";
  a.click();
  URL.revokeObjectURL(url);
};
window.addEventListener("pagehide", () => {
  if (token && hello) fetch("/api",{method:"POST", headers:{"Content-Type":"application/json","Authorization":"Bearer " + token},
    body:JSON.stringify({action:"disconnect",endpoint:current.control.id,payload:{connection:hello.connection}}),
    keepalive:true, credentials:"omit"}).catch(() => {});
});
