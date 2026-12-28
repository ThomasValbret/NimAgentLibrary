# Receipt: Nimble index preparation (T1 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `5a25dae6142cac0f2d7b65e694e28b53e70635ad` (T4 merged, PR #88)  
**Branch:** `cursor/t1-nimble-index-0884`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/89  
**Scope:** Requalify the package for publication on the Nimble index. No new
features. No package version bump to `0.5.0` (owned by the gel lot). Offline
only. Test: local package build + install from the tarball archive.

**Toolchain (this host):** Linux x86_64, Nim `2.4.0`, Nimble `0.26.2`,
GCC `13.3.0`, Python `3.12.3`.

## Plan (recorded before implementation)

### 1. Package metadata (`nimagent.nimble`)

Audit and complete:

| Field | Current | Action |
|---|---|---|
| `version` | `0.4.0` | **Leave unchanged** — gel 0.5.0 owns the bump |
| `description` | Present | Review for index clarity; adjust only if incomplete |
| Links (`homepage` / docs pointer) | Missing | Add repository homepage (and note doc entry points for the index) |
| `license` | `Apache-2.0` | Confirm agreement with `LICENSE` / `NOTICE` |
| Tasks | Large QA/acceptance set | Confirm present and runnable; no task invention |

Document readiness for a future `0.5.0` Nimble publication without publishing
or tagging in this lot.

### 2. Local build + install from tarball

Step-by-step, recorded in this receipt after execution:

1. Produce the Nimble package archive (`nimble build` / package dump / tarball
   as supported by Nimble 0.26.2 on this toolchain).
2. Install from that archive into an isolated `--nimbleDir`.
3. Confirm the installed package resolves (`nimagent` import path / package
   layout) without `--path:src` from the checkout.
4. Note toolchain: Nim ≥ 2.4.0, Nimble as on PATH for the run.

### 3. README documentation links (Nimble-index reading)

Verify every relative link in `README.md` as it would be followed from the
repository README surfaced on the Nimble package page:

- Target file exists at the linked path.
- Fragment anchors resolve to an existing heading in the target file
  (`#first-steps-with-explicit-construction`,
  `#identified-zip-alternative`).

No new README narrative beyond what metadata readiness requires; do not claim
that a registry release already exists.

### 4. Out of scope

- Gel / version bump to `0.5.0`, annotated tag, registry `nimble publish`.
- Feature code under `src/`.
- Extra automated tests beyond build + install.
- Other lots.

## Delivered

### Metadata (`nimagent.nimble`)

| Field | Value after T1 |
|---|---|
| `version` | `0.4.0` (unchanged; gel owns `0.5.0`) |
| `author` | `Quentin Valbret` (aligned with `LICENSE` / `NOTICE` copyright) |
| `description` | Aligned with README: native-capable agents, typed tools, inspectable results |
| `license` | `Apache-2.0` (agrees with `LICENSE`, `NOTICE`, Apache gate) |
| Links | Comment block records intended `packages.json` `url` / `web` / `method` / `tags`. Nimble **0.26.2** has no `homepage`/`web` identifier inside `.nimble` files (undeclared → parse failure); registry links are set at `nimble publish` from the git remote + publish prompt |
| Tasks | Unchanged set: `test`, `examples`, `sdk_*_acceptance`, `wave*_acceptance`, `decision_bench`, `code_zero`, `sdk_capabilities_acceptance` — all listed by `nimble tasks`; `nimble check` **PASS** |

Suggested registry tags (for gel/owner at publish): `agent`, `ai`, `llm`, `sdk`,
`tools`, `mcp`, `offline`.  
Intended `url` / `web`: `https://github.com/ThomasValbret/NimAgentLibrary`.

`README.md` notes that install-by-name is still not established, while metadata
is prepared for a future **0.5.0** index entry. `CHANGELOG` Unreleased records
this lot.

### Local tarball construction + install (verification)

Library packages have no `bin` key, so `nimble build` reports
`Nothing to build` (exit 0). The package artefact verified here is a **source
tarball** of the tree, then `nimble install` from the extracted archive into an
isolated Nimble directory (the same shape as a GitHub `/tarball/` fetch).

Exact steps run on this host against implementation commit
`dd77ba2d1b73e58e93b16de6659ee6320557207d`:

```bash
export PATH="$HOME/.local/nim-2.4.0/bin:$PATH"   # Nim 2.4.0 / Nimble 0.26.2
cd /path/to/NimAgentLibrary
T1_SHA=dd77ba2d1b73e58e93b16de6659ee6320557207d
WORKDIR=$(mktemp -d /tmp/nimagent-t1-XXXX)

git archive --format=tar.gz --prefix=nimagent-src/ \
  -o "$WORKDIR/nimagent-0.4.0.tar.gz" "$T1_SHA"
sha256sum "$WORKDIR/nimagent-0.4.0.tar.gz"

mkdir -p "$WORKDIR/extract"
tar -xzf "$WORKDIR/nimagent-0.4.0.tar.gz" -C "$WORKDIR/extract"

NIMBLE_ROOT="$WORKDIR/nimble-local"
(cd "$WORKDIR/extract/nimagent-src" && \
  nimble --nimbleDir:"$NIMBLE_ROOT" -y install)

# Consumer without --path:src
mkdir -p "$WORKDIR/consumer"
cat > "$WORKDIR/consumer/hello.nim" <<'EOF'
import nimagent
echo "imported ok"
EOF
nim c --nimblePath:"$NIMBLE_ROOT/pkgs2" -d:nimagentProfile=offline \
  -o:"$WORKDIR/hello" "$WORKDIR/consumer/hello.nim"
"$WORKDIR/hello"
```

Observed results:

| Check | Result |
|---|---|
| `nimble check` | **PASS** — package valid |
| `nimble dump` | name `nimagent`, version `0.4.0`, license `Apache-2.0`, author `Quentin Valbret` |
| `nimble build` | Nothing to build (library; exit 0) |
| Tarball | `nimagent-0.4.0.tar.gz`, 1 874 333 bytes |
| `nimble install` from extract | **PASS** → `pkgs2/nimagent-0.4.0-b2fa542f05ab34bb9da1fe6808b6c8776620bfd8/` |
| `skipDirs` honour | `docs`, `tests`, `examples`, `scripts`, `build` absent from install |
| Installed `.nim` count | 195 |
| Root `LICENSE`/`NOTICE`/`README` in pkgs2 | Absent — expected with `srcDir = "src"` (Nimble installs from `src/` only; license text remains in the git tree / index README page) |
| Consumer `import nimagent` | **PASS** — prints `imported ok` (no `--path:src`) |
| `python3 scripts/qa/check_apache_license.py` | **PASS** |

**Tarball SHA-256 (git archive of `dd77ba2d…`):**
`9115e77783b8116ed66fee906feccadc96872893b351db3c7bd973a201054428`

### README links (as read from the Nimble index / GitHub README)

All relative links in `README.md` resolve:

| Link | Status |
|---|---|
| `docs/getting_started.md#first-steps-with-explicit-construction` | OK (file + anchor) |
| `LICENSE` | OK |
| `NOTICE` | OK |
| `CHANGELOG.md` | OK |
| `docs/agent_composition.md` | OK |
| `docs/getting_started.md#identified-zip-alternative` | OK (file + anchor) |
| `docs/compiled_control.md` | OK |
| `docs/getting_started.md` | OK |
| `docs/tools.md` | OK |
| `docs/provider_setup.md` | OK |
| `docs/compiled_agents.md` | OK |
| `docs/qa/sdk_cli_real_delivery.md` | OK |
| `docs/qa/platform_matrix.md` | OK |

Bare example paths cited in README (`examples/example_mission_trace.nim`,
`examples/example_provider_router.nim`) exist.

## Verifications

| Check | Result |
|---|---|
| Metadata completeness (desc / links note / license / tasks) | Done; version left at `0.4.0` |
| Local tarball → install → import | **PASS** (steps above) |
| README relative links + anchors | **PASS** (13/13) |
| Apache license gate | **PASS** |
| New automated tests | None (consigne) |
| `src/` feature changes | None |
| Version bump / tag / `nimble publish` | Not done (gel / owner) |

## Gaps / decisions awaiting mandate

- **Registry submit:** `nimble publish` / PR to `nim-lang/packages` and any
  install-by-name claim wait for gel `0.5.0` + owner authorization.
- **pkgs2 license files:** shipping `LICENSE`/`NOTICE` inside the installed
  package would require a packaging-layout change (Nimble `installFiles` with
  `srcDir` resolves under `src/`, and enabling whitelist mode without also
  listing sources drops the library). Left as-is; same behaviour as typical
  `srcDir` packages (e.g. jsony). Mandate needed before restructuring.
- **Author field:** changed from `nimagent maintainers` to `Quentin Valbret` to
  match Apache copyright; no other identity fields touched.
