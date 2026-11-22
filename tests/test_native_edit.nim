## Fault injection is compiled only into this test executable.
{.define: nimagentNativeEditTest.}
import std/[os, tempfiles]
import nimagent/workspace/native_edit

proc run() =
  let root = createTempDir("nimagent-native-", "")
  defer: removeDir(root)
  let name = "sample"
  let path = root / name
  let oldText = "α\r\ncommon\nlast"
  let newText = "β\r\ncommon\nfinal"
  writeFile(path, oldText)
  when defined(linux):
    setFilePermissions(path, {fpUserRead, fpUserWrite, fpGroupRead})
    let originalMode = getFilePermissions(path)
    let beforeHandle = open(path, fmRead)
    defer: close(beforeHandle)
    let ok = testNativeEdit(root, name, oldText, newText, 2, true, false, false)
    doAssert ok.state == nesApplied, ok.reason
    doAssert ok.writeCalls > 2 and ok.bytesWritten == newText.len
    doAssert beforeHandle.readAll() == oldText # Existing readers retain the old inode.
    doAssert readFile(path) == newText and getFilePermissions(path) == originalMode
    let refused = testNativeEdit(root, name, newText, oldText, 1, true, true, false)
    doAssert refused.state == nesRefused and refused.bytesWritten == 1, refused.reason
    doAssert readFile(path) == newText and getFilePermissions(path) == originalMode
    let uncertain = testNativeEdit(root, name, newText, oldText, 0, false, false, true)
    doAssert uncertain.state == nesIndeterminate and readFile(path) == oldText, uncertain.reason
    let stale = applyNativeEdit(root, name, newText, oldText, 100)
    doAssert stale.state == nesRefused and stale.bytesWritten == 0
    doAssert applyNativeEdit(root, name, oldText, "oversized", 4).state == nesRefused
    for rel in ["../sample", "/sample", "./sample", ".git/config", "sample\0other"]:
      doAssert applyNativeEdit(root, rel, oldText, newText, 100).state == nesRefused
    createSymlink(path, root / "link")
    doAssert applyNativeEdit(root, "link", oldText, newText, 100).state == nesRefused
    createSymlink(root, root / "sub")
    doAssert applyNativeEdit(root, "sub/sample", oldText, newText, 100).state == nesRefused
    createHardlink(path, root / "hard")
    doAssert applyNativeEdit(root, name, oldText, newText, 100).state == nesRefused
    removeFile(root / "hard")
    for item in walkPattern(root / ".nimagent-edit-*"):
      doAssert false, "Unexpected leftover " & item
    doAssert applyNativeEdit(root, name, oldText, "", 100).state == nesApplied
    doAssert getFileSize(path) == 0
    doAssert applyNativeEdit(root, name, "", oldText, 100).state == nesApplied
    doAssert readFile(path) == oldText
    doAssert applyNativeEdit(root, name, oldText, oldText & "\n", 100).state == nesApplied
    doAssert readFile(path) == oldText & "\n"
  else:
    doAssert applyNativeEdit(root, name, oldText, newText, 100).state == nesRefused
  echo "PASS native edit publication"

run()
