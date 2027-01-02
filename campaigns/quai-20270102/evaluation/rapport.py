"""Assembler le rapport, les tableaux et les sources figées."""
from pathlib import Path
import hashlib,csv,json
root=Path(__file__).resolve().parents[1]
def read(n):return (root/n).read_text()
def table(n):return list(csv.DictReader((root/n).open(encoding='utf-8-sig')))
def fr(n,d=3):return f'{float(n):.{d}f}'.replace('.',',')
def block(s,lang=''):
 return '\n'+chr(96)*3+lang+'\n'+s.rstrip()+'\n'+chr(96)*3+'\n'
def sha(n):return hashlib.sha256((root/n).read_bytes()).hexdigest()
runs=table('mesures.csv')
keep={r['id'] for r in table('frontières.csv') if r['non_dominé']=='1'}
a=[read('evaluation/analyse.md').replace('](../','](').strip(),'\n## Toutes les livraisons\n',
'Les montants sont en dollars hors taxes. La colonne métier vaut 72 points. La pastille ● repère les compromis non dominés dans chaque bloc. Un autre essai domine si son coût et sa qualité font au moins aussi bien sur les deux axes et strictement mieux sur au moins un. Un lien sur le numéro ouvre le dialogue, le lien ZIP donne le dossier de preuves.\n']
for m in ['luna','deep']:
 for tree in ['court','chargé']:
  name='Luna · medium' if m=='luna' else 'DeepSeek · Ollama'
  a+=['### '+name+' · environnement '+tree+'\n','| Essai | Harnais | Qualité /100 | Métier /72 | USD | Secondes | Appels reçus | Éditions SDK | Shell | Preuves |','|---|---|---:|---:|---:|---:|---:|---:|---:|---|']
  for r in sorted([q for q in runs if q['modèle']==m and q['arbre']==tree],key=lambda q:float(q['usd'])):
   i=r['id']
   a.append(f"| [{i}](echanges/{i}.txt) | {'● ' if i in keep else ''}{r['agent']} | {fr(r['qualité'],2)} | {fr(r['métier'],2)} | {fr(r['usd'],5)} | {fr(r['secondes'],1)} | {r['reçus']} | {r['éditions']} | {r['shell']} | [ZIP](echanges/{i}.zip) · [Note](notes/{i}.json) |")
  a.append('')
a.append(read('evaluation/methode.md').replace('](../','](').strip())
a+=['\n## Consigne exacte de la campagne\n',block(read('mission.txt')),'## Sources complètes\n',
'Chaque fichier se compile de façon autonome. La consigne et les oracles restent à l’extérieur du code. Les deux agents de canal n’ont reçu que « Affiche le mot quai. » avec une réponse simulée. La sortie du terminal est pilotée par la commande locale '+chr(96)+'/quit'+chr(96)+'.\n']
for name in ['temoin','plan','methodes','finalisation','progressif','declare','hashline','interface_cli','interface_tui']:
 f='agents/'+name+'.nim'
 a+=['### ['+name+'.nim]('+f+')\n','SHA-256 '+chr(96)+sha(f)+chr(96),block(read(f),'nim')]
a+=['### Deux variantes préparatoires de la deuxième répétition technique\n',
 'Avant de fournir une commande approuvée aux deux éditeurs, le premier jeu de 28 simulations ayant atteint le binaire utilisait les deux versions ci-dessous. Ces copies sont reconstituées en retirant l’ajout de la commande de vérification. Les binaires intermédiaires n’ont pas été conservés. Les autres répétitions après cet ajout et toutes les mesures payantes utilisent les sources répertoriées plus haut. La mission et sa transmission sont identiques.\n']
for name in ['declare','hashline']:
 s=read('agents/'+name+'.nim')
 s=s[:s.index('var args:')]+s[s.index('let edit ='):]
 a.append('#### '+name+' · préparation')
 a.append(block(s.replace('commands = @[check], ',''),'nim'))
(root/'README.md').write_text('\n'.join(a).strip()+'\n')
