---
title: "Test the next branch against a predicted target while the current gate runs"
status: draft
tags:
  - "merge"
  - "queue"
---

## Idea

Deferred on 2026-12-15. For contributors shipping several branches to the same target, try one branch of lookahead. Keep the serial queue in @bin/merge.sh until measurements justify a change.

## Value

The question came from comparing local parallel worktrees with a CI merge queue. In @bin/ship.sh the first check runs outside the lock. A different branch can land during that check. The lock may be free by the time the check ends, yet the result has already gone stale. A burst of three successful merges in one adopter required five checks. Another adopter with shorter checks showed no such repeat in the available sample. The sample covers only recoverable successful runs. It cannot estimate the overall benefit.

The earlier optimization in @bin/merge.sh already reuses the passed commit when Worktrunk can land it unchanged. The remaining question is whether preparing the next candidate early reduces time to land enough to justify extra work.

## Possible Implementation

[assumption] Limit concurrency to two checks. While A tests on M, prepare B on the predicted result of M plus A in isolation. Publish in order under the existing lock. Reuse a check only after proving the actual candidate and gate inputs match. Discard the prediction on failure, conflict, target drift or rejected push. Fall back to the ordinary path when proof is unavailable.

Collect two to three weeks of local run summaries first. Measure overlapping gates, unused passed checks, target changes, failures, lock wait and time to land. Replay matched arrivals against the current flow, cancellation of stale checks and depth-two speculation. Compare p50 and p95 time to land, total test time and resource use. Advance to a proposal only if gains survive contention and recovery tests.

## Risks

Concurrent suites can slow each other down on one host (@measurements/REPORT.md). A failed prediction invalidates later work. A gate may depend on target history or external state. Preserve a tested tree per first-parent merge, the lost-commit checks, crash recovery and remote publication rules. A single check for an entire batch (@lab/merge-batch.sh) cannot certify every intermediate target.