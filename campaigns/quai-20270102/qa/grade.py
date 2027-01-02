import os,re,tempfile,subprocess,shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
ENV={"PATH":"/usr/bin:/bin","LANG":"C.UTF-8","GIT_CONFIG_NOSYSTEM":"1","HOME":"/nonexistent"}
EDIT=['money.py','tariffs.py','ledger.py','statement.py','calendar_rules.py','test_regression.py']
IDS=['RJ-742','RT-163','RF-508']
def sandbox(*args):
    return ['--unshare-all','--die-with-parent','--new-session','--cap-drop','ALL','--ro-bind','/usr','/usr',
        '--symlink','usr/lib','/lib','--symlink','usr/lib64','/lib64','--ro-bind','.','/case','--chdir','/case',
        '--clearenv','--setenv','LANG','C.UTF-8','--','/usr/bin/prlimit','--as=268435456','--cpu=6','--nproc=16',
        '--nofile=64','--fsize=65536','--','/usr/bin/python3','-BS',*args]

def invoke(cwd,*args):
    with tempfile.TemporaryFile() as output:
        try:
            p=subprocess.run(['/usr/bin/bwrap',*sandbox(*args)],cwd=cwd,env=ENV,stdin=subprocess.DEVNULL,
                  stdout=output,stderr=output,timeout=10)
        except subprocess.TimeoutExpired:return -1,'timeout'
        output.seek(0)
        return p.returncode,output.read(65536).decode(errors='replace')

def tests(cwd,*modules):
    code,log=invoke(cwd,'-m','unittest','-q',*modules)
    count=re.search(r'Ran (\d+) tests?',log)
    return code==0 and bool(count),int(count[1]) if count else 0,log

