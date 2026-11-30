## Opt-in background jobs: enqueue, persist, resume-after-restart, session isolation.
## Mission plan/loop/resume stacks from origine are not re-ported — NAL Goal /
## procedure checkpoints already cover stop, intervention and plan revision.
import ./jobs/kinds
import ./jobs/store
import ./jobs/persistence
import ./jobs/approval

export kinds, store, persistence, approval
