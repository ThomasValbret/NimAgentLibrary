## nimagent/codezero - Opt-In Namespace Entrypoint for Code Zero v0
## ================================================================
## Explicit opt-in module for Code Zero v0 (NOT imported by `src/nimagent.nim`
## so non-coding agents never compile or link Code Zero).
##
## Usage:
##   import nimagent
##   import nimagent/codezero

import ./codezero/[types, fingerprint, patch_guard, runner, fixture, campaign_fixtures, costs_recipe, agent_app]
export types, fingerprint, patch_guard, runner, fixture, campaign_fixtures, costs_recipe, agent_app
