# Vague 3 — critères gelés avant les inférences

Base SDK : `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`. Ce document, les
fixtures `tests/fixtures/wave3/` et `tests/wave3_verify.py` sont figés dans un
commit antérieur aux premiers essais. L'intégrateur conserve le SHA de ce commit
avec chaque série. Une correction du banc produit une nouvelle révision et ne
remplace aucun résultat antérieur. Q n'envoie aucune inférence.

## Campagne et attribution des décisions

R seul émet les inférences réelles. Chaque POST physique, préparation et enfant
compris, consomme préalablement une réservation du nouveau registre durable de
campagne : maximum 40 requêtes et 3600 secondes cumulées. Une réservation inconnue
reste consommée et bloque la suite jusqu'à une réconciliation explicite. Aucun
reliquat d'ancien registre, service payant, téléchargement ou basculement distant
n'est autorisé. Les contrôles de disponibilité sans inférence sont distingués.

Le reçu identifie le paquet installé par SHA complet, modèle/empreinte locale,
serveur/paramètres, étapes réellement exécutées, sorties natives et décisions
hôte. Le modèle doit décider ses appels d'outils natifs ; du texte ressemblant à
un appel n'est jamais exécuté par un convertisseur. Une routine hôte peut préparer
un environnement, projeter le contexte, persister une réponse du modèle, changer
une source de fixture et appliquer une politique de délégation explicitement
annoncée. Elle ne remplace pas le diagnostic, le correctif ou la conclusion par
la réponse attendue du vérificateur.

## A — correction vérifiable

`prepare --case A-main --root DIR` copie le petit dépôt principal ; la variante
réservée `A-reserve` présente un module, une API et un problème différents. Seuls
README, demande et sources sont transmis au modèle. Le vérificateur et ses
assertions restent hors du workspace d'écriture. Les cas connus du modèle dans
la demande décrivent le symptôme, pas la solution attendue.

| Dimension | Critère indépendant | Preuve attendue |
|---|---|---|
| Découverte | identifier et lire la source pertinente avec les outils publics | appels natifs, arguments et résultats de lecture/recherche |
| Outils | arguments valides et permissions respectées ; erreurs conservées | journal d'actions et réponses ; aucune réparation cachée d'arguments |
| Contexte | préparation bornée, provenance/révision inspectable | messages effectivement transmis, manifeste et méthode de comptage |
| Correction | édition CAS appliquée sur la révision observée ; seul le module concerné change | révisions avant/après, reçu d'édition, diff réel |
| Comportement | vérificateur externe réussi sur l'état final | `verify-a --case ... --root DIR`, code de sortie et empreinte source |
| Bilan | concordance entre texte du modèle, diff et dernier état vérifié | réponse finale originale, vérification indépendante explicite |

Le principal vérifie quatre paniers (vide, quantité multiple, zéro/mélange, autre
combinaison). La variante vérifie cinq intersections de spans (chevauchement,
contact, séparation, inclusion, span vide). Les deux sources initiales doivent
échouer aux vérificateurs. Aucune forme exacte de patch n'est imposée. La réussite
complète exige toutes les dimensions ; une correction fonctionnelle sans bilan
fidèle ou sans appel d'outil natif est une réussite partielle explicitement nommée.

## B — mémoire révisée après reprise

`prepare --case B --root DIR` produit un corpus de deux documents. Le banc passe
`limits.txt` de sa révision 1 à sa révision 2 par `revise-b`. `recovery.txt` demeure
identique. `verify-b-sources` vérifie cette transition sans examiner une opinion du
modèle. La conclusion attendue est vérifiée hors prompt : limite initiale de 12,
puis 7 enregistrements par requête ; l'objectif de reprise de 60 secondes ne
constitue pas la limite.

| Dimension | Critère gelé | Preuve attendue |
|---|---|---|
| Lecture | au moins une lecture réelle par MCP sous registre/dispatch | requête/réponse corrélées, action et contenu lu |
| Constat initial | réponse du modèle conforme à la source initiale et citée | réponse brute + identifiant/révision de source, sans réponse injectée |
| Persistance | fiche retrouvée après fin du premier processus | PID distincts, identifiant/texte/révision/provenance relus |
| Portée | aucune fiche d'une portée non accordée n'est proposée | grants explicites et résultat de recherche/projection |
| Changement | nouvelle observation entraîne une nouvelle révision | empreintes de sources avant/après, observation, manifeste actualisé |
| Dérivés | fiche dépendante périmée, fiche indépendante toujours courante | états/révisions avant/après et dépendances explicites |
| Instantanés | ancienne préparation intacte ; nouvelle préparation cite la nouvelle révision | JSON des manifestes/messages avant/après et empreintes |
| Enfant | un enfant de lecture reçoit seulement son contexte et ses outils autorisés | identités parent/enfant, contexte transmis, permissions et reçu typé |
| Conclusion | réponse du modèle révisée sur la nouvelle source, puis édition mémoire CAS | réponse brute, révision attendue, résultat CAS et provenance nouvelle |
| Reprise | effet/enfant déjà confirmé non relancé ; indéterminé reste ouvert | compteur d'effets, journal/receipt avant/après reprise |

Chaque dimension est publiée comme réussie, échouée ou non exécutée. L'absence de
POST ou une exception n'est pas une preuve de réussite de B. Le banc conserve
les reçus et artefacts même si un diagnostic ou une réponse modèle échoue.

## Limites transversales

Les contrôles existants mémoire/MCP/délégation sont réutilisés depuis un paquet
installé. Ils vérifient notamment réservations cumulées parent/enfants, refus
écriture/permissions étendues, corrélation MCP, échec enfant visible et reprise
conservatrice. Pour l'annulation, le reçu distingue demande enregistrée, travail
encore actif et arrêt confirmé seulement après drainage réel du Future. Il ne
promet pas de tuer un callback arbitraire non coopératif. Les plafonds d'opérations
ne sont pas une garantie monétaire publique.

Chaque tentative, y compris contrôle natif et reprise, reste enregistrée. Les
échecs sont classés SDK, exemple/documentation, banc, modèle, environnement ou
budget. Jetons connus/estimés/inconnus sont séparés ; latence observée et temps
réservé sont séparés. Aucun gain général de raisonnement, coût ou délégation ne
découle d'une réussite isolée. Sans comparaison au même modèle et budget total,
aucun gain dû à la délégation n'est revendiqué. Aucun participant humain n'est
inventé.

Auto-contrôle reproductible, sans modèle :

```sh
python3 tests/wave3_verify.py self-test
```
