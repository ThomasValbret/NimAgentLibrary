# NimAgentLibrary — future publication gate (inactive)

**Current decision:** the repository is currently visible publicly, while no
open-source SDK release, precompiled SDK product or license change has been
approved. Visibility is not a distribution decision. This gate stays inactive
until the owner takes an explicit license and publication decision.
NimRed is the intended separately commercialized product. Neither publication
nor distribution is authorized by completing this checklist alone.

Before any change of repository visibility, package publication, release,
or licensing model, obtain an explicit decision from the repository owner.

## Rights and product separation

- [ ] Confirm chain of title and permissions for contributions and imported code.
- [ ] Review all earlier Apache-2.0 distributions and ongoing recipient rights.
- [ ] Inventory third-party licenses, notices, generated sources and dependencies.
- [ ] Choose and approve the actual SDK license and distribution scope.
- [ ] Keep NimRed-specific commercial material and releases separate.
- [ ] Decide whether SDK publication would be source-only; no prebuilt SDK
      binaries are assumed or required.

## Technical release preparation, only after authorization

- [ ] Full independent CI and target-specific compatibility tests pass.
- [ ] README, Nimble metadata, package name/version and LICENSE agree.
- [ ] No keys, tokens, private notes, build outputs or hidden datasets ship.
- [ ] A clean distributable source snapshot has been reviewed for sensitive
      history and third-party content.
- [ ] Distribution channels, support policy and versioning have been approved.

### Technical pin recorded for 0.3.0 (does not authorize publication)

Package version `0.3.0` in `nimagent.nimble`, README / Getting started install
procedure, ROADMAP and CHANGELOG agree on Reference commit
`2c8972af2daab88616e9e2a824a171e227248229`. Install by cloning that SHA and
writing `SOURCE_REVISION`; never install from an unpinned `main`. Completing
this technical pin does not flip the inactive publication gate above.

No publication, license transition, or Git history rewrite is performed by
this checklist.
