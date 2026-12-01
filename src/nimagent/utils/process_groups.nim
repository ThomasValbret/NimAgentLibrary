## Shared POSIX process-group liveness; extracted unchanged from Code Zero.
import ./platform
when NimAgentCapProcessGroups:
  import std/[posix, os, strutils]
  proc hasLiveProcessInGroup*(pgid: Pid): bool =
    ## Returns true if any non-zombie process still belongs to process group `pgid`.
    if pgid <= 0:
      return false
    if posix.kill(-pgid, 0) != 0 and errno == ESRCH:
      return false
    when NimAgentPlatformLinux:
      if dirExists("/proc"):
        for kind, entryPath in walkDir("/proc", relative = true):
          if kind != pcDir or entryPath.len == 0:
            continue
          var allDigits = true
          for ch in entryPath:
            if ch notin {'0' .. '9'}:
              allDigits = false
              break
          if not allDigits:
            continue
          var statText = ""
          try:
            statText = readFile("/proc" / entryPath / "stat")
          except CatchableError:
            continue
          let closeParen = statText.rfind(')')
          if closeParen < 0 or closeParen + 2 >= statText.len:
            continue
          let fields = statText[closeParen + 2 .. ^1].splitWhitespace()
          # `/proc/<pid>/stat` fields after `(comm)`: [0]=state, [1]=ppid, [2]=pgrp
          if fields.len >= 3:
            let stChar = if fields[0].len > 0: fields[0][0] else: '?'
            var parsedPgrp = -1
            try:
              parsedPgrp = parseInt(fields[2])
            except ValueError:
              parsedPgrp = -1
            if parsedPgrp == int(pgid) and stChar notin {'Z', 'X', 'x'}:
              return true
        return false
    return posix.kill(-pgid, 0) == 0 or errno != ESRCH
