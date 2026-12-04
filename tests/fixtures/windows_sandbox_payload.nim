## Trusted fixture compiled outside the AppContainer writable workspace.
import std/[os, osproc]
import ./windows_network_probe
if paramCount()<1: quit(2)
if paramStr(1)==NetworkProbeProtocol: quit(networkProbeMain())
case paramStr(1)
of "ok": echo "ok"
of "flood":
  while true:
    stdout.write("0123456789abcdefghijklmnopqrstuvwxyz")
    stdout.flushFile()
of "sleep": sleep(30_000)
of "descendant":
  let p=startProcess(getAppFilename(),args= @["sleep"],options={poParentStreams})
  echo processID(p)
  # Parent returns without waiting; job supervisor must terminate the child.
of "workspace":
  echo readFile("input")
  writeFile("input","changed")
  createDir("nested")
  writeFile("nested/output","private")
of "files":
  if paramCount()!=2: quit(2)
  writeFile("sandbox-write-canary","inside")
  try:
    discard readFile(paramStr(2))
    quit(41)
  except IOError: echo "outside denied"
else: quit(2)
