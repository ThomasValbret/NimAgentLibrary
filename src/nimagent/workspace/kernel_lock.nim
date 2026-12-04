## Opt-in Linux kernel policy: Landlock filesystem access + seccomp socket denial.
## Not a complete sandbox (no PID/mount namespace or cgroup lifecycle yet).
import std/[os, strutils]
import ../utils/platform

type KernelLockPolicy* = object
  enabled*: bool
  readOnlyRoots*: seq[string]
  writableRoots*: seq[string]

proc normalizedKernelRoots*(roots: seq[string]): seq[string] =
  for path in roots:
    if path.len == 0 or '\0' in path or not path.isAbsolute or not dirExists(path):
      raise newException(ValueError, "Kernel lock requires existing absolute directory roots")
    let resolved = expandFilename(path)
    if resolved == "/" or resolved in ["/proc", "/sys", "/dev"] or
        resolved.startsWith("/proc/") or resolved.startsWith("/sys/") or resolved.startsWith("/dev/"):
      raise newException(ValueError, "Kernel lock refuses broad or kernel-special roots")
    if resolved notin result: result.add(resolved)

when NimAgentPlatformLinux:
  {.emit: """
  #include <stdint.h>
  #include <stddef.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <errno.h>
  #include <sys/syscall.h>
  #include <sys/prctl.h>
  #include <linux/audit.h>
  #include <linux/filter.h>
  #include <linux/seccomp.h>
  #include <linux/sched.h>

  struct nimagent_ll_ruleset { uint64_t handled_access_fs; };
  struct __attribute__((packed)) nimagent_ll_path {
    uint64_t allowed_access;
    int32_t parent_fd;
  };

  static int nimagent_ll_abi(void) {
  #ifdef SYS_landlock_create_ruleset
    return (int)syscall(SYS_landlock_create_ruleset, NULL, 0, 1U);
  #else
    errno = ENOSYS; return -1;
  #endif
  }

  static int nimagent_ll_add(int ruleset, const char *path, uint64_t rights) {
  #ifdef SYS_landlock_add_rule
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    struct nimagent_ll_path rule = { rights, fd };
    int rc = (int)syscall(SYS_landlock_add_rule, ruleset, 1U, &rule, 0U);
    int saved = errno;
    close(fd);
    errno = saved;
    return rc;
  #else
    errno = ENOSYS; return -1;
  #endif
  }

  #define NA_DENY_NR(nr) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (nr), 0, 1), \
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | (EPERM & SECCOMP_RET_DATA))

  static int nimagent_socket_filter(void) {
  #if defined(__x86_64__) && !defined(__ILP32__)
    const uint32_t arch = AUDIT_ARCH_X86_64;
  #elif defined(__aarch64__)
    const uint32_t arch = AUDIT_ARCH_AARCH64;
  #else
    errno = ENOTSUP; return -1;
  #endif
  #if (defined(__x86_64__) && !defined(__ILP32__)) || defined(__aarch64__)
    struct sock_filter filter[] = {
      BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
      BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, arch, 1, 0),
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
      BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
  #if defined(__x86_64__)
      /* Reject the x32 syscall ABI; it uses the same audit architecture. */
      BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, 0x40000000U, 0, 1),
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
  #endif
      /* Prevent creating new namespaces through clone as well as unshare.
         clone3 hides flags behind a pointer; ENOSYS permits normal libc
         fallback to clone, where the namespace bits can be checked. */
  #ifdef SYS_clone3
      BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_clone3, 0, 1),
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | ENOSYS),
  #endif
      BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_clone, 0, 3),
      BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args[0])),
      BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K,
        CLONE_NEWUSER | CLONE_NEWNS | CLONE_NEWPID | CLONE_NEWNET |
        CLONE_NEWIPC | CLONE_NEWUTS | CLONE_NEWCGROUP, 0, 1),
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM),
      BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
      NA_DENY_NR(SYS_socket),
      NA_DENY_NR(SYS_socketpair),
      NA_DENY_NR(SYS_ptrace),
      NA_DENY_NR(SYS_process_vm_readv),
      NA_DENY_NR(SYS_process_vm_writev),
  #ifdef SYS_pidfd_getfd
      NA_DENY_NR(SYS_pidfd_getfd),
  #endif
  #ifdef SYS_io_uring_setup
      NA_DENY_NR(SYS_io_uring_setup),
      NA_DENY_NR(SYS_io_uring_enter),
      NA_DENY_NR(SYS_io_uring_register),
  #endif
      NA_DENY_NR(SYS_bpf),
      NA_DENY_NR(SYS_perf_event_open),
      NA_DENY_NR(SYS_open_by_handle_at),
      NA_DENY_NR(SYS_unshare),
      NA_DENY_NR(SYS_setns),
      NA_DENY_NR(SYS_mount),
      NA_DENY_NR(SYS_umount2),
      NA_DENY_NR(SYS_pivot_root),
  #ifdef SYS_fsopen
      NA_DENY_NR(SYS_fsopen),
      NA_DENY_NR(SYS_fsconfig),
      NA_DENY_NR(SYS_fsmount),
      NA_DENY_NR(SYS_move_mount),
      NA_DENY_NR(SYS_open_tree),
  #endif
  #ifdef SYS_mount_setattr
      NA_DENY_NR(SYS_mount_setattr),
  #endif
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)
    };
    struct sock_fprog prog = { (unsigned short)(sizeof(filter)/sizeof(filter[0])), filter };
    return prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog, 0UL, 0UL);
  #endif
  }
  #undef NA_DENY_NR

  static int nimagent_apply_kernel_lock(char **ro, char **rw) {
  #if defined(SYS_landlock_create_ruleset) && defined(SYS_landlock_restrict_self)
    /* ABI 3 is required: ABI 1 alone cannot mediate truncate. */
    if (nimagent_ll_abi() < 3) { errno = ENOTSUP; return -1; }
    if (prctl(PR_SET_NO_NEW_PRIVS, 1UL, 0UL, 0UL, 0UL) != 0) return -1;
    const uint64_t read = (1ULL<<0) | (1ULL<<2) | (1ULL<<3);
    const uint64_t write = read | (1ULL<<1) | (1ULL<<4) | (1ULL<<5) |
      (1ULL<<7) | (1ULL<<8) | (1ULL<<13) | (1ULL<<14);
    /* Handle all filesystem rights defined in ABI 3, not merely granted rights. */
    struct nimagent_ll_ruleset attr = { (1ULL<<15)-1 };
    int ruleset = (int)syscall(SYS_landlock_create_ruleset, &attr, sizeof(attr), 0U);
    if (ruleset < 0) return -1;
    for (char **p = ro; p && *p; ++p) {
      if (nimagent_ll_add(ruleset, *p, read) != 0) goto fail;
    }
    for (char **p = rw; p && *p; ++p) {
      if (nimagent_ll_add(ruleset, *p, write) != 0) goto fail;
    }
    if (syscall(SYS_landlock_restrict_self, ruleset, 0U) != 0) goto fail;
    close(ruleset);
    return nimagent_socket_filter();
  fail:
    { int saved = errno; close(ruleset); errno = saved; }
    return -1;
  #else
    errno = ENOSYS; return -1;
  #endif
  }
  """.}
  proc cLandlockAbi(): cint {.importc: "nimagent_ll_abi", nodecl.}
  proc cApplyLock(ro, rw: cstringArray): cint {.importc: "nimagent_apply_kernel_lock", nodecl.}

  proc kernelLockAbi*(): int = int(cLandlockAbi())

  proc applyKernelLockRaw*(ro, rw: cstringArray): cint =
    ## Child-only, no Nim heap allocation; caller must close inherited descriptors.
    cApplyLock(ro, rw)
else:
  proc kernelLockAbi*(): int = -1
