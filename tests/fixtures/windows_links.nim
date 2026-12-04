## Trusted fixture helper: PowerShell is invoked explicitly, not via a shell.
## Encoded ASCII script avoids cmd.exe's non-CRT quoting grammar. Paths are
## passed as environment values, not interpolated into the script.
import std/[os, strtabs, base64]
import nimagent/workspace/fingerprint

proc fixtureWindowsLink*(kind,path,target:string):SubprocessRunResult =
  let env=newStringTable(modeCaseInsensitive)
  for key in ["SystemRoot","WINDIR","TEMP","TMP","PATH","USERPROFILE","LOCALAPPDATA","APPDATA"]:
    let value=getEnv(key)
    if value.len>0: env[key]=value
  env["NIMAGENT_FIXTURE_LINK"]=path
  env["NIMAGENT_FIXTURE_TARGET"]=target
  let script=case kind
    of "junction": "$ErrorActionPreference='Stop'; New-Item -ItemType Junction -Path $env:NIMAGENT_FIXTURE_LINK -Target $env:NIMAGENT_FIXTURE_TARGET | Out-Null"
    of "hardlink": "$ErrorActionPreference='Stop'; New-Item -ItemType HardLink -Path $env:NIMAGENT_FIXTURE_LINK -Target $env:NIMAGENT_FIXTURE_TARGET | Out-Null"
    of "remove-junction": "$ErrorActionPreference='Stop'; [System.IO.Directory]::Delete($env:NIMAGENT_FIXTURE_LINK)"
    else: raise newException(ValueError,"Unknown fixture link kind")
  var utf16=""
  for ch in script:
    utf16.add(ch)
    utf16.add('\0')
  runSubprocessArgv(getEnv("SystemRoot")/"System32"/"WindowsPowerShell"/"v1.0"/"powershell.exe",
    @["-NoLogo","-NoProfile","-NonInteractive","-EncodedCommand",base64.encode(utf16)],
    env=env,timeoutMs=15000,maxOutputBytes=8192)
