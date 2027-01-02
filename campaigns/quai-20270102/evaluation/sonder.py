"""Contrôle du nom qualifié dans la façade, sans construire de modèle."""
import pathlib,subprocess,re,sys,json,collections,tempfile
from pathlib import Path
out=Path(__file__).resolve().parents[1]/'preuves'
out.mkdir(exist_ok=True)
sdk=Path(sys.argv[1]).resolve()
def command(*args):return subprocess.check_output(args,cwd=sdk,text=True).strip()
assert command("git","rev-parse","HEAD")=="7d8af1aa3ead10208aec5b5240f386e64a3aacd9"
files=command('git','ls-files','src/*.nim').splitlines()
assert not command('git','status','--porcelain','--','src')
def name(f):return f.removeprefix('src/').removeprefix('nimagent/').removesuffix('.nim')
def symbols(f):
 t=(sdk/f).read_text()
 # Routine ou type/constante de tête. Ni opérateurs, ni champs d'objet.
 for i,l in enumerate(t.splitlines(),1):
  m=re.match(r'^(?: {0,2}(?:(?:proc|func|template|macro|converter|method|iterator|type|const|let|var) +|  ))([A-Za-z]\w*)\*\s*(?=[(\[={:])',l)
  if m and not re.match(r'^ +[A-Za-z]\w*\*\s*:',l):yield m[1],i
rows={name(f):dict(reversed(list(symbols(f)))) for f in files}
def norm(n):return n[:1]+n[1:].lower().replace('_','')
owners=collections.defaultdict(set)
for k,vs in rows.items():
 for v in vs:owners[norm(v)].add(k)
names=sorted({v for k,vs in rows.items() for v in vs if len(owners[norm(v)])==1})
# Le constructeur commun est sondé à part, sans attribution à un fichier.
shared=['newAgent']
probes={}
with tempfile.TemporaryDirectory() as tmp:
 tmp=Path(tmp)
 probe=tmp/'surface.nim'
 probe.write_text('import nimagent\n'+'\n'.join('when declared(nimagent.'+n+'):\n  static: echo "VU '+n+'"' for n in names+shared)+'\n')
 for label,flags in [('standard',[]),('extensions',['-d:withCli','-d:withRemote','-d:withDiagnostics']),('minimal',['-d:nimagentMinimal','-d:nimagentProfile:offline'])]:
  dep=tmp/label/'surface.deps'
  args=['nim','c','--compileOnly','--hints:off','--warnings:off','--path:'+str(sdk/'src'),'--genScript:on','--nimcache:'+str(tmp/label),'-d:ssl']+flags+[str(probe)]
  run=subprocess.run(args,cwd=tmp,capture_output=True,text=True)
  if run.returncode: print(run.stderr[:1600]);run.check_returncode()
  accepted=set(re.findall(r'^VU (\w+)$',run.stdout,re.M))
  dependencies=set(dep.read_text().splitlines())
  used=[name(f) for f in files if str(sdk/f) in dependencies]
  for k,vs in rows.items():
   if k not in used: accepted.difference_update(vs.keys()-set(shared))
  probes[label]={'shared':sorted(accepted&set(shared)),'flags':['-d:ssl']+flags,'visible':sorted(accepted-set(shared)),'dependencies':used}
  print(label,len(accepted-set(shared)),len(used),flush=True)
  if label=='standard':assert 'agent' in used and 'workspace/modules' in used and {'projectEditModule','documentaryModule','addContextSource'}<=accepted
data={'Nim':command('nim','--version').splitlines()[0],'tested':names,'symbols':rows,'profiles':probes}
(out/'surface.json').write_text(json.dumps(data,ensure_ascii=False,sort_keys=True,indent=1)+'\n')
