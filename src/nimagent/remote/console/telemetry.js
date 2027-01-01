"use strict";
function makeMonitor($,route,instance,session) {
  let records = [], visible = [], cursor = 0, start = 0, omitted = 0;
  let archive = [], archiveName = "";
  let paused = false, closed = false, generation = 0, timer, started = false, level;
  const text = (id,value) => { $(id).textContent = value; };
  function render() {
    const scope = $("scope").value;
    const search = $("filter").value.trim().toLowerCase();
    const archived = scope === "archive";
    text("archiveNotice",archived ? archiveName + " · lecture locale, sans rejeu" : "");
    const scoped = archived ? archive : records.filter(r => scope === "history" ||
      (scope === "window" ? r.sequence > start : !r.event || r.event.sessionId === session));
    const selected = $("runFilter").value;
    const runs = [...new Set(scoped.map(r => r.event?.runId).filter(Boolean))].reverse();
    $("runFilter").replaceChildren();
    option($("runFilter"),"","Toutes les exécutions");
    for (const id of runs) option($("runFilter"),id,id);
    if (runs.includes(selected)) $("runFilter").value = selected;
    visible = scoped.filter(r => (!$("runFilter").value || r.event?.runId === $("runFilter").value) &&
      (!search || JSON.stringify(r).toLowerCase().includes(search)));
    const inferences = visible.map(r => r.event).filter(e => e?.kind === "jekInferenceCompleted");
    const measured = inferences.filter(e => e.usage?.isReported && Number.isSafeInteger(e.usage.totalTokens) &&
      (!e.usage.reportedCounters || e.usage.reportedCounters.includes("ucTotal")));
    const total = measured.reduce((n,e) => n + e.usage.totalTokens,0);
    const failures = visible.filter(r => /Failed|Denied|Suspended/.test(r.event?.kind ?? r.kind)).length;
    const duration = inferences.reduce((n,e) => n + e.durationMs,0);
    $("measurements").replaceChildren(
      metric("Événements",visible.length,"visible"), metric("Exécutions",new Set(visible.map(r=>r.event?.runId).filter(Boolean)).size,"runs"),
      metric("Jetons rapportés",measured.length ? total : "—"),metric("Inférence moy.",inferences.length ? Math.round(duration/inferences.length) + " ms" : "—"),
      metric("Échecs et refus",failures),metric(archived ? "Omissions du fichier" : "Omissions du flux", archived ? archive.filter(r=>r.omitted).length : omitted,"omitted"));
    const list = $("eventList");
    list.replaceChildren();
    const counts = new Map();
    for (const row of visible.slice().reverse()) {
      const e = row.event ?? row;
      const kind = String(e.kind).replace(/^jek/,"");
      counts.set(kind,(counts.get(kind) || 0)+1);
      if ($("view").value === "summary") continue;
      const li = element("li");
      const time = e.timestampMs ? new Date(e.timestampMs).toLocaleTimeString("fr-FR") : "Omis";
      li.append(element("time",time),element("strong",kind),element("span",
        [e.runId,e.attributes?.toolName,e.actionId,e.durationMs ? e.durationMs + " ms" : ""].filter(Boolean).join(" · ")),
        element("code","#" + row.sequence));
      if ($("view").value === "json") li.append(element("pre",JSON.stringify(row,null,2)));
      list.append(li);
    }
    if ($("view").value === "summary") for (const [kind,count] of counts) {
      const item = element("li"), meter = element("meter");
      meter.max = visible.length;
      meter.value = count;
      item.append(element("strong",kind),element("span",count),meter);
      list.append(item);
    }
    $("empty").hidden = !!visible.length;
    text("empty",level === "anonymous" ? "Mode anonyme · aucune nouvelle trace." :
      search ? "Aucun événement ne correspond au filtre." : "En attente d’événements…");
    $("download").disabled = !visible.length || level === "anonymous";
  }
  async function read(epoch) {
    if (closed || paused || epoch !== generation || !route()) return;
    let more = false;
    try {
      const data = await api("read",route().id,{after:cursor});
      if (closed || epoch !== generation) return;
      if (data.instance !== instance) throw new Error();
      if (data.gap) text("traceNotice","Événements manquants dans le tampon de l’agent.");
      text("traceState",data.recording === "anonymous" ? "Anonyme" : "En direct");
      const changed = data.records.length || level !== data.recording || omitted !== data.omittedRecords;
      level = data.recording;
      omitted = data.omittedRecords;
      if (data.records.length) {
        records = records.concat(data.records).slice(-300);
        cursor = data.records.at(-1).sequence;
        more = cursor < data.latestSeq;
      }
      if (changed) render();
    } catch {
      if (closed || epoch !== generation) return;
      paused = true;
      text("traceState","Indisponible");
      text("traceNotice","Vérifiez la liaison. Après redémarrage de l’agent, rouvrez sa fiche.");
      text("pause","Réessayer");
      return;
    }
    timer = setTimeout(() => read(epoch),more ? 40 : 850);
  }
  function ensure() {
    if (!started && route()) {started = true; read(generation);}
  }
  $("pause").onclick = () => {
    generation++;
    clearTimeout(timer);
    paused = !paused;
    text("pause",paused ? "Reprendre" : "Pause");
    text("traceState",paused ? "En pause" : "Connexion…");
    if (!paused) read(generation);
  };
  $("filter").oninput = $("view").onchange = $("runFilter").onchange = $("scope").onchange = render;
  $("clear").onclick = () => {
    if ($("scope").value === "archive") {
      archive = [];
      $("archived").hidden = true;
      $("scope").value = "session";
    } else records = [];
    render();
  };
  $("openArchive").onclick = () => $("archiveFile").click();
  $("archiveFile").onchange = async () => {
    const file = $("archiveFile").files[0];
    $("archiveFile").value = "";
    if (!file) return;
    try {
      if (file.size > 4 * 1024 * 1024) throw new Error();
      const raw = (await file.text()).trim();
      if (closed) return;
      const rows = raw.startsWith("[") ? JSON.parse(raw) :
        raw.split(/\r?\n/).filter(Boolean).map(line => JSON.parse(line));
      if (!Array.isArray(rows) || !rows.length || rows.length > 2000) throw new Error();
      const loaded = rows.map(row => {
        // Accept console exports and host diagnostic JSONL. Never submit to the agent.
        const r = row.sequence == null ? {sequence:row.seqNo,event:row} : row;
        const e = r.event ?? r;
        if (!Number.isSafeInteger(r.sequence) || typeof e.kind !== "string" ||
            (!r.omitted && (typeof e.sessionId !== "string" || !Number.isFinite(e.timestampMs) ||
              !Number.isFinite(e.durationMs) || typeof e.runId !== "string")) ||
            (e.usage?.reportedCounters && !Array.isArray(e.usage.reportedCounters)) ||
            (e.attributes?.toolName && typeof e.attributes.toolName !== "string") ||
            (e.actionId && typeof e.actionId !== "string")) throw new Error();
        JSON.stringify(r);
        return r;
      });
      archive = loaded;
      archiveName = file.name;
      $("archived").hidden = false;
      $("scope").value = "archive";
      $("runFilter").value = $("filter").value = "";
      render();
    } catch {text("archiveNotice","Archive invalide. Choisissez un export JSON ou JSONL de 4 Mio et 2 000 événements maximum.");}
  };
  $("download").onclick = () => downloadJson(visible,"nimagent-" + route().agent + ".json");
  return {
    get cursor(){ return Math.max(cursor,route()?.info?.latestSeq ?? 0); },
    focus(from) {
      start = from;
      $("scope").value = "session";
      $("runFilter").value = "";
      $("filter").value = "";
      render();
      ensure();
    },
    full() {
      $("scope").value = "history";
      render();
      ensure();
    },
    switchRoute() {
      ++generation;
      clearTimeout(timer);
      if (started && !paused) read(generation);
    },
    close(){closed = true; ++generation; clearTimeout(timer); records = []; visible = []; archive = [];}
  };
}
