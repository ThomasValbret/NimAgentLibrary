## Real kernel lock contention and process-death tests on Windows.
import std/[os, tempfiles, unittest]
import nimagent/workspace/fingerprint
import nimagent/utils/platform

when NimAgentPlatformWindows:
  if paramCount()==3 and paramStr(1)=="--lock-child":
    let path=paramStr(2)
    let mode=paramStr(3)
    try:
      withWorktreeExclusiveLock(path):
        if mode=="crash": quit(83)
        quit(0)
    except WorktreeLockError:
      quit(73)

suite "Native Windows worktree lock":
  when NimAgentPlatformWindows:
    test "real second process cannot enter while locked, can after release":
      let root=createTempDir("nimagent-winlock-", "")
      defer: removeDir(root)
      let path=root/"state"/"worktree.lock"
      withWorktreeExclusiveLock(path):
        let blocked=runSubprocessArgv(getAppFilename(),@["--lock-child",path,"probe"],
          timeoutMs=10000,separateOutput=true,maxOutputBytes=4096)
        checkpoint(blocked.launchError & blocked.stderr)
        check blocked.exitCode==73 and not blocked.groupUnconfirmed
        # The same host process cannot silently enter through another handle.
        expect WorktreeLockError:
          withWorktreeExclusiveLock(path):
            check false
        # An independently named lock remains available.
        withWorktreeExclusiveLock(root/"other.lock"):
          check true
      check fileExists(path)
      let allowed=runSubprocessArgv(getAppFilename(),@["--lock-child",path,"probe"],
        timeoutMs=10000,separateOutput=true,maxOutputBytes=4096)
      checkpoint(allowed.launchError & allowed.stderr)
      check allowed.exitCode==0 and not allowed.groupUnconfirmed

    test "exception and abrupt child termination release kernel lock":
      let root=createTempDir("nimagent-winlock-crash-", "")
      defer: removeDir(root)
      let path=root/"worktree.lock"
      expect ValueError:
        withWorktreeExclusiveLock(path):
          raise newException(ValueError,"fixture")
      withWorktreeExclusiveLock(path):
        check true
      let crashed=runSubprocessArgv(getAppFilename(),@["--lock-child",path,"crash"],
        timeoutMs=10000,separateOutput=true,maxOutputBytes=4096)
      checkpoint(crashed.launchError & crashed.stderr)
      check crashed.exitCode==83 and not crashed.groupUnconfirmed
      withWorktreeExclusiveLock(path):
        check fileExists(path)

    test "lock file is not truncated and directory is not accepted":
      let root=createTempDir("nimagent-winlock-kind-", "")
      defer: removeDir(root)
      let path=root/"lock"
      writeFile(path,"sentinel")
      withWorktreeExclusiveLock(path):
        check true
      check readFile(path)=="sentinel"
      let dir=root/"directory"
      createDir(dir)
      expect WorktreeLockError:
        withWorktreeExclusiveLock(dir):
          check false
      expect WorktreeLockError:
        withWorktreeExclusiveLock(root/"bad\0path"):
          check false

    test "path expression evaluated once":
      let root=createTempDir("nimagent-winlock-once-", "")
      defer: removeDir(root)
      var count=0
      proc path():string =
        inc count
        root/"lock"
      withWorktreeExclusiveLock(path()):
        check count==1
      check count==1
  else:
    test "invalid lock path rejected before filesystem access":
      expect WorktreeLockError:
        withWorktreeExclusiveLock(""):
          check false
