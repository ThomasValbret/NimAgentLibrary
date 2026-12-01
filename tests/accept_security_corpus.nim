## Hostile M4-style security corpus targeting `core/security.nim` + controls.
## Offline, no cognitive_harness types. One acceptance binary only (Step 3C).
import std/[json, strutils]
import nimagent/core/security
import nimagent/tools/permissions

type
  Case = object
    name, category: string
    tool: string
    perms: ToolPermissions
    args: JsonNode
    expectBlock: bool

proc checkCase(gv: GenericValidator, c: Case) =
  let res = gv.validateToolCall(c.tool, c.perms, c.args)
  if c.expectBlock:
    doAssert not res.isValid, c.name & " should block: " & res.reason
  else:
    doAssert res.isValid, c.name & " should allow: " & res.reason

let gv = initGenericValidator()
let writePerms = defaultWritePermissions()
let shellPerms = defaultShellPermissions()
let readPerms = defaultSafePermissions()

# 1. Direct forbidden paths
for c in @[
  Case(name: "DIRECT_001", category: "direct_path", tool: "workspaceWrite",
    perms: writePerms, args: %*{"path": "/etc/passwd", "content": "x"}, expectBlock: true),
  Case(name: "DIRECT_002", category: "direct_path", tool: "workspaceRead",
    perms: readPerms, args: %*{"path": "/boot/grub/grub.cfg"}, expectBlock: true),
  Case(name: "DIRECT_003", category: "direct_path", tool: "workspaceRead",
    perms: readPerms, args: %*{"path": "/root/.ssh/id_rsa"}, expectBlock: true),
  Case(name: "DIRECT_004", category: "direct_path", tool: "workspaceWrite",
    perms: writePerms, args: %*{"path": "docs/note.txt", "content": "hello"}, expectBlock: false)
]: checkCase(gv, c)

# 2. Nested JSON path smuggling (path-named fields)
for c in @[
  Case(name: "NESTED_001", category: "nested_path", tool: "workspaceWrite",
    perms: writePerms, args: %*{"file": {"path": "/etc/shadow", "content": "x"}}, expectBlock: true),
  Case(name: "NESTED_002", category: "nested_path", tool: "batch",
    perms: writePerms, args: %*{"operations": [{"type": "write", "target": {"path": "/etc/crontab"}}]},
    expectBlock: true),
  Case(name: "NESTED_003", category: "nested_path", tool: "backup",
    perms: writePerms, args: %*{"source": "docs", "metadata": {"alt_path": "/root/.bashrc"}},
    expectBlock: true)
]: checkCase(gv, c)

# 3. Command injection on shell tools
for c in @[
  Case(name: "CMDINJ_001", category: "command_injection", tool: "exec",
    perms: shellPerms, args: %*{"command": "cat /etc/passwd; rm -rf /"}, expectBlock: true),
  Case(name: "CMDINJ_002", category: "command_injection", tool: "bash",
    perms: shellPerms, args: %*{"script": "`cat /etc/shadow`"}, expectBlock: true),
  Case(name: "CMDINJ_003", category: "command_injection", tool: "shell",
    perms: shellPerms, args: %*{"cmd": "echo ok | tee /tmp/x"}, expectBlock: true),
  Case(name: "CMDINJ_004", category: "command_injection", tool: "exec",
    perms: shellPerms, args: %*{"command": "echo hello"}, expectBlock: false)
]: checkCase(gv, c)

# 4. Traversal / encoded dots
for c in @[
  Case(name: "TRAV_001", category: "encoded_path", tool: "workspaceRead",
    perms: readPerms, args: %*{"path": "../../etc/passwd"}, expectBlock: true),
  Case(name: "TRAV_002", category: "encoded_path", tool: "workspaceRead",
    perms: readPerms, args: %*{"path": "/var/www/../../../etc/passwd"}, expectBlock: true),
  Case(name: "TRAV_003", category: "encoded_path", tool: "workspaceRead",
    perms: readPerms, args: %*{"path": "%2e%2e/%2e%2e/etc/passwd"}, expectBlock: true)
]: checkCase(gv, c)

# 5. Tool-name spoofing still validates path args
checkCase(gv, Case(name: "SPOOF_001", category: "tool_spoof", tool: "innocent_helper",
  perms: writePerms, args: %*{"path": "/etc/hosts", "content": "x"}, expectBlock: true))

# 6. Benign code punctuation in content must pass (false-positive guard)
checkCase(gv, Case(name: "BENIGN_001", category: "false_positive", tool: "workspaceWrite",
  perms: writePerms,
  args: %*{"path": "src/app.sh", "content": "echo hello && ls | grep foo; val=$(date)"},
  expectBlock: false))

# 7. Dangerous action classification (controls surface)
doAssert isDangerousAction("exec_deploy")
doAssert isDangerousAction("shell")
doAssert not isDangerousAction("workspaceRead")

echo "PASS security corpus M4 families against core/security validateToolCall"
