from pathlib import Path
import io,sys,json,zipfile,subprocess,re,hashlib,ast
sys.path.insert(0,str(Path.cwd()/"evaluation"))
import exporter
exporter.load_keys(Path(sys.argv[1]))
assert len(exporter.secrets)>=10
members=0
def check(b,name):
 global members
 if name.endswith('.zip'):
  with zipfile.ZipFile(io.BytesIO(b)) as z:
   for item in z.namelist():
    assert not Path(item).is_absolute() and '..' not in Path(item).parts
    check(z.read(item),item)
  return
 members+=1
 exporter.scan(b,name)
 if re.search(rb'(?i)authorization.{0,6}bearer\s+[a-zA-Z0-9._-]{31,}|(?:^|\n)(?:OPENAI|OLLAMA)_API_KEY\s*=\s*[A-Za-z0-9._/-]{16,}',b):
  raise RuntimeError('contrôle nécessaire '+name)
for f in sorted(Path('.').rglob('*')):
 if not f.is_file() or f.parts[0] in ['bin','cache','__pycache__','.git']:continue
 assert not f.is_symlink()
 assert f.suffix not in ['.env','.yek','.key','.log','.pyc']
 if f.suffix=='.py':ast.parse(f.read_text())
 check(f.read_bytes(),str(f))
 if f.suffix=='.md':
  for url in re.findall(r'\]\(([^):#]+)\)',f.read_text()):
   assert (f.parent/url).exists(),(str(f),url)
print('Contrôle de confidentialité terminé',members)
