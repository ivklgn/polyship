---
title: "Keep local diagnostics across worktrees and retries"
status: draft
---

## Goal

Make a run diagnosable from another worktree without a provider transcript. Keep queue experiments separate in @.archcore/ideas/speculative-merge-queue.idea.md.

## Tasks

### Phase 1: Record and inspect a run

1. [ ] T1 Instrument ship and merge with isolated, bounded run storage and failure-safe event capture

   - files: @bin/ship.sh @bin/merge.sh @bin/logs.sh @bin/logs.pl @lab/logs.sh
   - covers: run-logs#1-6, run-logs#10-11, run-logs#F1
   - done when: `lab/logs.sh` passes concurrent, privacy, interruption and retention cases
   - proof: —

2. [ ] T2 Expose history and log selection in the packaged CLI and document recovery steps

   - files: @bin/polyship @bin/logs.pl @lab/polyship-checks.sh @lab/swarm.sh @lab/lock.sh @lab/merge-race.sh @docs/reference.md @lab/logs.sh @.github/scripts/package.sh @.github/workflows/ci.yml @.config/wt.toml @README.md
   - covers: run-logs#7-9, run-logs#F2-F3
   - done when: `lab/polyship-checks.sh && lab/logs.sh` passes release and reader cases
   - proof: —

## Acceptance Criteria

Use a real hook in an isolated repository. Compare the exit code, hook invocation count and landed tree with the original behavior. Read from another worktree after removal, including a prior failure. Run the existing gate.

## Dependencies

Keep Bash 3.2, Git, Perl and Worktrunk. Preserve the laboratory event stream, fd 9 ownership and the existing latest-run files. No remote collector. Include the packaged Perl recorder and the shell adapter when copying scripts into fixtures.

## Declared Delta

- create @.archcore/architecture/run-logs.spec.md for archive storage, readers, privacy and failures
- amend @.archcore/architecture/polyship-cli.spec.md for commands and arguments
- amend @.archcore/architecture/polyship-release.spec.md for packaged recorder files
- amend @.archcore/architecture/ship-sh.spec.md for links between the latest run and archive
- amend @.archcore/architecture/entry-points.doc.md and @.archcore/architecture/configuration.doc.md for the reader and archive mode
- none for the merge policy and first-parent guarantees