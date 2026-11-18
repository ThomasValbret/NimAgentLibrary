"""One-file read-only MCP stdio fixture for V3-R1 external consumer tests."""
import json
from pathlib import Path
import sys

approved = Path(sys.argv[1]).resolve(strict=True)
log_path = Path(sys.argv[2])
for line in sys.stdin:
    request = json.loads(line)
    method = request.get("method")
    ident = request.get("id")
    if ident is None:
        continue
    if method == "initialize":
        result = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}},
                  "serverInfo": {"name": "V3-R1-readonly-fixture", "version": "1.0.0"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "read_value", "description": "Read the one host-approved file",
                  "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}},
                                  "required": ["path"], "additionalProperties": False}}]}
    elif method == "tools/call":
        params = request["params"]
        try:
            candidate = Path(params["arguments"]["path"]).resolve(strict=True)
        except (OSError, KeyError, TypeError):
            candidate = None
        allowed = params.get("name") == "read_value" and candidate == approved
        log_path.parent.mkdir(parents=True, exist_ok=True)
        with log_path.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps({"id": ident, "method": method, "allowed": allowed}) + "\n")
        if allowed:
            content = approved.read_text(encoding="utf-8")
            result = {"content": [{"type": "text", "text": content}],
                      "structuredContent": {"content": content}}
        else:
            result = {"isError": True, "content": [{"type": "text", "text": "source not approved"}]}
    else:
        print(json.dumps({"jsonrpc": "2.0", "id": ident,
                          "error": {"code": -32601, "message": "method unsupported"}}), flush=True)
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": ident, "result": result}), flush=True)
