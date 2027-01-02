"""Hôte Linux. Une identité et des espaces de noms neufs par exécution."""
import os, pwd, subprocess, shutil, tempfile, pathlib, json, socket, ctypes, stat, struct, time
from pathlib import Path
ROOT=Path(__file__).resolve().parent
STATE=ROOT.parent/'etat-balise-courte'
CG=Path('/sys/fs/cgroup/balise-courte')
ENV={'PATH':'/usr/bin:/bin','HOME':'/travail','LANG':'C.UTF-8','LC_ALL':'C.UTF-8'}
def put(path,data):
 tmp=path.with_suffix('.next')
 with tmp.open('w') as f:
  json.dump(data,f,ensure_ascii=False,indent=2);f.flush();os.fsync(f.fileno())
 os.replace(tmp,path)
def fresh(uid):
 try:pwd.getpwuid(uid)
 except KeyError:pass
 else:raise ValueError('uid already registered')
 for p in Path('/proc').glob('[0-9]*'):
  try:
   if p.stat().st_uid==uid:raise ValueError('uid active')
  except FileNotFoundError:pass
 d=Path(tempfile.mkdtemp(prefix='edition-'))
 os.chown(d,uid,uid)
 for n in ('travail','etc'):
  p=d/n;p.mkdir(mode=0o700);os.chown(p,uid,uid)
 for n,val in [('passwd',f'atelier:x:{uid}:{uid}:Atelier:/travail:/bin/sh\n'),('group',f'atelier:x:{uid}:\n'),('hosts','127.0.0.1 localhost\n::1 localhost\n'),('nsswitch.conf','hosts: files\npasswd: files\ngroup: files\n')]:
  (d/'etc'/n).write_text(val);os.chmod(d/'etc'/n,0o444)
 for n in ('fonts','alternatives'):(d/'etc'/n).mkdir()
 for n in ('ld.so.cache','localtime'):(d/'etc'/n).touch()
 (d/'etc/ssl/certs').mkdir(parents=True,mode=0o755);(d/'etc/ssl').chmod(0o755);(d/'etc/ssl/certs').chmod(0o755)
 shutil.copy('/etc/ssl/certs/ca-certificates.crt',d/'etc/ssl/certs/ca-certificates.crt')
 return d
def grant(d,uid):
 for p in [d,*d.rglob('*')]:
  if not p.is_symlink():os.chown(p,uid,uid)
def guard_memory():
 # Protect PID 1 from sibling memory access. No change to the SDK or tool set.
 import errno
 lib=ctypes.CDLL('libseccomp.so.2')
 lib.seccomp_init.restype=ctypes.c_void_p
 ctx=ctypes.c_void_p(lib.seccomp_init(0x7fff0000))
 assert ctx.value
 fd=os.memfd_create('restrictions')
 try:
  for name in (b'ptrace',b'process_vm_readv',b'process_vm_writev',b'pidfd_getfd'):
   nr=lib.seccomp_syscall_resolve_name(name)
   assert nr>=0 and lib.seccomp_rule_add(ctx,0x50000|errno.EPERM,nr,0)==0
  assert lib.seccomp_export_bpf(ctx,fd)==0
  os.lseek(fd,0,os.SEEK_SET)
  return fd
 finally:lib.seccomp_release(ctx)
def runbox(uid,d,cmd,extra=(),controller=False,**kw):
 # The compiled agent is PID 1. Keep /proc/self/fd available for projectSearchModule.
 r,w=os.pipe()
 CG.mkdir(exist_ok=True)
 (CG/"cgroup.subtree_control").write_text("+memory +pids +cpu")
 cg=CG/str(uid)
 cg.mkdir(parents=True,exist_ok=True)
 (cg/'pids.max').write_text('640')
 (cg/'memory.max').write_text(str(4*1024**3))
 (cg/'cpu.max').write_text('400000 100000')
 flags=['setpriv','--reuid='+str(uid),'--regid='+str(uid),'--clear-groups','--no-new-privs','bwrap',
        '--unshare-all','--unshare-user','--disable-userns','--cap-drop','ALL','--new-session','--die-with-parent',
        '--as-pid-1','--info-fd',str(w),'--dev','/dev','--proc','/proc','--tmpfs','/proc/1/task','--ro-bind','/dev/null','/proc/1/mem',
        '--ro-bind','/usr','/usr','--symlink','usr/bin','/bin','--symlink','usr/lib','/lib',
        '--symlink','usr/lib64','/lib64','--ro-bind',str(d/'etc'),'/etc',
        '--ro-bind','/etc/fonts','/etc/fonts','--ro-bind','/etc/alternatives','/etc/alternatives',
        '--ro-bind','/etc/ld.so.cache','/etc/ld.so.cache','--ro-bind','/etc/localtime','/etc/localtime',
        '--tmpfs','/tmp','--tmpfs','/dev/shm','--bind',str(d/'travail'),'/travail','--chdir','/travail']
 if controller:
  flags+=['--ro-bind',str(d/'app'),'/bin-agent','--bind',str(d/'pipe'),'/dev/evenements','--bind',str(d/'captured'),'/dev/echanges']
 policy=guard_memory()
 flags+=['--seccomp',str(policy)]
 flags+=list(extra)+['--',*cmd]
 env=dict(ENV)
 p=subprocess.Popen(flags,env=env,pass_fds=(w,policy),**kw)
 os.close(w);os.close(policy)
 with os.fdopen(r) as f:raw=f.read()
 if not raw:
  p.wait()
  raise RuntimeError('bwrap setup failed')
 pid=json.loads(raw)['child-pid']
 if Path('/proc/'+str(pid)).exists():
  try:(cg/'cgroup.procs').write_text(str(pid))
  except ProcessLookupError:pass
 return p,pid
def in_namespace(pid,fn):
 # Bind on the private loopback. Only the accepting socket lives there.
 net='/proc/self/ns/net'
 with open(net,'rb') as previous,open(f'/proc/{pid}/ns/net','rb') as target:
  if os.fstat(previous.fileno()).st_ino==os.fstat(target.fileno()).st_ino:
   raise RuntimeError('shared host network')
  os.setns(target.fileno(),0)
  try:
   assert [n for i,n in socket.if_nameindex()]==['lo']
   return fn()
  finally:os.setns(previous.fileno(),0)
def snapshot(d,output):
 # Agent processes have exited. Never dereference links or special files.
 output.mkdir()
 for p in sorted(d.rglob('*')):
  if p.is_symlink():continue
  t=output/p.relative_to(d)
  if p.is_dir():t.mkdir(exist_ok=True)
  elif stat.S_ISREG(p.stat().st_mode):shutil.copy2(p,t)
def prepare_fifo(d,uid,name='pipe'):
 path=d/name
 os.mkfifo(path,0o600);os.chown(path,0,uid);os.chmod(path,0o620)
 return os.open(path,os.O_RDONLY|os.O_NONBLOCK),os.open(path,os.O_WRONLY)
