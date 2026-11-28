# Verified construction, coexistence and public web fetch

Tested commit `d3041d2880d92936b80f5683d7838f305aaea01d`, parent `9cf281771e28fd4560711d0148063871c39a0051`. The delivery commit adds this receipt. All application runs used local fixtures or offline providers. The primary worktree and the preceding three branches were left intact.

## Construction and budgets

The same independently compiled consumer registered an inferred `llmTool` on the previous installed package. This candidate rejects it with `Explicit tool permissions required for echoText`. Explicit contradictions fail, while `requireExplicitPermissions: false` admits the legacy declaration. `newAgent`, `newOfflineAgent` and explicit registry/session/journal injection retain their contracts. The strict registry checks the native author's declarations. A callback can do more than it declares.

A test holds two provider futures open on one event loop. Direct and ReAct have distinct controls, storage, sessions, journals, inference and transport counters. ReAct finishes while Direct is still pending. Both terminal events match their own run and session. Refusing another Direct inference leaves ReAct able to use its remaining allowance. The sole deliberately shared SDK resource is a locked parent POST registry, which counts three simulated sends across the two child ledgers. Thread-local raw exchange capture requires serialized use. Separate OS threads and competing durable-store writers were outside this test.

Existing budget tests run on this code. Zero allows ReAct to pass ten steps and requests an uncapped inference or POST ledger for a fresh session. Reopening a finite session preserves its ceiling and consumed reservations. Zero context selects a technical window. Inspect the configured context ceiling, the locally bounded window and the optional known adapter capacity separately. Procedures and bounded delegation retain their own admission rules. No money or price table is required. [Execution and sharing contract](../explicit_execution.md)

## Web reader

The Linux reader uses an independent system libcurl transfer per GET. The socket callback admits or refuses the concrete peer address and port. A host-supplied resolver may pin a candidate while the URL retains its original DNS authority. The body callback checks the remaining capacity before extending the buffer. The host can supply a cancellation token and CA bundle. [libcurl socket callback](https://curl.se/libcurl/c/CURLOPT_OPENSOCKETFUNCTION.html) · [libcurl body callback](https://curl.se/libcurl/c/CURLOPT_WRITEFUNCTION.html)

Executed `bash scripts/qa/public_fetch.sh` using a private mount and network namespace, loopback only, Linux x86-64, Nim 2.4.0, libcurl 8.5.0 and OpenSSL 3.0.13. The servers verified HTTP/IPv4, HTTP/IPv6 and HTTPS. The HTTPS witness required the intended SNI and Host. Wrong hostname and untrusted issuer failed before a GET. A changing host resolver was called once. A system-resolved private address received no GET. A redirect received no follow-up. For a response over 32 bytes without a length header, a slow response, and host cancellation, the server saw the pending connection close and the caller received the distinct code. Sensitive query text was absent from the failure diagnostic. A session that records tool arguments can retain the original URL and needs the host’s normal data protections. A dispatch refusal emitted a correlated failed tool action. The isolated routing table and fixture CA attest only this setup. DNS and routing infrastructure, trust anchors and an arbitrary host-supplied resolver remain host dependencies. An offline-profile probe returned `network_disabled` before resolver invocation or transfer module compilation.

Chronos 4.4.1 (`38d45a837f3a9d51e5851615322bf48c90f7ac69`, Nimble package checksum) reproduced the prior unlisted exception at `http_compat.nim:194`. A temporary callback-annotation change exposed independent incompatible effects in cognitive security, registry and transport code. The candidate rejects `-d:useChronos` at compilation with a diagnostic directing developers to the standard dispatcher. No Chronos HTTP runtime qualification is claimed.

## Reproduction and results

| Command | Scope | Result |
| --- | --- | --- |
| `nim c -r --path:src tests/test_builtin_tools.nim` | Public policy and tool/registry boundaries | 8 passed |
| `nim c -r -d:ssl --path:src tests/test_phase3_features.nim` | Construction, concurrency, budgets and dispatch | 15 passed |
| `bash scripts/qa/public_fetch.sh` | Isolated sockets, local TLS, cancellation | Exit 0 |
| `bash scripts/qa/explicit_consumers.sh` | Installed package, separate external project, no injected source path | Exit 0 |
| `bash scripts/qa/integration_ci.sh` | Docker, Nim 2.4.0, external network disabled, including A1/A2 | 9 steps passed, 953 exhaustive cases passed, 1 optional reference MCP server skipped |
| `nim check --nimblePath:<isolated-pkgs2> -d:useChronos --path:src src/nimagent.nim` | Explicit backend exclusion | Expected compiler refusal |

Installed package `nimagent-0.2.0-da0dade99bef6a2db0d516e03a9d9db1f79988e7`, 141 matching Nim sources. Four supplementary installed-profile builds ran the direct component-injection and strict-facade probes under standard, Ollama, offline with skills, and offline with vector memory. The external acceptance exercised help, closed controls, typed preference persistence across processes, two loopback POSTs, the actual tool result, role selection and revisioned context. The following counts come from the compiler trace. ELF dependencies come from the linked programs.

| Program | SDK modules | Release bytes | ELF NEEDED |
| --- | ---: | ---: | --- |
| Slate | 42 | 1,059,800 | libc |
| Metronome | 49 | 3,832,304 | libm, libc |
| Atlas | 47 | 1,763,264 | libm, libc |

## Integration decision

The stack order is #41, #42, #43, then #44. At the checked refs each base was an ancestor of the head. `git merge-tree --write-tree` produced the corresponding head tree for all four. Recheck main, the PR heads, protections and trees at integration time. Preserve parents with merge commits and retarget each dependent PR to main after its predecessor lands. Requalify executable differences if the base advances. The #41 delivery differs from its tested SHA only by `docs/qa/local_controls.md`. The #42 head is its tested SHA. The #43 delivery adds only `docs/qa/explicit_construction.md` to its tested SHA. The previous two complete Docker receipt sets were checksum-verified.

GitHub Actions recorded no test execution on these heads. The #41 job had runner ID zero and no steps. The workflow base filters did not start a run on the three dependent PRs. No merge, real LLM inference or package-registry publication was performed.

## Evidence

Archive `/opt/NimAgentLibrary-qualification/20261128-sdk-final-d3041d2`. The compiler reports, consumer sources, probes and raw receipts are stored there. The isolated fetch harness is versioned under `scripts/qa/public_fetch.sh` and `tests/public_fetch_fixture.py`.

| Archive path | SHA-256 |
| --- | --- |
| `tls.log` | `a6d9d10b5e9eaff261eae6aa06c8558a18adbb2eec9fb871ad47e2d018cc7999` |
| `builtin.log` | `fd56bf66b48767afedad38b0e4204a2cb4f5791075d335a55f6ec4f733cceab6` |
| `phase.log` | `e95128bf17927a12863f388d5c37326d66b4365733f087aa7a208b74391350e8` |
| `strict-before.log` | `a385126b02e7ca453f3c5b8f3aa42304671f86b0fbceef30cf386a47fac0e7c7` |
| `strict-after.log` | `a0bec58f7991544924f6ad8169af3e007b765b11cd9a86ad083dc7488e6a17c4` |
| `profiles.log` | `54de1a8fdee59af94a18428fff649b6bc81168d31b1bbe8e9d418fc9ddb4a8fd` |
| `offline-web.log` | `f7cfc1de9d1a22a586abd21deed40877fc6a8faad012b7cdb15325ea3442aece` |
| `chronos-before.log` | `9406a2854222a97aee073a8685259839b52ae9777f7736da2809e773fd66e740` |
| `chronos-probe.log` | `3e6da509b5fdce1195497a49257a4ed8ba8ed0dedd07415eaf70935a53f82fde` |
| `chronos-after.log` | `27851fe9b50b98a8bb441a655f936159fa6f3dd016d1315463fb8e2f591d8360` |
| `package.log` | `cd276c9fe1621d1b8dbd643dd685f7e500537d8e019ffafffc22aff3d5b9e128` |
| `installed/hashes` | `8d235d120cee3720792810e6a582daaf495e9670b9a7a4d056b1de7eb0a167f3` |
| `stack.log` | `4a984429d36e4de89e584e7102090893463b01fed032b496567a74436590ef43` |
| `integration-receipt/summary` | `4cb1d0c13ba24e4a95010e241c69141c8d1cd47536c552f3986ed9a7aef8e29e` |
| `integration-receipt/logs.sha256` | `c6184bf743d0774e66d8b815a43ab246bc74aff05e08213e3766b81b35b62978` |
| `integration-receipt/exhaustive.log` | `8e51b0b34ce28bb26a4aeba72d7cd0a866fe88e888fac820fa5f3c11c0f9fb21` |
