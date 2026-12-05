# NimAgentLibrary — publication checklist

**Current decision:** the SDK source tree is licensed under Apache License 2.0
([LICENSE](LICENSE), [NOTICE](NOTICE), `license = "Apache-2.0"` in
`nimagent.nimble`). Completing this checklist is still required before a
package-registry publication, tagged release, or precompiled SDK distribution.
NimRed remains a separately commercialized product and is not licensed or
shipped by this checklist alone.

Before any package publication, annotated release tag, or binary SDK
distribution, obtain an explicit decision from the repository owner.

## Rights and notices

- [x] SDK license selected: Apache License 2.0 (lot L1).
- [x] `LICENSE`, `NOTICE`, and Nimble `license` field agree on Apache-2.0.
- [ ] Confirm chain of title and permissions for contributions and imported code.
- [ ] Review earlier Apache-2.0 distributions and the interim private-notice
      period retained in Git history.
- [ ] Inventory third-party / system library notices (stdlib Nim; host libcurl
      and OpenSSL per SECURITY.md) before any binary redistribution.
- [ ] Keep NimRed-specific commercial material and releases separate.
- [ ] Decide whether a given release is source-only; no prebuilt SDK binaries
      are assumed or required by the Apache-2.0 source license alone.

## Technical release preparation, only after authorization

- [ ] Full independent CI and target-specific compatibility tests pass.
- [ ] README, Nimble metadata, package name/version and LICENSE agree.
- [ ] No keys, tokens, private notes, build outputs or hidden datasets ship.
- [ ] A clean distributable source snapshot has been reviewed for sensitive
      history and third-party content.
- [ ] Distribution channels, support policy and versioning have been approved.

### Technical pin recorded for 0.3.0 (does not authorize a registry release)

Package version `0.3.0` in `nimagent.nimble`, README / Getting started install
procedure, ROADMAP and CHANGELOG agree on Reference commit
`2c8972af2daab88616e9e2a824a171e227248229`. Install by cloning that SHA and
writing `SOURCE_REVISION`; never install from an unpinned `main`. Completing
this technical pin does not publish a package-registry release.

### Technical pin recorded for 0.4.0 (historical)

Package version `0.4.0`, Reference commit
`4088a2566703119edcef134e4a6d2a960e9427cd` (merge #72 L6 finalisation),
annotated tag `v0.4.0`.

### Technical pin recorded for 0.5.0 (historical)

Package version `0.5.0`, Reference commit
`305f8032c036f052deece66f1fc169297e51905d` (merge #90 gel 0.5.0),
annotated tag `v0.5.0`.

### Technical pin recorded for 0.5.1 (does not authorize a registry release)

Package version `0.5.1` in `nimagent.nimble`, README / Getting started install
procedure, ROADMAP and CHANGELOG agree on the Reference commit for 0.5.1
(`6d840e9838d1bd319f025e2a3ec00f06f9390648`, merge #103; annotated tag
`v0.5.1`). Install by cloning that SHA and writing `SOURCE_REVISION`; never
install from an unpinned `main`. Completing this technical pin does not publish
a package-registry release. Tag `v0.5.0` remains on `305f8032…` and is not
moved.

## Documentation at release

- [ ] Pin README and installation examples to the new authorized release; update the main/release distinction.
- [ ] Refresh [module inventory](docs/reference/module-index.md), [platform coverage](docs/reference/platforms.md) and [changelog](CHANGELOG.md).
- [ ] Pass documentation checks and synchronize the curated wiki after merge; verify the wiki URL separately.
