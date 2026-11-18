"""Wave2 readonly MCP fixture, with explicit refusal of absent/unapproved paths."""
import json
from pathlib import Path
import sys

approved = Path(sys.argv[1]).resolve(strict=True)
for line in sys.stdin:
    request = json.loads(line)
    method = request.get('method')
    ident = request.get('id')
    if ident is None:
        continue
    if method == 'initialize':
        result = {'protocolVersion': '2025-06-18', 'capabilities': {'tools': {}},
                  'serverInfo': {'name': 'Q-readonly-source', 'version': '1.0.0'}}
    elif method == 'tools/list':
        result = {'tools': [{'name': 'read_value', 'description': 'Read the host-approved source',
                  'inputSchema': {'type': 'object', 'properties': {'path': {'type': 'string'}},
                                  'required': ['path'], 'additionalProperties': False}}]}
    elif method == 'tools/call':
        params = request['params']
        try:
            candidate = Path(params['arguments']['path']).resolve(strict=True)
        except (OSError, KeyError, TypeError):
            candidate = None
        if params['name'] != 'read_value' or candidate != approved:
            result = {'isError': True, 'content': [{'type': 'text', 'text': 'source not approved'}]}
        else:
            content = approved.read_text(encoding='utf-8')
            result = {'content': [{'type': 'text', 'text': content}],
                      'structuredContent': {'content': content}}
    else:
        print(json.dumps({'jsonrpc': '2.0', 'id': ident,
                          'error': {'code': -32601, 'message': 'method unsupported'}}), flush=True)
        continue
    print(json.dumps({'jsonrpc': '2.0', 'id': ident, 'result': result}), flush=True)
