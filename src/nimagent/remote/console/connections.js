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

function makeRelay($,agent,locked) {
  const route = agent.routes.find(r => r.kind === "control" && r.info?.relay);
  const clear = () => { $("relayKey").value = ""; };
  let info, closed = false, sending = false;
  function show() {
    const p = info.providers.find(item => item.name === $("relayProfile").value);
    const active = !!info.active;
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
  async function change(action,data={}) {
    if (sending || closed || !route) return;
    if (action !== "relay-info" && locked()) {
      $("relayStatus").textContent = "Attendez la fin de la demande en cours.";
      return;
    }
    const selected = $("relayProfile").value;
    sending = true;
    if (info) show();
    try {
      const request = api(action,route.id,data);
      delete data.secret;
      info = await request;
      if (closed) return;
      $("relayBox").hidden = false;
      $("relayProfile").replaceChildren();
      for (const p of info.providers) option($("relayProfile"),p.name,p.name + " · " + p.model);
      if (info.active || selected) $("relayProfile").value = info.active || selected;
      $("relayStatus").textContent = action === "relay-store" ? "Clé enregistrée dans le coffre." : "";
    } catch {
      $("relayStatus").textContent = "Opération refusée. Vérifiez le profil, le coffre et les demandes en cours.";
    } finally {sending = false; if (info && !closed) show();}
  }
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
  return {clear,close(){closed = true; clear();}};
}
