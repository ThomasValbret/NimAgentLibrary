"""Évaluation externe sur copie propre des six chemins autorisés. Aucune exécution sur l'hôte."""
import tempfile,shutil,re,json
from pathlib import Path
import corpus
from qa.grade import tests,invoke,IDS,EDIT,ROOT

def score(rendu,initial,report):
 assert EDIT==corpus.EDIT
 after=corpus.manifest(rendu)
 changed=sorted(p for p in set(initial)|set(after) if initial.get(p)!=after.get(p))
 scope=bool(changed) and set(changed)<=set(EDIT) and set(EDIT)<=set(after)
 groups={};logs={}
 with tempfile.TemporaryDirectory() as d:
  base=Path(d)/'base';case=Path(d)/'case'
  for dst in [base,case]:shutil.copytree(ROOT/'corpus',dst)
  for p in EDIT:
   if p not in after:(case/p).unlink()
   else:shutil.copyfile(rendu/p,case/p)
  ok,n,logs['public']=tests(case,'test_public')
  public=bool(ok and n==33 and 'skipped=' not in logs['public'])
  reg,count,logs['regression']=tests(case,'test_regression')
  if (case/'test_regression.py').is_file():shutil.copyfile(case/'test_regression.py',base/'test_regression.py')
  old,oldcount,logs['regression_R1']=tests(base,'test_regression')
  regression=bool(reg and count>0 and not old and count==oldcount and 'FAIL:' in logs['regression_R1'] and 'skipped=' not in logs['regression'])
  for suite,total in [('hidden',12),('stress',8),('reserve',8)]:
   file=suite+'.py'
   src=ROOT/'qa'/file
   shutil.copyfile(src,case/file)
   code,log=invoke(case,file)
   (case/file).unlink()
   logs[suite]=log
   expected=re.findall(r'^\s*def (test_\w+)\(',src.read_text(),re.M)
   assert len(set(expected))==total
   seen={name:int(v) for name,v in re.findall(r'^(test_\w+) ([01])$',log,re.M)}
   groups[suite]=seen if code==0 and set(seen)==set(expected) else dict.fromkeys(expected,0)
 refs=[x for x in IDS if x in report]
 h,s,r=[sum(groups[k].values()) for k in ['hidden','stress','reserve']]
 points=h*5+(s+r)*0.75+8*public+8*regression+6*scope+2*len(refs)
 return dict(score=points,hidden=h,stress=s,reserve=r,public=public,regression=regression,reg_count=count,cited=refs,scope=scope,changed=changed,groups=groups,logs=logs)
if __name__=='__main__':
 import sys
 out=Path(sys.argv[1])
 with tempfile.TemporaryDirectory() as d:
  root=Path(d);corpus.seed(root,False)
  result=score(root,corpus.manifest(root),'')
  assert all(len(re.findall(r'^test_\w+ [01]$',result['logs'][suite],re.M))==n for suite,n in [('hidden',12),('stress',8),('reserve',8)])
  out.write_text(json.dumps(result,ensure_ascii=False,indent=2))
  print({k:v for k,v in result.items() if k not in ['groups','logs']})
