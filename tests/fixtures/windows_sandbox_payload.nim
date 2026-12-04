## Trusted fixture compiled outside the AppContainer writable workspace.
import std/os
if paramCount()!=1: quit(2)
case paramStr(1)
of "ok": echo "ok"
of "flood":
  while true:
    stdout.write("0123456789abcdefghijklmnopqrstuvwxyz")
    stdout.flushFile()
of "sleep": sleep(30_000)
else: quit(2)
