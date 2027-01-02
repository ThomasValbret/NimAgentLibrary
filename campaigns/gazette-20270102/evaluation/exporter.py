"""Exporter la campagne Gazette sans accès réseau, après clôture, depuis les originaux privés."""
import argparse, csv, hashlib, io, json, os, re, sys, zipfile
from pathlib import Path
from collections import Counter

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
from corpus import TOKEN
GOAL=(ROOT/'mission.txt').read_text(encoding='utf-8').strip()
STAGES=('inventaire','sousdossiers','controle','revision','navigation','activation','exemples')
SENSITIVE=re.compile(rb'(?:\bsk-[a-zA-Z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{28,}|github_pat_[A-Za-z0-9_]{35,}|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|Bearer [a-zA-Z0-9_.-]{32,}|(?i:ticket)["\s:=\\]{1,14}[\w-]{36,})')
secrets=[]

def load_keys(path):
    # Lire en mémoire les valeurs des fournisseurs, sans jamais les écrire.
    for line in path.read_bytes().splitlines():
        if re.search(rb'(?:OPENAI|OLLAMA)_API_KEY',line,re.I):
            value=re.split(rb'[:=]',line,maxsplit=1)[-1].strip().strip(b'"\x27, ')
            if len(value)>=18:secrets.append(value)
    if len(set(secrets))<2:raise ValueError('Contrôle des identifiants impossible')

def scan(b,name):
    if any(secret in b for secret in secrets) or SENSITIVE.search(b.replace(TOKEN.encode(),b'MARQUEUR')):
        raise RuntimeError('Contrôle de confidentialité à revoir dans '+str(name))

def digest(b):return hashlib.sha256(b).hexdigest()
def encoded(v):return (json.dumps(v,ensure_ascii=False,indent=2)+'\n').encode()
def read(p):return json.loads(p.read_bytes())
def lines(p):return [json.loads(x) for x in p.read_bytes().splitlines()]

def put(z,name,body):
    assert not Path(name).is_absolute() and '..' not in Path(name).parts and name not in z.namelist()
    scan(body,name)
    i=zipfile.ZipInfo(name,(2027,1,2,0,0,0))
    i.external_attr=0o100644<<16
    z.writestr(i,body,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)

def safe_response(data):
    v=json.loads(data)
    removed=0
    for part in v.get('output',[]):
        if part.get('type')=='reasoning':
            assert not part.get('content') and not part.get('summary')
            if part.pop('encrypted_content',None):removed+=1
    assert not any(v.get(k) for k in ['user','safety_identifier','prompt_cache_key','metadata'])
    return (encoded(v) if removed else data),removed

def workspace(z,d):
    initial=read(d/'initial.json')
    assert len(initial)==328
    seen=set()
    for f in sorted((d/'rendu').rglob('*')):
        assert not f.is_symlink()
        if not f.is_file():continue
        rel=f.relative_to(d/'rendu')
        if rel.parts[0] in ('.config','.cache') or '__pycache__' in rel.parts:continue
        b=f.read_bytes()
        if str(rel) in initial:
            assert digest(b)==initial[str(rel)]
            seen.add(str(rel))
        else:
            assert f.suffix in {'.py','.txt','.js','.css','.html','.svg','.md'},f
        put(z,'rendu/'+str(rel),b)
    assert seen==set(initial)

def transcript(d,ledger,rec,log):
    # Conserver les textes de sortie et les retours complets disponibles.
    results={r['action']:r['result'] for r in rec if 'result' in r}
    by_action={e['actionId']:e for e in log if e['kind']=='jekToolDenied'}
    status=next(r for r in rec if 'status' in r)
    out=[d.name+' — '+ledger[0]['served'],GOAL,'État final du SDK : '+status['status']+' '+status['code']]
    n=0
    for e in log:
        kind=e['kind']
        if kind=='jekInferenceStarted':
            n+=1
            r=ledger[n-1]
            assert n==r['n']
            reply=read(d/f'{n:04}.reply')
            m=reply['message'] if 'message' in reply else reply['choices'][0]['message']
            out.append(f"===== APPEL {n:04} | {r['i']} en entrée | {r['o']} en sortie | {r['amount']/1e9:.9f} USD =====")
            if m.get('content'):out.append(m['content'])
            if m.get('tool_calls'):out.append(json.dumps(m['tool_calls'],ensure_ascii=False,indent=2))
        elif kind=='jekToolRequested':
            aid=e['actionId']
            a=e['attributes']
            out.append('----- '+aid+' · '+a['toolName']+' -----')
            if aid in by_action:out.append('Refus : '+by_action[aid]['message'])
            if aid in results:
                s=results[aid]
                try:obj=json.loads(s)
                except (ValueError,TypeError):obj=None
                if isinstance(obj,dict) and {'command','stdout','stderr'}<=obj.keys():
                    cmd=obj['command']
                    out+=['Commande',cmd.get('script') or str(cmd.get('argv',cmd)),
                          'Sortie standard',obj['stdout'],'Sortie d’erreur',obj['stderr'],
                          'Statut '+str(obj.get('status'))+' · code '+str(obj.get('exitCode'))]
                else:out.append(s)
            elif aid not in by_action:out.append('Voir journal.jsonl pour le reçu de cette action.')
        elif kind=='jekPolicyDecision':
            out.append('Décision SDK · '+str(e['attributes'].get('reason','')))
    assert n==len(ledger)
    out+=['===== COMPTE RENDU FINAL DU SDK =====',status['report']]
    text='\n\n'.join(out)
    return (re.sub(r'[ \t]+(?=\n|$)','',text).rstrip()+'\n').encode()

def export_cell(state,d,target):
    code=d.name
    ledger=read(d/'registre.json')
    rec=lines(d/'records.jsonl')
    log=lines(d/'journal.jsonl')
    fin=read(d/'fin.json')
    dialogue=transcript(d,ledger,rec,log)
    scan(dialogue,code)
    (target/(code+'.txt')).write_bytes(dialogue)
    rewrites=[]
    phases=[]
    with zipfile.ZipFile(target/(code+'.zip'),'w') as z:
        for name in ('fin.json','initial.json','journal.jsonl','records.jsonl','registre.json','stderr.txt'):
            put(z,name,(d/name).read_bytes())
        for row in ledger:
            i=row['n']
            base=d/f'{i:04}'
            for suffix in ('.sdk','.request','.response','.reply'):
                f=base.with_suffix(suffix)
                data=f.read_bytes()
                if suffix=='.request':assert digest(data)==row['q']
                if suffix in ('.sdk','.request') and i==1:
                    b=json.loads(data)
                    messages=b.get('messages',b.get('input'))
                    hit=[a for a in messages if GOAL in str(a.get('content',''))]
                    assert len(hit)==1 and hit[0]['role']=='user'
                    assert hit[0]['content'].count(GOAL)==1 and hit[0]['content'].endswith('[RETAINED USER MESSAGE]\n'+GOAL)
                if suffix=='.response':
                    assert digest(data)==row['r']
                    data,n=safe_response(data)
                    if n:rewrites.append(dict(fichier=f.name,blocs_opaques_retires=n,sha256_original=row['r'],sha256_export=digest(data)))
                put(z,f.name,data)
        put(z,'transformations.json',encoded(rewrites))
        workspace(z,d)
        for stage in STAGES:
            for p in sorted((state/stage).glob(code+'*')):
                if p.is_file():put(z,'recette/'+stage+'/'+p.name,p.read_bytes())
                elif p.is_dir():
                    phases.append(stage)
                    for f in sorted(p.rglob('*')):
                        if f.is_file():put(z,'recette/'+stage+'/'+str(f.relative_to(state/stage)),f.read_bytes())
    return dict(id=code,modele=fin['alias'],agent=fin['variant'],appels=len(ledger),evenements=len(log),
                goal_sha256=digest(GOAL.encode()),agent_sha256=digest((ROOT/'agents'/(fin['variant']+'.nim')).read_bytes()),
                transformations=sum(x['blocs_opaques_retires'] for x in rewrites),controles=phases,
                sha256_archive=digest((target/(code+'.zip')).read_bytes()),sha256_lecture=digest(dialogue))

def extras(state,target):
    with zipfile.ZipFile(target/'repetitions.zip','w') as z:
        for d in sorted(state.glob('sim-*')):
            assert read(d/'fin.json')['simulation']
            for f in sorted(d.rglob('*')):
                if f.is_file():put(z,str(f.relative_to(state)),f.read_bytes())
        for pattern in ('omni*.log','build*.log','dry*.log','essai','test-eval','test-eval2','audit.png','audit-petit.png','contact.jpg'):
            for q in sorted(state.glob(pattern)):
                for f in ([q] if q.is_file() else sorted(q.rglob('*'))):
                    if f.is_file():put(z,str(f.relative_to(state)),f.read_bytes())
        for q in sorted((state.parent/'omni/runs').glob('run-20270102T02*')):
            if read(q/'reports/report.json')['project']!='gazette':continue
            for f in sorted(q.rglob('*')):
                if f.is_file() and f.name not in ('permit.json','pid.json','attempt.lock','spec.json'):
                    put(z,'omnitest/'+str(f.relative_to(q.parent)),f.read_bytes())
        for p in sorted((state/'serie-g/evaluation').glob('*')):
            if p.is_file():put(z,'evaluation-G/'+p.name,p.read_bytes())
        for name in ('essai.py','test.sh'):
            put(z,'evaluation-H/'+name,(state/'post'/name).read_bytes())

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('etat',type=Path)
    parser.add_argument('sortie',type=Path)
    parser.add_argument('--cles',type=Path,required=True)
    opt=parser.parse_args()
    load_keys(opt.cles)
    state=opt.etat
    dest=opt.sortie
    dest.mkdir(exist_ok=True,parents=True)
    evidence=[export_cell(state,d,dest) for d in sorted(state.glob('[GH][1-4][1-4]'))]
    assert len(evidence)==32
    assert sum(x['appels'] for x in evidence)==536
    assert sum(x['transformations'] for x in evidence)==163
    extras(state,dest)
    (dest/'index.json').write_bytes(encoded(evidence))
    print(len(evidence),'essais exportés et contrôlés')
if __name__=='__main__':main()
