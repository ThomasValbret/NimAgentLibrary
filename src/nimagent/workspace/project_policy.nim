## Host-owned access rules for an ordinary Git worktree.
import std/[strutils, sequtils, os]
import ./[fingerprint, project_files]

type
  ProjectAccess* = enum paList, paSearch, paRead, paCreate, paEdit, paMove, paDelete
  ProjectFileClass* = enum pcTracked, pcNew, pcIgnored
  ProjectFilePolicy* = object
    grants*: array[ProjectFileClass, set[ProjectAccess]]
    hiddenGrants*: set[ProjectAccess] ## Additional ceiling on individually admitted hidden paths.
    hiddenPaths*: seq[string] ## Exact paths or explicitly authorized subtrees.
    reservedPaths*: seq[string] ## Additional host exclusions. .git is always reserved.

proc defaultProjectFilePolicy*(): ProjectFilePolicy =
  result.hiddenGrants = {low(ProjectAccess)..high(ProjectAccess)}
  for category in [pcTracked, pcNew]: result.grants[category] = {low(ProjectAccess)..high(ProjectAccess)}

proc under(path, prefix: string): bool =
  let directory = prefix.strip(leading=false, trailing=true, chars={'/'})
  directory.len > 0 and (path == directory or path.startsWith(directory & "/"))

proc projectAllows*(policy: ProjectFilePolicy, root, path: string, access: ProjectAccess): bool =
  try: checkProjectPath(path, allowHidden=true)
  except ProjectFileError: return false
  if policy.reservedPaths.anyIt(path.under(it)): return false
  if path.split('/').anyIt(it.startsWith(".")):
    if access notin policy.hiddenGrants: return false
    if not policy.hiddenPaths.anyIt(path.under(it) or
        (access == paList and it.under(path) and dirExists(root / path))):
      return false
  let tracked = runGit(root, ["-c","core.fsmonitor=false","--literal-pathspecs","ls-files",
    "--error-unmatch","--","./" & path], maxOutputBytes=65536)
  var category: ProjectFileClass
  if tracked.outputLimitExceeded: return false
  if tracked.exitCode == 0:
    category = pcTracked
  elif tracked.exitCode == 1:
    let ignored = runGit(root, ["-c","core.fsmonitor=false","check-ignore","-q","--","./" & path])
    case ignored.exitCode
    of 0: category = pcIgnored
    of 1: category = pcNew
    else: return false
  else: return false
  access in policy.grants[category]
