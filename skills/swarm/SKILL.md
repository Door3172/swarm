---
name: swarm
description: Split one big job across several parallel Claude Code sessions, each in its own git worktree and branch, where every session speeds itself up with its own subagents; then verify and merge the results. Session and subagent counts are configurable so the cost fits the budget. Runs only when the user types /swarm.
argument-hint: "[--preset lurk|chat|swarm] [--sessions N] [--subagents M] [--budget USD] [--yes] <task>  |  status | stop | merge | clean | list | doctor [run]"
disable-model-invocation: true
---

# /swarm

One job, many sessions, each session with its own drones:

```
you ─ /swarm <task>
        │  plan: split the job into N lanes that do not overlap
        ├── session 1 (worktree, branch swarm/<run>/s1) ── up to M drones
        ├── session 2 (worktree, branch swarm/<run>/s2) ── up to M drones
        └── session N ...
        │  verify every lane, merge into swarm/<run>/merged, test
        └─ report back; nothing touches the user's branch without a yes
```

You are the **coordinator**. You plan, launch, check and merge. The sessions
do the work. The helper script does the mechanical parts:

```
SWARM="${CLAUDE_SKILL_DIR}/scripts/swarm.sh"
bash "$SWARM" <command> ...
```

Run it with the Bash tool (Git Bash on Windows), from inside the user's
repository. `bash "$SWARM" --help` lists every command.

The user typed: `$ARGUMENTS`

## 0. Pick the command

The first word of the arguments decides:

| First word | Do |
|---|---|
| `status [run]` | `bash "$SWARM" status [run]`, then summarize it in a few lines. |
| `list` | `bash "$SWARM" list`. |
| `stop [run]` | Confirm with the user, then `bash "$SWARM" stop <run>`. |
| `launch [run]` | A run planned with `--dry-run`: step 2, then step 4 and on, for that run. |
| `merge [run]` | Steps 6 and 7 for that run. |
| `clean [run]` | The cleanup in step 8 for that run. |
| `doctor` | `bash "$SWARM" doctor` and explain anything that is not ok. |
| anything else | It is a task: start at step 1. |

With no run given, the script uses the latest run. Empty arguments: ask what
job to swarm, and show the current settings (step 1).

## 1. Settings

Settings are merged in this order, later wins:

1. Built-in defaults: the `chat` preset, `permission_mode: acceptEdits`,
   `confirm: true`, `max_sessions: 8`, `max_subagents: 8`.
2. `~/.claude/swarm.json` (the user's own defaults), if it exists.
3. `.claude/swarm.json` in the repository, if it exists.
4. `--preset` from the arguments.
5. Every other flag in the arguments.

Read the files with the Read tool; a missing file is not an error. A
`preset` key in a file expands first and the file's other keys override it.
Full reference: [config](${CLAUDE_SKILL_DIR}/references/config.md).

| Preset | sessions | subagents per session | budget per session | drone model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | $2 | `sonnet` |
| `chat` (default) | 3 | 2 | $5 | same as session |
| `swarm` | 6 | 4 | $15 | same as session |

Flags: `--sessions N`, `--subagents M` (0 = no drones), `--budget USD` (per
session; `none` removes the cap), `--model X` (session model),
`--subagent-model Y`, `--effort E`, `--permission-mode P`, `--yes` (skip the
launch confirmation), `--dry-run` (plan only, launch nothing).

Clamp `sessions` to `max_sessions` and `subagents` to `max_subagents`, and
tell the user when you clamped. Never raise a budget or a count the user did
not ask for.

## 2. Preflight

Run `bash "$SWARM" doctor`. If it does not end with `ready`, stop and tell
the user what to fix, in their words:

- **Not logged in**: the sessions run as separate `claude` processes, outside
  the current app or terminal session, so the CLI needs its own login. Give
  them the exact `auth login` command the doctor printed, to run in their own
  terminal. Never run a login yourself.
- **Uncommitted changes**: sessions start from `HEAD` and will not see them.
  Ask whether to go on without them or to let them commit first.
- **No git repo / no commits**: swarm needs git worktrees. Say so and stop.

## 3. Plan the lanes

Read enough of the repository to split the job well: the layout, the files
the task touches, how it is built and tested. Then split the task into
**lanes**, one per session:

- **Independent**: a lane never waits for another lane's result.
- **Disjoint**: no two lanes own the same file. Name what each lane owns
  (files, folders, modules) and what it must not touch.
- **Contracted**: where lanes meet (a shared type, an API, a file format, a
  function signature), write the contract into the plan, word for word, and
  copy it into every lane that uses it. Sessions code against the contract
  without seeing each other.
- **Checkable**: every lane has acceptance criteria and the command that
  checks them, if there is one.
- **Sized for drones**: a lane should hold enough work for its session to
  split it across its subagents.

Use fewer sessions than configured when the job does not split that far, and
say why. Never pad a lane to fill a slot. If the job cannot be split at all,
tell the user that /swarm is the wrong tool for it and stop.

Create the run, then write the plan into it:

```
bash "$SWARM" init --sessions <N> --subagents <M> --task-slug "<3-5 words>" \
  [--budget <USD>] [--model <X>] [--subagent-model <Y>] [--effort <E>] \
  --permission-mode <P> [--allowed-tools "<A>,<B>"]
```

It prints the run directory. With the Write tool, write:

- `<run dir>/plan.md`: the task, the lanes, the contracts, how to verify the
  whole thing after merging.
- `<run dir>/sessions/<k>/task.md` for k = 1..N, one lane each:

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

Write each task so that a session with no other context can do it.

## 4. Launch gate

Unless `--yes` was given or `confirm` is `false`, show the user, briefly:
the lanes (one line each), sessions x subagents, the models, the permission
mode, and the worst-case cost: `sessions x budget` when a budget is set,
otherwise "no cap". Then ask whether to launch. With `--dry-run`, stop here
and tell the user the run id, so they can launch it later with
`/swarm launch <run>`; for that command, run step 5 on the existing run.

## 5. Launch and wait

```
bash "$SWARM" launch <run dir>
```

Start it **in the background** (Bash `run_in_background`): it starts every
session and returns when the last one ends, and you are notified then. Do not
poll in a loop. If your tools have no background runs, use
`launch <run dir> --detach` and check `status` only when the user asks.

Right after launching, tell the user: the run id, the sessions and their
branches, and that they can check progress with `/swarm status` or stop
everything with `/swarm stop`. Then end your turn or do other work.

Each session gets the lane rules in
[session-rules](${CLAUDE_SKILL_DIR}/references/session-rules.md) as part of
its system prompt and its `task.md` as the first message, and it may use up
to M `swarm-drone` subagents at a time.

## 6. Verify every lane

When the launch finishes, run `bash "$SWARM" status <run>`. Then for every
session:

1. Read `<run dir>/sessions/<k>/result.json`. Its `result` field holds the
   session's final report. `is_error`, `terminal_reason` and
   `total_cost_usd` say how it ended (`budget` means it hit its cap).
2. Check the claims against the branch, do not trust the report alone:
   `git log --oneline <BASE_SHA>..swarm/<run>/s<k>` and
   `git diff --stat <BASE_SHA>...swarm/<run>/s<k>`. A lane that reports done
   with no diff, or with files outside its lane, is not done.
3. Note what is left: failed or partial lanes, "Needs from other sessions",
   decisions the session made alone.

A session that failed can be retried on its own after fixing its task:
`bash "$SWARM" launch <run dir> --only <k>` (it continues on the same
branch). Ask the user first: it costs another session.

## 7. Merge and test

```
bash "$SWARM" merge <run dir>
```

It merges every session branch into `swarm/<run>/merged`, in its own worktree
under `<run dir>/wt/merged`, never into the user's branch. On a conflict it
stops and prints the files: resolve them in that worktree using the plan's
contracts, `git add` them, then `bash "$SWARM" merge <run dir> --continue`.

Then, in the merged worktree, run the checks from `plan.md`. Fix small seams
yourself (you may use your own subagents for this). For anything bigger,
report it instead of fixing it.

## 8. Report and clean up

Tell the user, short:

- one line per session: status, cost, drones used, what it changed;
- the merge result and the test results;
- what is left, if anything;
- the total cost.

Then ask whether to merge `swarm/<run>/merged` into their current branch. Do
it only on a clear yes, as a normal `git merge` in their working tree.

Cleanup, when the user wants it: `bash "$SWARM" clean <run dir>` removes the
worktrees. `--delete-branches` also deletes the `swarm/<run>/*` branches and
`--purge` deletes the run's logs and reports: both lose work, so ask first
and name what will be deleted.

## Rules

- Never push, never merge into the user's branch, and never delete branches
  or runs without the user's yes.
- Never raise counts or budgets past what the user set.
- Sessions start from `HEAD` at `init` time. Say so when it matters.
- The sessions' conversations are kept: `claude --resume <session id>` from
  the session's worktree opens one. `status` lists the ids.
