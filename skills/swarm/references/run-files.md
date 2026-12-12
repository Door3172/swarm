# Run files

A run keeps its state in `.swarm/runs/<run id>/` at the root of the user's
repository. You create and update these files yourself, with Bash for
directories and git, and the Write tool for file contents.

## Creating a run

1. **Run id**: the local time as `YYYYMMDD-HHMMSS` (`date +%Y%m%d-%H%M%S`),
   a dash, and a short slug of the task: lowercase, `a-z0-9` and dashes, at
   most 40 characters. Example: `20261212-153000-dark-mode`.
2. **Base**: the commit the sessions start from, `git rev-parse HEAD`, and
   the branch it is on, `git rev-parse --abbrev-ref HEAD`.
3. **Keep `.swarm/` out of git** without touching the repository's own
   files: the exclude file is `$(git rev-parse --git-common-dir)/info/exclude`.
   Add a `.swarm/` line to it if it has none.
4. **Write** `run.json`, `plan.md` and `sessions/<k>/task.md` for every lane.

## Layout

```
.swarm/runs/<run id>/
  run.json              settings, base, and one entry per lane
  plan.md               the task, the lanes, the contracts, how to verify
  sessions/<k>/
    task.md             the lane's task
    prompt.md           the lane's full brief: rules + task
    report.md           the session's final report
    agents.json         cli: the drone definition
    result.json         cli: the session's JSON output
    stderr.log          cli: its error output
    exit_code           cli: written when the process ends
  wt/s<k>/              cli: the lane's worktree
  wt/merged/            the merge worktree
```

## run.json

```json
{
  "run_id": "20261212-153000-dark-mode",
  "task": "Add dark mode to the settings page, the profile page and the emails",
  "created": "2026-12-12 15:30:00",
  "engine": "cli",
  "base_sha": "<full sha>",
  "base_branch": "main",
  "sessions": 3,
  "subagents": 2,
  "session_model": null,
  "subagent_model": null,
  "effort": null,
  "budget_usd": 5,
  "permission_mode": "acceptEdits",
  "allowed_tools": [],
  "lanes": [
    {
      "k": 1,
      "title": "settings page",
      "branch": "swarm/20261212-153000-dark-mode/s1",
      "worktree": ".swarm/runs/20261212-153000-dark-mode/wt/s1",
      "session_id": null,
      "task_id": null,
      "state": "planned"
    }
  ],
  "merged": []
}
```

`state` is one of `planned`, `running`, `done`, `partial`, `blocked`,
`failed`, `stopped`. Update the file whenever you learn something: a branch,
a session id, a background task id, a state, a merged lane.

## task.md

```markdown
## Goal
What this lane delivers, in 2-4 sentences.

## You own
- path/or/glob ... (only these may change)

## Do not touch
- what other lanes own, and anything else off limits

## Contracts
The shared interfaces, copied word for word from the plan.

## Done when
- concrete acceptance criteria
- the command that checks them, if there is one

## Notes
Pointers that save the session time: where things live, conventions to follow.
```

## Building prompt.md (a lane's brief)

Start from [session-rules.md](session-rules.md). Its blocks between
`<!-- if:TAG -->` and `<!-- /if -->` apply only to some runs. Keep a block
when its tag applies, drop it otherwise, and drop every marker line:

| Tag | Applies when |
|---|---|
| `cli` | the engine is cli |
| `desktop` | the engine is desktop |
| `drones` | subagents > 0 |
| `nodrones` | subagents = 0 |
| `cli-drones` | cli and subagents > 0 |
| `desktop-drones` | desktop and subagents > 0 |

Replace the placeholders: `{{RUN_ID}}`, `{{K}}` (the lane number), `{{N}}`
(the number of lanes), `{{SUBAGENTS}}`, `{{BRANCH}}` (the lane's branch),
and `{{DRONE_MODEL}}`: `` , with `model: "<subagent_model>"` `` when a drone
model is set, otherwise nothing.

Then append a line `---`, a heading `# Your workstream (session <k> of <N>)`
and the lane's `task.md`. Write the result to `sessions/<k>/prompt.md`, and
check that no `{{` and no `<!--` is left in it.
