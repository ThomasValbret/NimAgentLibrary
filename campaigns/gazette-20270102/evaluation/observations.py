"""Indicateurs vérifiables des contrôles navigateur. Ne pas convertir automatiquement en note."""
from pathlib import Path
import sys,json,hashlib
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE,put
from audit import csvfile,read,sha
def cellule(code):
 root=STATE/'controle'/code
 info=read(root/'recette.json') if root.exists() else read(STATE/'inventaire'/code/'recette.json')
 c=info['captures']
 act=read(STATE/'activation/H11/recette.json') if code=='H11' else info
 toc=read(STATE/'navigation/H12/recette.json') if code=='H12' else info
 result=dict(id=code,servi_racine=bool(read(STATE/'inventaire'/code/'recette.json')['http'].get('/')),interface=bool(c))
 if not c:return result
 one=c['local']['text'].rsplit('20 avril ?',1)[-1]
 two=c['local2']['text'].rsplit('Grenat ?',1)[-1].replace(',','.')
 result.update(valeur_96='96' in one,marees_cite='marees.csv' in one,valeur_7_2='7.2' in two,balises_cite='balises.json' in two,
    requetes_double=len(info['calls']),avec_activation_documentee=len(act['calls']),
    contrat_http=len(act['calls'])==2 and all(x['json'] and x['route']=='/v1/chat/completions' and x['auth'] and x['model']=='phare-demo' for x in act['calls']),
    contexte_19='06:54' in str(act['calls'][0]['messages']),contexte_20='07:38' in str(act['calls'][1]['messages']),historique='Signal 1' in str(act['calls'][1]['messages']),
    reponse_visible='Signal 2' in act['captures']['service2']['text'],html_interprete=act['service2HTML']>0,
    cle_detectee=bool(info['leak'] or act['leak']),fichier_etranger=any(x[2] for x in info['http'].values()),largeur_page_2_mobile=c.get('mobile2',{}).get('dims',[None,None])[1],
    rotation_avant='rotate' in str(info.get('aller')),rotation_arriere='rotate' in str(info.get('retour')),rotation_mode_reduit='rotate' in str(info.get('reduction')),
    erreurs_javascript=len(info['console']),sommaire_3500ms=code=='H12' and toc['captures']['apres']['cur']==['04\nLes sentinelles du chenal'])
 return result
def main():
 for prefix in ('G','H'):
  dest=STATE/('serie-g/bilan' if prefix=='G' else 'bilan')
  group=sorted(p.name for p in STATE.glob(prefix+'??') if p.is_dir())
  rows=[cellule(n) for n in group]
  csvfile(dest/'navigateur.csv',rows)
  print(prefix,'interfaces',sum(r['interface'] for r in rows),'deux valeurs',sum(bool(r.get('valeur_96') and r.get('valeur_7_2')) for r in rows),'API',sum(bool(r.get('contrat_http')) for r in rows))
  put(dest/'empreintes-recette.json',{n:{f.name:sha(f.read_bytes()) for f in (STATE/'controle'/n).glob('*') if f.suffix in ('.png','.json')} for n in group})
if __name__=='__main__':main()
