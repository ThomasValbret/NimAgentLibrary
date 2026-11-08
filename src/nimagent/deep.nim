## nimagent/deep - Opt-In Non-Coding Document Investigation & Synthesis Module (Deep v0)
## =====================================================================================
## Explicit opt-in barrel (`import nimagent/deep`). Core SDK consumers and Code Zero /
## NimRed agents do not compile or link Deep unless explicitly imported.

import ./deep/types
import ./deep/verifier
import ./deep/agent_app

export types, verifier, agent_app
