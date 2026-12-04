## Optional single-purpose Linux namespace supervisor. Nim owns the protocol
## and policy; libc/Linux UAPI bindings implement the privileged setup boundary.
## Run only as a separate trusted executable, never inside the agent process.
import std/[os, strutils, sequtils]
import ../utils/platform
import ./namespace_lock

const NativeNamespaceVersion* = "--nimagent-native-namespace-v1"

when NimAgentPlatformLinux:
  {.emit: """
  #include <unistd.h>
  #include <fcntl.h>
  #include <errno.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <signal.h>
  #include <sys/stat.h>
  #include <sys/mount.h>
  #include <sys/wait.h>
  #include <sys/prctl.h>
  #include <sys/syscall.h>
  #include <linux/sched.h>
  #include <linux/capability.h>
  #include <linux/securebits.h>
  extern int unshare(int);

  static int na_write_control(const char *path, const char *value) {
    int fd = open(path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return -1;
    size_t len = strlen(value);
    ssize_t n;
    do { n = write(fd, value, len); } while (n < 0 && errno == EINTR);
    int saved = errno;
    if (close(fd) != 0 && n == (ssize_t)len) return -1;
    if (n != (ssize_t)len) { errno = n < 0 ? saved : EIO; return -1; }
    return 0;
  }
  static void na_refuse(const char *step) {
    perror(step);
    _exit(125);
  }
  #define NA_REQUIRE(expr, step) do { if (!(expr)) na_refuse(step); } while (0)

  static int na_wait_payload(pid_t expected) {
    int status;
    for (;;) {
      pid_t p = waitpid(-1, &status, 0);
      if (p < 0 && errno == EINTR) continue;
      if (p < 0) na_refuse("native namespace: waitpid");
      if (p != expected) continue; /* reap adopted descendants too */
      if (WIFEXITED(status)) return WEXITSTATUS(status);
      if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
      errno = EIO; na_refuse("native namespace: invalid wait status");
    }
  }

  static void na_bind_dir(const char *source, const char *target, int readonly) {
    NA_REQUIRE(mount(source, target, NULL, MS_BIND, NULL) == 0,
               "native namespace: bind");
    /* Nonrecursive bind: do not expose nested mounts from the host. */
    unsigned long flags = MS_BIND | MS_REMOUNT | MS_NOSUID | MS_NODEV;
    if (readonly) flags |= MS_RDONLY;
    NA_REQUIRE(mount(NULL, target, NULL, flags, NULL) == 0,
               "native namespace: remount");
  }

  static void na_drop_caps(void) {
    /* The helper has no privilege in the initial user namespace. Remove all
       bounding/effective/permitted/inheritable capabilities in the new one. */
    NA_REQUIRE(prctl(PR_SET_NO_NEW_PRIVS,1UL,0UL,0UL,0UL) == 0,
               "native namespace: no_new_privs");
    NA_REQUIRE(prctl(PR_SET_SECUREBITS, SECBIT_NOROOT | SECBIT_NOROOT_LOCKED |
               SECBIT_NO_SETUID_FIXUP | SECBIT_NO_SETUID_FIXUP_LOCKED |
               SECBIT_NO_CAP_AMBIENT_RAISE | SECBIT_NO_CAP_AMBIENT_RAISE_LOCKED,
               0UL,0UL,0UL) == 0, "native namespace: securebits");
    for (int cap=0; cap<1024; ++cap) {
      if (prctl(PR_CAPBSET_DROP, (unsigned long)cap,0UL,0UL,0UL) == 0) continue;
      if (errno == EINVAL) break;
      na_refuse("native namespace: capability bounding set");
    }
    struct __user_cap_header_struct h = { _LINUX_CAPABILITY_VERSION_3, 0 };
    struct __user_cap_data_struct d[2] = {{0,0,0},{0,0,0}};
    NA_REQUIRE(syscall(SYS_capset,&h,d) == 0,"native namespace: capset");
    NA_REQUIRE(prctl(PR_SET_DUMPABLE,0UL,0UL,0UL,0UL) == 0,
               "native namespace: dumpable");
  }

  static int na_native_setup(const char *stage, const char *workspace,
                             const char *cwd, const char *size, int persistent) {
    uid_t uid = getuid(); gid_t gid = getgid();
    char map[80], opts[128];
    /* Do not provide a privileged launcher or an elevated execution path. */
    if (uid == 0 || uid != geteuid() || gid != getegid()) {
      errno = EPERM; na_refuse("native namespace: unprivileged identity required");
    }
    NA_REQUIRE(unshare(CLONE_NEWUSER) == 0,"native namespace: user");
    NA_REQUIRE(na_write_control("/proc/self/setgroups","deny") == 0,
               "native namespace: setgroups");
    snprintf(map,sizeof(map),"0 %lu 1\n",(unsigned long)uid);
    NA_REQUIRE(na_write_control("/proc/self/uid_map",map) == 0,"native namespace: uid map");
    snprintf(map,sizeof(map),"0 %lu 1\n",(unsigned long)gid);
    NA_REQUIRE(na_write_control("/proc/self/gid_map",map) == 0,"native namespace: gid map");
    if (getuid() != 0 || getgid() != 0) { errno = EPERM; na_refuse("native namespace: mapping"); }
    NA_REQUIRE(unshare(CLONE_NEWNS | CLONE_NEWNET | CLONE_NEWIPC | CLONE_NEWUTS |
                       CLONE_NEWCGROUP | CLONE_NEWPID) == 0,"native namespace: unshare");
    NA_REQUIRE(mount(NULL,"/",NULL,MS_REC | MS_PRIVATE,NULL) == 0,
               "native namespace: private propagation");
    snprintf(opts,sizeof(opts),"size=%s,mode=0700",size);
    NA_REQUIRE(mount("tmpfs",stage,"tmpfs",MS_NOSUID | MS_NODEV,opts) == 0,
               "native namespace: staging tmpfs");
    NA_REQUIRE(chdir(stage) == 0,"native namespace: staging cwd");
    NA_REQUIRE(mkdir("root",0700) == 0,"native namespace: root");
    NA_REQUIRE(mount("root","root",NULL,MS_BIND,NULL) == 0,"native namespace: root mount");
    const char *dirs[] = {"root/usr","root/bin","root/lib","root/lib64","root/work",
                          "root/tmp","root/.old"};
    for (unsigned i=0;i<sizeof(dirs)/sizeof(dirs[0]);++i)
      NA_REQUIRE(mkdir(dirs[i],0755) == 0,"native namespace: mkdir");
    const char *src[] = {"/usr","/bin","/lib","/lib64"};
    for (unsigned i=0;i<4;++i) {
      struct stat st;
      if (stat(src[i],&st) != 0) {
        if (errno == ENOENT && i>=2) continue;
        na_refuse("native namespace: toolchain");
      }
      if (!S_ISDIR(st.st_mode)) { errno=ENOTDIR; na_refuse("native namespace: toolchain type"); }
      na_bind_dir(src[i],dirs[i],1);
    }
    NA_REQUIRE(mount("tmpfs","root/tmp","tmpfs",MS_NOSUID | MS_NODEV,opts) == 0,
               "native namespace: temporary storage");
    if (persistent) {
      na_bind_dir(workspace,"root/work",0);
      struct stat st;
      NA_REQUIRE(lstat("root/work/.git",&st)==0 && S_ISDIR(st.st_mode),
                 "native namespace: candidate metadata");
      NA_REQUIRE(mount("tmpfs","root/work/.git","tmpfs",
                       MS_NOSUID | MS_NODEV | MS_NOEXEC,"size=4096,mode=000") == 0,
                 "native namespace: mask candidate metadata");
      NA_REQUIRE(mount(NULL,"root/work/.git",NULL,MS_REMOUNT | MS_RDONLY |
                       MS_NOSUID | MS_NODEV | MS_NOEXEC,NULL)==0,
                 "native namespace: readonly metadata mask");
    } else {
      NA_REQUIRE(mkdir("lower",0700)==0 && mkdir("upper",0700)==0 &&
                 mkdir("work",0700)==0,"native namespace: overlay directories");
      na_bind_dir(workspace,"lower",1);
      /* Relative options refer to the private staging mount, not user paths. */
      NA_REQUIRE(mount("overlay","root/work","overlay",MS_NOSUID | MS_NODEV,
                 "lowerdir=lower,upperdir=upper,workdir=work,userxattr,index=off,metacopy=off,redirect_dir=off") == 0,
                 "native namespace: overlay");
    }

    /* The next fork creates PID 1; keep the outer supervisor outside the
       child PID namespace but inside the already assigned cgroup. */
    NA_REQUIRE(signal(SIGCHLD,SIG_DFL) != SIG_ERR,"native namespace: SIGCHLD");
    pid_t init = fork();
    NA_REQUIRE(init >= 0,"native namespace: fork init");
    if (init > 0) _exit(na_wait_payload(init));
    NA_REQUIRE(getpid()==1,"native namespace: PID 1");
    NA_REQUIRE(chdir("root")==0,"native namespace: new root cwd");
    NA_REQUIRE(syscall(SYS_pivot_root,".",".old")==0,"native namespace: pivot_root");
    NA_REQUIRE(chdir("/")==0,"native namespace: chdir root");
    NA_REQUIRE(umount2("/.old",MNT_DETACH)==0,"native namespace: detach old root");
    NA_REQUIRE(rmdir("/.old")==0,"native namespace: remove old root");
    NA_REQUIRE(mount(NULL,"/",NULL,MS_BIND|MS_REMOUNT|MS_RDONLY|MS_NOSUID|MS_NODEV,NULL)==0,
               "native namespace: readonly root");
    NA_REQUIRE(chdir(cwd)==0,"native namespace: target cwd");
    /* No /proc or /dev mounts in the strict profile. Only stdio was supplied
       by the parent. Reset the environment before any untrusted exec. */
    NA_REQUIRE(clearenv()==0 && setenv("PATH","/usr/bin:/bin",1)==0 &&
               setenv("HOME","/tmp",1)==0 && setenv("TMPDIR","/tmp",1)==0,
               "native namespace: environment");
    na_drop_caps();
    pid_t payload = fork();
    NA_REQUIRE(payload>=0,"native namespace: fork payload");
    if (payload>0) _exit(na_wait_payload(payload));
    /* Only the payload child returns to Nim; PID 1 exits when the target
       ends, and the kernel kills any remaining processes in that PID ns. */
    return 0;
  }
  #undef NA_REQUIRE
  """.}
  proc nativeSetup(stage,workspace,cwd,size: cstring,persistent:cint): cint
    {.importc:"na_native_setup",nodecl.}

proc runNativeNamespace*(args: seq[string]): int =
  ## Host-only protocol: version, staging dir, workspace, mode, cwd, size,
  ## separator, then exact payload argv. Never accept model-defined mounts.
  when not NimAgentPlatformLinux:
    return NamespaceLockRefused
  else:
    if args.len < 8 or args[0] != NativeNamespaceVersion or args[6] != "--" or
        args[3] notin ["overlay","candidate"] or args[7].len == 0:
      return NamespaceLockRefused
    for arg in args:
      if '\0' in arg: return NamespaceLockRefused
    try:
      let stage = args[1]
      let root = args[2]
      let cwd = args[4]
      let size = parseBiggestInt(args[5])
      if size <= 0 or $size != args[5] or not stage.isAbsolute or not root.isAbsolute or
          root == "/" or stage == "/" or not dirExists(stage) or not dirExists(root) or
          expandFilename(stage) != stage or expandFilename(root) != root or
          stage == root or stage.startsWith(root & "/") or root.startsWith(stage & "/") or
          (cwd != "/work" and not cwd.startsWith("/work/")) or
          cwd.split('/').anyIt(it == ".."):
        return NamespaceLockRefused
      if getFilePermissions(stage) != {fpUserRead,fpUserWrite,fpUserExec}:
        return NamespaceLockRefused
      for kind,path in walkDir(stage): return NamespaceLockRefused
      if nativeSetup(stage.cstring,root.cstring,cwd.cstring,args[5].cstring,
          (if args[3] == "candidate": 1.cint else: 0.cint)) != 0:
        return NamespaceLockRefused
      return runNamespaceLock(@[NamespaceLockVersion,"--"] & args[7..^1])
    except CatchableError as err:
      stderr.writeLine("NimAgent native namespace: " & err.msg)
      return NamespaceLockRefused

when isMainModule:
  quit(runNativeNamespace(commandLineParams()))
