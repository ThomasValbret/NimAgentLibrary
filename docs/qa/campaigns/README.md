# Campagnes NimAgent : protocole v3 (2026-12-09)

La priorité est une campagne large, espacée, préqualifiée hors ligne, plutôt
que des relances payantes après chaque PR. Les preuves v1/v2 restent
immuables (schémas versionnés à côté). V3 nécessite le SDK avec la PR #178
ou une révision ultérieure compatible. Aucun fallback de compilation sur
les options cognitives : le harnais doit échouer à construire si le
contrat requis n'est pas disponible.

## Ablation et précontrôle

| Bras | Méthode | Vérification | Métacognition | Calcul | Finalisation | Postures |
|---|---|---|---|---|---|---|
| A baseline | aucune | non | non | non | non | non |
| B reviewOnly | direct neutre | oui | non | non | non | non |
| C cognition | sélection normale | oui | non | non | non | non |
| D executive | sélection normale | oui | oui | admission adaptative | bornée | bornées |

Chaque construction vérifie les valeurs effectives de la politique et
l'enregistrement de cognitiveCompute avant toute inférence. `--preflight`
utilise un provider local sans appel ; les runs revérifient avant départ et
détectent une contamination B/C dans les traces. Aucun `when compiles`
sur les champs d'ablation. Un écart rend le run NOT_QUALIFIED et ne change
jamais les verdicts historiques.

## Matrice étendue

38 scénarios catalogués, 30 exécutables (28 comparables A/B/C/D, C1/C2
baseline seulement). Les 11 cas v2 sont conservés ; nouveaux A4, C2, D2,
X1, K2, K3-K13, M2, R3/R4. Les neuf calculs ont chacun un cas avec input
structuré et oracle métier indépendant ; en D on vérifie aussi l'appel et
son reçu non authentifiant. M2 réouvre la mémoire durable avec trois
sessions fraîches dans le même processus, correction et cloisonnement.
X1 teste la sélection multi-axes et les scopes, pas une compaction effective.
K2 induit des répétitions et un changement d'outil, sans revendiquer une
découverte autonome de la stratégie. K12 teste le bilan au dernier pas :
une lecture effective, code exact, D sans outils au dernier tour et état
suspendu (pas de réussite métier certifiée) ; A/B/C conservent leur fin
ordinaire. Les verdicts d'achèvement sont spécifiques à ce contrat et ne
sont pas un classement de la qualité métier. K13 vérifie la transition
investigation → revue après une lecture réelle de fixture, la stabilité du
rôle hôte, du fournisseur et de la session, ainsi que deux réservations
seulement. Le polymorphisme est désactivé explicitement dans A/B/C. R3/R4 utilisent des sources contrôlées
mais de vrais appels modèle, y compris le modèle de recherche. Ce n'est
pas une qualification d'Internet. R1/R2 réels, M1 cross-process live,
D1 code compilé en sandbox, I1, N1, O1, P1 restent PLANNED ; compléter
les lanes natives/hors ligne séparément plutôt que feindre un oracle live.
M2 répartit les plafonds de sends/posts sur ses trois agents.

## Une seule exécution de campagne

Le driver `tests/campaigns/run_campaign.py` compile le consommateur
contre un checkout SDK séparé, fige les SHA, exécute les oracles et
précontrôles, prépare la matrice dans des ordres ABCD/BCDA/CDAB/DABC,
puis exige explicitement `--execute --max-runs N --max-posts N`.
Sans execute, aucune inférence ; la planification donne le nombre de
runs et la somme conservatrice des plafonds de POST. Une campagne
complète à quatre répétitions et trois modèles représente 1368 runs.
Le plafond de POST est une borne de planification, pas un prix ni une
facture. Conserver les limites fournisseur de compte en plus.

Exemple depuis la branche QA, checkout SDK distinct et propre :

```sh
python3 tests/campaigns/run_campaign.py --sdk-dir /opt/NimAgentLibrary --output /tmp/qa-v3 --repeats 4
# Après vérification du plan et choix explicite des plafonds :
python3 tests/campaigns/run_campaign.py --sdk-dir /opt/NimAgentLibrary --output /tmp/qa-v3 --repeats 4 --execute --max-runs 1368 --max-posts 20000
```

Le plan fixe les modèles (par défaut gpt-4.1-mini, gpt-4.1, gpt-6-luna),
les cas, les bras, les répétitions et révisions. Un répertoire ayant déjà
un reçu n'est jamais rejoué automatiquement ; une tentative interrompue
sans reçu bloque sa reprise automatique. `--sdk-tests` exécute aussi
la suite Nimble du SDK sans clés API, séparément des résultats live.
Les suites natives peuvent nécessiter les dépendances de leur plateforme.
Ne pas effectuer des appels réels pour qualifier une régression déterministe.

V3 conserve les dimensions métier/format/achèvement/autorité/couverture/
efficacité/sélection/isolation. Les journaux sont exportés en JSONL réel,
expurgés avant sérialisation ; les reçus et tentatives sont également
expurgés. Le validateur de traces reste hors ligne. Captures privées,
inspection manuelle et scan des secrets avant toute publication.
Les corps HTTP bruts ne sont pas inclus. Les tests live restent
explicitement payants et opt-in.

## Historique v2 (conservé pour interprétation)

Les deux campagnes de 279 runs au SDK ae914bb ont montré une contamination
des bras B/C par cognitiveCompute et la métacognition ; voir
[rapport initial](../campagne_v2_tri_modele_20261209.md) et
[rejeu avec capture](../campagne_v2_capture_20261209.md).
Ne pas comparer directement les verdicts v3 aux verdicts v2 : les bras
et la matrice changent. Les limites de qualification du v2, son protocole
et ses preuves restent accessibles dans l'historique Git (747bbe7).

[Protocole historique v2](protocol.v2.md).

## Historique v3

- **Campagne v3 du 2026-12-11** (banc 071823c, SDK main 3a7d382, 1368 runs :
  4 répétitions × 3 modèles × 4 bras, ordres ABCD/BCDA/CDAB/DABC) :
  modèles au coude-à-coude — gpt-4.1 332/456, gpt-4.1-mini 334/456,
  gpt-6-luna 330/456 (72–73 %) — la v3 nivelle les écarts révélés par la
  v2. 1464 traces revalidées, 0 échec. Échecs concentrés sur les cas
  exigeants (R3 48, K10 43, K8 36, X1 32) ; C2 échoue 12/12 (oracle v3 à
  documenter côté mainteneur). Interruption de session à 1167/1368 :
  run en vol archivé intact, reprise des 201 manquants uniquement.
  1,71 M tokens (clef section NimAgentLibrary). Expurgation vérifiée.
  [campagne_v3_tri_modele_20261211](../campagne_v3_tri_modele_20261211.md)
  · [evidence](../campagne_v3_tri_modele_20261211/).

