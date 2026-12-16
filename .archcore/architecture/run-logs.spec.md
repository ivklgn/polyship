---
title: "Repository run logs and history"
status: accepted
tags:
  - "logs"
  - "ship"
---

## Purpose & Scope

People and agents need to find the right attempt after a retry, a concurrent ship or worktree removal. This contract covers the repository archive, distinct from the latest worktree output in @bin/ship.sh. The merge policy in @bin/merge.sh stays unchanged.

## Surface

- The archive lives under the Git common directory in `polyship/logs/`. Each dated run directory holds one result.json and, in full mode, text logs. The shared polyship.log holds timestamped key-value events.
- `polyship history [--json]` lists runs across worktrees. `polyship logs [ID] [--stage NAME] [--path] [--follow]` selects output. `--all` selects the shared journal. `--prune` applies retention. Both commands support `-C DIR`.
- Modes for ship and merge are `-o logs=full|summary|off`. Summary is the default. Keep metadata for 90 days and full output for 7 days within 500 MiB per repository. Apply retention at the next archived run or explicit prune. Archive settings leave the current worktree's latest output contract intact.

## Normative Behavior

1. WHEN recording starts, the recorder MUST assign a unique run ID shared across all merge rounds.
2. WHEN a stage starts or ends, the recorder MUST log its boundary with a timestamp and run ID.
3. WHEN a run ends normally, the recorder MUST atomically publish a versioned result with the actual exit code.
4. WHEN full mode is active, the recorder MUST isolate diagnostic output by run and attempt.
5. WHEN summary mode is active, the recorder MUST exclude raw output from the archive.
6. WHEN logging is off, the recorder MUST skip the archive entirely.
7. WHEN an ID is omitted, logs MUST select the current worktree's latest archived run.
8. WHEN an ID is supplied, logs MUST resolve it across worktrees in the same repository.
9. WHEN history runs, it MUST distinguish active, interrupted and finished runs.
10. WHEN pruning, the recorder MUST preserve active runs and unrelated files.
11. WHEN a run starts and finishes, the recorder MUST identify the archived run in terminal diagnostics.
12. WHILE ship or merge waits on a stage, the output writer MUST report the stage and elapsed whole minutes on stderr every 60 seconds in all archive modes. Each stage starts its own timer. During a merge round only merge reports the wait.
13. Status lines MUST stay out of agent verdicts, raw test output and the summary journal. The timer MUST stop when its owner exits, including when a reviewer outlives a killed ship (R24).

## Constraints & Invariants

Archive files are private to the current user. Event fields exclude raw commands, prompts, test output and credentials. Detailed output can contain sensitive data. The recorder distinguishes time waiting for the lock from time holding it. Worktrunk gate requests are distinct from observed checks. Missing observations stay unknown. Readers never change Git state.

## Failure Behavior

1. IF archival fails, THEN the recorder MUST warn without changing the command's exit status or merge behavior.
2. IF the requested output is missing, THEN logs MUST report the gap without substituting another run.
3. IF a selector is invalid or ambiguous, THEN logs MUST reject it without reading arbitrary paths.

## Conformance

Exercise the CLI in isolated repositories with competing worktrees, failed tests, forced interruption, unavailable storage, pruning and the installed release. Compare the recorded outcomes to the direct command results.