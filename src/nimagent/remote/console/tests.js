"use strict";
function makeTester($, ctx) {
  let batch = null, results = [], last = null, cancelled = false, limits;
  const say = s => { $("progress").textContent = s; };
  const error = s => { $("planError").textContent = s; };
  const planRows = () => [...$("steps").children];
  function count() {
    const n = planRows().length * Number($("repeat").value);
    $("testCount").textContent = n + (n === 1 ? " tour" : " tours");
    planRows().forEach((row,i) => {
      row.querySelector("label").textContent = "Tour " + (i+1);
      row.querySelector("button").hidden = planRows().length === 1;
    });
  }
  function addStep(prompt = "", expected = "") {
    if (planRows().length >= 12) { error("Le plan accepte jusqu’à 12 tours."); return; }
    const row = element("div","","step"), label = element("label");
    const input = element("textarea"), criterion = element("input");
    input.rows = 2;
    input.maxLength = 4096;
    input.required = true;
    input.placeholder = "Instruction à envoyer à l’agent";
    input.value = prompt;
    input.setAttribute("aria-label","Instruction du tour");
    criterion.placeholder = "Texte attendu, facultatif";
    criterion.setAttribute("aria-label","Texte attendu");
    criterion.maxLength = 512;
    criterion.value = expected;
    row.append(label,button("Supprimer",() => {row.remove(); count();}),input,criterion);
    $("steps").append(row);
    count();
  }
  addStep();
  $("repeat").oninput = count;
  $("addStep").onclick = () => addStep();

  function configure(spec) {
    limits = spec;
    $("sampling").replaceChildren();
    if (!spec) return;
    for (const [field,label,min,max,step] of [
      ["temperature","Température",0,2,"any"],["topP","Top P",0.000001,1,"any"],
      ["maxTokens","Jetons de sortie",1,spec.maxTokens,1],
      ["timeoutMs","Délai maximum (ms)",1,spec.timeoutMs || 600000,1],
      ["maxRetries","Réessais du fournisseur",0,spec.maxRetries,1]]) {
      const row = element("label",label), input = element("input");
      Object.assign(input,{id:"sample-" + field,type:"number",min,max,step,placeholder:spec[field] ?? "Modèle"});
      input.dataset.key = field;
      row.append(input);
      $("sampling").append(row);
    }
    if (spec.efforts?.length) {
      const row = element("label","Effort de raisonnement"), select = element("select");
      select.dataset.key = "effort";
      option(select,"",spec.effort || "Modèle");
      for (const effort of spec.efforts) option(select,effort,effort);
      row.append(select);
      $("sampling").append(row);
    }
  }
  function plan() {
    const sampling = {};
    for (const field of $("sampling").querySelectorAll("[data-key]")) {
      if (field.value !== "") sampling[field.dataset.key] = field.type === "number" ? Number(field.value) : field.value;
    }
    const steps = planRows().map(row => ({prompt:row.querySelector("textarea").value.trim(),
      expected:row.querySelector("input").value.trim()}));
    return {version:1,brief:$("brief").value.trim(),steps,sampling,
      repeat:Number($("repeat").value),onMismatch:$("onMismatch").value};
  }
  function validate(p) {
    if (p?.version !== 1 || typeof p.brief !== "string" || p.brief.length > 4096 ||
        !Number.isInteger(p.repeat) || p.repeat < 1 || p.repeat > 10 || !Array.isArray(p.steps) ||
        !p.steps.length || p.steps.length > 12 || p.steps.length*p.repeat > 30 ||
        !["continue","stop"].includes(p.onMismatch)) throw new Error();
    for (const step of p.steps) {
      if (typeof step.prompt !== "string" || !step.prompt.trim() || typeof step.expected !== "string" ||
          step.expected.length > 512 || new TextEncoder().encode(instruction(p,step)).length > 4096) throw new Error();
    }
    if (!p.sampling || typeof p.sampling !== "object" || Array.isArray(p.sampling)) throw new Error();
    for (const [key,value] of Object.entries(p.sampling)) {
      const field = [...$("sampling").querySelectorAll("[data-key]")].find(el => el.dataset.key === key);
      if (!field || (field.type === "number" ? !Number.isFinite(value) : typeof value !== "string")) throw new Error();
      const test = field.cloneNode(true);
      test.value = value;
      if (!test.value || !test.checkValidity()) throw new Error();
    }
  }
  function instruction(p,step) { return [p.brief,step.prompt].filter(Boolean).join("\n\n"); }
  $("exportPlan").onclick = () => downloadJson(plan(),"plan-nimagent.json");
  $("importPlan").onclick = () => $("planFile").click();
  $("planFile").onchange = async () => {
    const file = $("planFile").files[0];
    $("planFile").value = "";
    if (!file) return;
    try {
      if (file.size > 131072) throw new Error();
      const p = JSON.parse(await file.text());
      if (batch) return;
      validate(p);
      $("brief").value = p.brief;
      $("repeat").value = p.repeat;
      $("onMismatch").value = p.onMismatch;
      $("steps").replaceChildren();
      for (const step of p.steps) addStep(step.prompt,step.expected);
      for (const field of $("sampling").querySelectorAll("[data-key]")) field.value = p.sampling[field.dataset.key] ?? "";
      error("");
    } catch {error("Plan invalide ou incompatible avec les limites du modèle.");}
  };
  function end(message) {
    if (!batch) return;
    batch = null;
    say(message);
    ctx.ui();
  }
  function advance() {
    if (!batch || cancelled) return;
    const step = batch.queue[results.length];
    if (!step) {end("Série terminée."); return;}
    say("Tour " + (results.length+1) + " sur " + batch.queue.length + " en cours…");
    ctx.send(instruction(batch.plan,step),batch.plan.sampling);
  }
  $("planForm").onsubmit = event => {
    event.preventDefault();
    if (batch || $("startTests").disabled || !limits) return;
    const p = plan();
    try { validate(p); }
    catch { error("Vérifiez les consignes, les limites du modèle et la longueur du plan (30 tours, 4 096 octets par envoi)."); return; }
    const state = ctx.state();
    const total = p.repeat * p.steps.length;
    if (!confirm("Lancer " + total + " tour(s) sur " + state.agent + " avec " + state.model +
      " ? Le fournisseur peut facturer les appels et les outils autorisés peuvent agir.")) return;
    error("");
    last = {...state,plan:p,startedAt:new Date().toISOString(),defaults:limits};
    batch = {plan:p,queue:Array.from({length:p.repeat},() => p.steps).flat(),request:null};
    results = [];
    cancelled = false;
    $("results").replaceChildren();
    $("exportResults").disabled = true;
    ctx.ui();
    advance();
  };
  $("stopTests").onclick = () => {
    cancelled = true;
    say("Arrêt demandé. Attente du reçu du tour en cours…");
    if (batch.request == null) end("Série arrêtée."); else ctx.stop();
  };
  $("exportResults").onclick = () => {
    if (last && last.recording !== "anonymous") downloadJson({...last,results},"calibration-" + last.agent + ".json");
  };
  return {
    get running(){return !!batch;},configure,end,
    accepted(id){ if (batch) batch.request = id; },
    sync(locked,anonymous) {
      for (const el of $("planForm").elements) {
        if (el.id !== "stopTests") el.disabled = locked;
      }
      $("stopTests").hidden = !batch;
      $("stopTests").disabled = cancelled || !batch?.request;
      $("exportResults").disabled = !results.length || anonymous || last?.recording === "anonymous" || !!batch;
    },
    receipt(r) {
      if (!batch || batch.request !== r.request) return;
      batch.request = null;
      const step = batch.queue[results.length];
      const match = step.expected ? (r.text ?? "").includes(step.expected) : null;
      const ok = r.status === "rsCompleted" && !r.reconciliationRequired && !r.cancellationRequested;
      const verdict = !ok ? r.status : match === false ? "Écart" : match ? "Conforme" : "Terminé";
      const line = element("details","","result");
      const title = element("summary","Tour " + (results.length+1) + " · " + verdict + " · " +
        r.elapsedMs + " ms · " + (r.usage?.total != null ? r.usage.total + " jetons" : "Usage non fourni"));
      line.append(title,element("pre",r.text ?? r.status));
      $("results").append(line);
      results.push({turn:results.length+1,matched:match,...r});
      const matched = results.filter(row => row.matched === true).length;
      const judged = results.filter(row => row.matched !== null).length;
      const duration = results.reduce((sum,row) => sum + row.elapsedMs,0);
      if (cancelled || !ok || (match === false && batch.plan.onMismatch === "stop")) {
        end("Série interrompue au tour " + results.length + " · " + verdict);
      } else if (results.length === batch.queue.length) {
        end(results.length + " tours terminés · " + Math.round(duration/results.length) + " ms en moyenne" +
          (judged ? " · " + matched + "/" + judged + " critères satisfaits" : ""));
      } else {
        const current = batch;
        setTimeout(() => { if (batch === current) advance(); },100);
      }
    }
  };
}
