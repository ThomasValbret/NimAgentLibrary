# A local MCP server in a NimAgent agent

> **Language.** This is the English translation. The French text in [`mcp_local.fr.md`](mcp_local.fr.md) is the reference if the two diverge.

The extension is optional: `import nimagent` remains the ordinary path.
Adding `import nimagent/mcp` lets you connect a stdio server approved by
the host. No third-party Nim package is required; an agent without this import
does not compile the MCP client.

```nim
import nimagent
import nimagent/mcp

let client = waitFor connectMcpStdio("node", @[serverJs, allowedDirectory])
let tools = waitFor client.discoverMcpTools(@["read_text_file"], namespace = "files",
  permissions = {tpSafe, tpReadOnly, tpNoNetwork})
let agent = newAgent(tools = tools)
# L’agent utilise files__read_text_file par son registre/dispatch ordinaires.
# Après utilisation :
let closed = waitFor client.close()
doAssert closed.stopped
```

The client chooses neither executable, arguments, environment, allowlist, nor permissions
from model text. By default, only PATH and the locale are passed to the
server; additional variables are an explicit host choice.
Default adapter permissions require confirmation: the example
above is an explicit local-read declaration by the host, not trust
granted to the server’s `readOnlyHint`.

See [the contract and its limits](contracts/mcp.md) and
[the example without inference](../examples/example_mcp_local.nim). Protocol version
**2025-06-18**, empty client capabilities; unsupported functions
are refused. Remote descriptions and instructions are not injected
into the agent’s instructions.

## Reproducible checks

`tests/test_mcp_client.nim` uses a deterministic local Python server. It verifies
real processes and bytes: negotiation, pagination, out-of-order replies,
notifications, roots refusal, known errors distinct from a negative result,
shared mandate, schema invalidation, missing process, invalid JSON, bad
protocol revisions, oversized stdout/stderr, timeout, stopped descendant,
and an effect already written before a lost reply that remains indeterminate without replay.
The same grouped cases also cover incomplete/null valid JSON, tool results
badly typed after an effect, and invalid content blocks. A `{}` reply
after an effect causes neither a crash nor a known terminal failure: it stays indeterminate.

Independent interop: official reference server
[`@modelcontextprotocol/server-filesystem@2025.8.21`](https://www.npmjs.com/package/@modelcontextprotocol/server-filesystem/v/2025.8.21),
installed in an isolated npm prefix. Separate runtime dependencies: qualified Node.js **22.21.1** (the server’s dependencies require Node20 or
>=22), the server package, `@modelcontextprotocol/sdk@1.17.0` and `zod@3.25.76`
locked; these are
not NimAgent compile dependencies. The server is launched directly
with `node .../dist/index.js FIXTURE_DIRECTORY`, and only `read_text_file` is exposed
to the agent. The test reads expected bytes in a synthetic directory and
confirms process stop. No model or paid-service access.

```sh
mkdir -p build/X/independent
cp tests/fixtures/mcp/independent/package*.json build/X/independent/
# Placer un Node >=22 qualifié sur PATH.
npm ci --prefix build/X/independent --ignore-scripts --no-audit --no-fund
NIMAGENT_MCP_FILESYSTEM_JS="$PWD/build/X/independent/node_modules/@modelcontextprotocol/server-filesystem/dist/index.js" \
  nim c --path:src -r tests/test_mcp_client.nim
```

The independent test is marked ignored if that variable is not provided; its
success must not be inferred from the fixtures’ success. The dated npm version is
deprecated by its publisher in favor of semantic versioning; this receipt
identifies a tested interop version, not a deployment recommendation.
The registry precheck attempted by the coordinator timed out without a verdict: it
therefore constitutes no validation of this server.

The name/version announced in initialize is `secure-filesystem-server / 0.2.0`;
it is distinct from the npm package version. The first unlocked npm resolution
failed: Zod4 returned a schema reduced to `$schema` without
`type:object`. Pinning SDK1.17.0/Zod3.25.76 restores the schemas; the client was
not loosened. A read also succeeded under Node18.19.1, but dependency
engines constraints make it unqualified for this server in general.
The recipe lock allows `npm ci` in a fresh prefix, with no Node packages in the SDK.
