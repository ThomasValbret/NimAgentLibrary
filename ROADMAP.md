# Roadmap

This is a forward-looking map, not the release history. Historical roadmap: [Original at `c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/blob/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba/ROADMAP.md). See [CHANGELOG](CHANGELOG.md) for delivered changes and [capabilities](docs/sdk_capabilities.md) for the current SDK.

## Current development priorities

| Priority | Goal | Completion evidence |
|---|---|---|
| Qualification | Run strict confinement campaigns on provisioned Linux and Windows hosts | Per-host native test logs and reports; no required skipped cases |
| API usability | Keep generic constructors and composition contracts coherent | Installed consumer tests, concise examples, no duplicated role runtime |
| Durable autonomy | Validate interruption, recovery, action reconciliation and verified publication | Independent observations of effects and resources, not just final answers |
| Context and memory | Verify scoped admission, provenance, budget and continuity | Deterministic fixtures and explicitly scoped real-provider tests |
| Documentation | Keep guides, contracts, API map and wiki navigation synchronized | Documentation CI and revision-linked references |

No date or release promise is implied. New release version, tag, package-registry publication or binary distribution requires an explicit maintainer decision. [Publication checklist](PUBLISH_CHECKLIST.md).
