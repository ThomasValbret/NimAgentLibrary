"""Le rapport incorpore les sources vérifiées et la consigne effectivement lancée."""
from analyse import ROOT,GOAL,csvdata,digest,read
import zipfile
def num(x,n=4):return f'{float(x):.{n}f}'.replace('.',',')
def name(x):return {'luna':'Luna','deep':'DeepSeek'}[x]
def table(head,rows):
    def row(r):return '| '+' | '.join(map(str,r))+' |\n'
    return row(head)+row(['---']*len(head))+''.join(row(r) for r in rows)

def report():
    rows=csvdata('mesures.csv')
    prices=csvdata('comparaison.csv')
    intro=(ROOT/'evaluation/constats.txt').read_text()
    pairs=table(['Modèle','Harnais','Essais','Notes /100','Règles /36','USD cumulés','Points/USD','Durée moyenne (s)','Réponses','Arrêts coût'],
        [(name(r['modèle']),r['agent'],r['essais'],r['notes'],r['règles'],num(r['usd'],5),num(r['points_par_usd'],1),num(r['durée_moyenne'],1),r['appels'],r['plafond']) for r in prices])
    out=intro.replace('<!-- TABLE -->',pairs)
    out+="""
## Consigne exacte et conditions d'exécution

```text
"""+GOAL+"""
```

Le lanceur transmet une ligne JSON sur l'entrée standard du binaire. Elle contient le champ `goal` ci-dessus, les coordonnées du relais local et le nom du modèle verrouillé, un jeton éphémère, le chemin du référentiel, les quatre chemins éditables, l'exécutable Python et les arguments de la commande de vérification. Le fichier `entree.json` de chaque archive reprend ces paramètres hors jeton. L'unique appel `agent.runSync(h.goal)` crée la mission. Le rôle codeur et les modules du SDK fournissent ensuite les instructions, les schémas de fonctions, le catalogue, les documents et l'historique. La réapparition de l'objectif dans les messages suivants provient du constructeur de contexte. Aucun message de suivi, réponse humaine, réinjection des contrôles ou reprise d'essai.

Les agents ont 23 ou 24 lignes chacun. Les 16 ou 17 premières vont jusqu'à `newAgent`. Le reste active la capture du SDK, lance l'agent et exporte les pièces de la session. Le code local se limite au décodage de l'entrée, à la décision d'autorisation du shell dans le bac isolé, au branchement du collecteur sur le magasin de captures du SDK et à la sérialisation des sorties. Les changements entre variantes tiennent dans les options et modules. Le profil de rôle configuré par `roleConfig` utilise `maxSteps: 0` pour lever le plafond de tours. `enableTracing: false` laisse désactivé le flux de débogage générique. Les événements JSONL, reçus de tentatives, corps HTTP et enregistrements de session sont collectés séparément. La sortie du shell complète se trouve dans la session, parfois dans un artefact, tandis que le modèle peut en recevoir un extrait.

Les réglages `security = false` et d'autorisation du shell sont réservés au bac de cette expérience. L'hôte confine chaque copie avec un UID distinct, Bubblewrap, des espaces de noms privés et des protections du processus de l'agent. Le projet est inscriptible. Les journaux sortent par des tubes en écriture seule, les tests cachés restent sur l'hôte. Le trafic du fournisseur passe par le seul relais sur la boucle locale. Il comptabilise et réserve le coût, place l'authentification distante et transmet le corps sans modification. Les requêtes n'offrent que des fonctions SDK. L'hôte n'ajoute aucun outil au modèle. Aucune clé de fournisseur ne pénètre dans le bac.

## Pièces par essai

Le texte présente les sorties et les appels dans l'ordre. L'archive conserve aussi les demandes exactes avec leur contexte, les réponses, le journal, la session, ses artefacts, les paramètres publics, les montants et le projet final. La colonne « règles » mesure les contrôles métier, « tests » le nombre de tests ajoutés détectés, « cible » la capacité de ces tests à distinguer le rendu du code initial. Le statut rapporte la décision du runtime.

"""
    out+=table(['Essai','Modèle','Harnais','Note','Règles','Tests','Cible','Statut','USD','Pièces'],
        [(r['id'],name(r['modèle']),r['agent'],r['qualité'],r['règles'],r['tests'],'oui' if r['régression']=='1' else 'non',r['état'],num(r['usd'],6),
        ' · '.join(f'[{k}]({path}/{r["id"]}.{ext})' for k,path,ext in [('Texte','echanges','txt'),('ZIP','echanges','zip'),('Note','notes','json'),('SDK','lectures','json')])) for r in rows])
    out+="""
## Vérifier et reproduire sans dépense

- [Protocole avant lancement](PROTOCOLE.md), [plan Omnitest](.omnitest.json), [lanceur](campagne.py), [isolation](isolation.py), [comptage](guichet.py), [corpus](corpus.py), [documents](docs-produit), [correcteur](noter.py) et [contrat](qa/contrat.py).
- [Sources figées avant la série réelle](preuves/gel.zip), [empreintes des sources](SOURCES.sha256), [empreintes des exécutables](BINAIRES.sha256), [préparation et simulations](preuves/preparation.zip) et [empreintes des archives, des sources, des transcriptions et de la consigne](echanges/index.json). Le gel correspond au commit local `d643da306fb134635af62bb5ad815e1a15afe189`. Les exécutables compilés avec la bibliothèque sont remplacés par leurs empreintes. Les secrets, autorisations privées du lanceur, métadonnées Git et caches d'exécution sont exclus.
- [Comparaisons](comparaison.csv), [mesures par essai](mesures.csv), [tentatives](tours.csv) et [actions](actions.csv). Le lecteur [escale.html](escale.html) s'ouvre localement après téléchargement. Il restitue chaque tour et son contexte à partir des captures. Les données de la session restent la source de référence pour les artefacts.
- Trois répétitions techniques de 16 cas chacune utilisent des réponses HTTP simulées. Les 48 cas contrôlent le transport et l'isolation. Seule la dernière série de 16 reproduit la configuration finale. Les sources intermédiaires sont dans l'archive de préparation. La fenêtre de contexte explicite de 131 072 jetons a été conservée pour la série réelle. Les 240 paires de corps simulés sont comparées octet par octet. Ces cas techniques n'entrent dans aucune note.
- Le lancement réel a utilisé [Omnitest 0.7.2](preuves/omnitest.json) avec `--offline --no-publish` pour séparer la synchronisation Git des accès aux modèles. L'identifiant du lancement est `run-20270102T072651-034fe0df2ef9ce20`. Les copies d'évaluation sont fabriquées après la fermeture du dernier essai. La correction exécute uniquement les chemins du mandat dans un bac séparé. Le [lecteur Nim](recette/relire.nim) est un outil d'analyse hors ligne distinct des agents. Il utilise les diagnostics, le rejeu historique, la validation, les reçus et les observateurs du SDK.

Depuis la racine d'Escale, avec Python 3, Git, Bubblewrap et les espaces de noms autorisés, ces commandes contrôlent les archives et rejouent les tests d'acceptation. Pour recalculer également les diagnostics du SDK, exécuter au préalable `SDK=/chemin/vers/NimAgentLibrary bash build.sh` avec Nim 2.4.2 et la révision indiquée dans le protocole. Sans cette compilation, les diagnostics enregistrés servent de référence. Le contrôle final du lecteur demande Chromium et Playwright.

```sh
sha256sum -c SOURCES.sha256
python3 -B evaluation/analyse.py
python3 -B evaluation/inspection.py
python3 -B evaluation/complement.py
python3 -B evaluation/visualiser.py
python3 -B evaluation/rapport.py
python3 -B evaluation/test_lecteur.py
```

Pour reproduire séparément la simulation E72, après compilation du SDK et des huit agents, lancer `bash evaluation/build_control.sh` puis `python3 -B evaluation/rejouer.py` sur un hôte Linux isolé disposant de Bubblewrap, libseccomp, des UID libres 49300 à 49303 et des droits de configuration des espaces de noms et cgroups v2. Le script régénère les preuves simulées dans la copie de travail. Les horodatages et identifiants de session peuvent changer.

## Code intégral des huit agents évalués en ligne
"""
    with zipfile.ZipFile(ROOT/'preuves/gel.zip') as z:
        assert GOAL==z.read('mission.txt').decode().strip()
        paths=list(sorted((ROOT/'agents').glob('*.nim')))
        assert len(paths)==8
        index={v['id']:v for v in read(ROOT/'echanges/index.json')}
        for path in paths:
            src=path.read_bytes()
            assert src==z.read('agents/'+path.name)
            cases=[r['id'] for r in rows if path.stem==r['agent']+'_'+r['modèle']]
            assert len(cases)==2 and len(src.splitlines()) in (23,24)
            for k in cases:
                assert index[k]['objectif']==digest(GOAL.encode()) and index[k]['source']==digest(src)
                with zipfile.ZipFile(ROOT/'echanges'/(k+'.zip')) as a:
                    import json
                    assert json.loads(a.read('entree.json'))['goal']==GOAL
            out+='\n### ['+path.name+'](agents/'+path.name+') · '+' et '.join(cases)+'\n\n```nim\n'+src.decode()+'```\n'
    test=ROOT/'recette/rapport_deep.nim'
    assert test.read_text()==(ROOT/'agents/effort_deep.nim').read_text().replace('{ecReadHints}', '{ecReadHints, ecStagnationReport}')
    for r in csvdata('simulation.csv'):
        path=test if r['agent']=='rapport_deep' else ROOT/'agents'/(r['agent']+'.nim')
        assert digest(path.read_bytes())==r['source']
    out+='\n## Code du témoin supplémentaire réservé au rejeu hors ligne\n\n[rapport_deep.nim](recette/rapport_deep.nim)\n\n'+chr(96)*3+'nim\n'+test.read_text()+chr(96)*3+'\n'
    return out

if __name__=='__main__':(ROOT/'README.md').write_text(report())
