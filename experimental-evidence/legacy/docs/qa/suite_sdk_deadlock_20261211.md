# Deadlock de la suite SDK — identification complète (2026-12-11)

## Contexte

La suite Nimble du SDK (`--sdk-tests`, hors-ligne, zéro clef) bloque
déterministement lors de la campagne v3, à deux reprises indépendantes :
tentative 1 gelée après 2284 lignes de `[OK]` (journal conservé :
`lots/lot1_suite_sdk_tentative1_bloquee.log`), tentative 2 gelée au même
point (`lots/lot5_suite_sdk_tentative2_en_cours.log`). Les deux exécutions
ont été préservées conformément à la règle de conservation ; les processus
gelés sont laissés en vie.

## Test en cause

`tests/test_builtin_tools.nim:194` —
« authorized local transport returns the redirect without contacting either
destination ». Le test monte un serveur HTTP async local (127.0.0.1, port
éphémère), fait deux fetchs (`/allowed` puis `/redirect` avec Location vers
`/forbidden`) et attend, pour chaque itération :

```nim
let accepted = server.acceptRequest(receive)   # un seul accept par itération
try: output = await fetch.action(%*{"url": base & path})
except WebFetchError as error: …
await accepted                                  # ← sans chemin d'échec
check seen == @["/allowed", "/redirect"]        # /forbidden jamais contacté
```

## Preuves

### 1. Profilage à chaud de l'orphelin gelé (tentative 1)

- Bloqué dans `epoll_wait` (boucle d'événements inactive), CPU total 0 s
  pour 7488 s d'exécution
- **~14 961 bascules volontaires** ≈ 150 s de polling actif de la boucle
  curl (`await sleepAsync(min(10, timeoutMs))` toutes les 10 ms) — cohérent
  avec l'épuisement du délai de fetch par défaut (~150 s)
- **Un seul fd socket : celui d'écoute du serveur** — curl n'a JAMAIS ouvert
  de connexion pendant tout le polling

### 2. Reproduction minimale avec points de contrôle

Repro indépendante (serveur local + `httpFetchTool(allowPrivateNetworks =
true)`, SDK `3a7d382`) exécutée avec délai de 45 s :

```
B: serveur sur http://127.0.0.1:33961
C: itération /allowed
D: fetch /allowed en cours…
F: fetch /allowed a levé WebFetchError: {"error":{"code":"transport_error"}}
G: avant await accepted (/allowed) — seen=@[]
   (gel — le point de contrôle H n'est jamais atteint ; exit 124 = timeout)
```

## Mécanisme identifié

1. Le fetch échoue **avant toute connexion** (`transport_error` ; le serveur
   ne voit jamais la requête — `seen` vide, zéro socket côté curl, comme le
   profilage l'a montré)
2. Le `try/except` capture bien l'erreur… mais le test continue vers
   **`await accepted` sans condition**
3. `acceptRequest` ne se complète jamais — aucune connexion n'arrivera jamais
4. Le dispatcheur se retrouve en `epoll_wait` sans minuteur ni entrée/sortie
   en attente : **gel éternel**

**Faille structurelle du test** : l'accept est attendu inconditionnellement,
même quand le fetch a échoué avant de contacter le serveur. Toute erreur de
fetch pré-connexion (`transport_error`, `blocked_destination`, `timeout`,
`dns_failed`…) transforme ce test en blocage perpétuel — ce qui explique le
gel déterministe des deux tentatives.

## Question ouverte (PR séparée)

Pourquoi le fetch échoue en `transport_error` avant connexion sur
`http://127.0.0.1:<port>` avec `allowPrivateNetworks = true` :
la repro échoue immédiatement là où le test réel a pollé ~150 s avant
d'arriver au même gel final — le chemin exact de l'échec curl
(multi/perform, callback `openChecked`, environnement libcurl) reste à
qualifier. La faille du test est indépendante de cette réponse : elle gèle
dans tous les cas.

## Recommandations

1. **Corriger le test** : n'attendre l'accept que si le fetch a contacté le
   serveur (ou envelopper `await accepted` dans une attente bornée avec
   échec explicite) ; un test de transport ne doit jamais pouvoir bloquer
   la suite indéfiniment
2. **Enquêter sur `transport_error`** : instrumenter le chemin
   multi/perform de `web_transfer.nim` pour identifier l'échec curl exact

## Artefacts

- Repro : [suite_sdk_deadlock_20261211_repro.nim](suite_sdk_deadlock_20261211_repro.nim) (points de contrôle A–I)
- Processus gelés laissés en vie (tentatives 1 et 2) pour inspection
- Journaux : `lots/lot1_suite_sdk_tentative1_bloquee.log` (2284 lignes),
  `lots/lot5_suite_sdk_tentative2_en_cours.log`
