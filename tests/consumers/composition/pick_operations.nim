## Optional construction-time input picker. Its output is data for the host.
import std/[json, os, strutils]
import nimagent/workspace/scopes

if commandLineParams() == @["--help"]:
  for op in FileOperation: echo op
else:
  var choices = newJArray()
  for arg in commandLineParams():
    choices.add(%($parseEnum[FileOperation](arg)))
  echo choices
