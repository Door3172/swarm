---
name: swarm
description: Split a big job across parallel sessions, each with its own subagents, then merge the results.
argument-hint: "<task>"
disable-model-invocation: true
---

# /swarm

One job, many sessions, each session with its own drones:

```
you ─ /swarm <task>
        │  plan: split the job into N lanes that do not overlap
        ├── session 1 (own worktree and branch) ── up to M drones
        ├── session 2 (own worktree and branch) ── up to M drones
        └── session N ...
        │  verify every lane, merge into swarm/<run>/merged, test
        └─ report back; nothing touches the user's branch without a yes
```

You are the **coordinator**. You plan, launch, check and merge; the sessions
do the work. You do every step yourself with your own tools: the Bash tool
for `git` and `claude` commands (Git Bash on Windows), and Read and Write for
the run's files. Read each reference when its step comes up:

- [run files](${CLAUDE_SKILL_DIR}/references/run-files.md): where a run
  keeps its state, and how to build a session's brief
- [session rules](${CLAUDE_SKILL_DIR}/references/session-rules.md): the
  rules every session gets
- [cli engine](${CLAUDE_SKILL_DIR}/references/cli-engine.md) and
  [desktop engine](${CLAUDE_SKILL_DIR}/references/desktop-engine.md): how
  sessions are started
- [merge and clean](${CLAUDE_SKILL_DIR}/references/merge-and-clean.md)
- [config](${CLAUDE_SKILL_DIR}/references/config.md): every setting

The user typed: `$ARGUMENTS`

## Engines

| Engine | Sessions are | Needs | Spending cap |
|---|---|---|---|
| `desktop` | sessions in the Claude Desktop app, started with its start-session tool (`mcp__ccd_session__start_session`); they show in the sidebar and the user can open, watch and stop each one | Claude Desktop (Code tab) | **none**: only the counts and the user's plan limit it |
| `cli` | headless `claude -p` processes you start in the background | a logged-in `claude` CLI | `--max-budget-usd` per session |

`auto` (the default) picks `desktop` when the start-session tool is in your
tool list or loads with ToolSearch (`select:mcp__ccd_session__start_session`),
and `cli` otherwise.

## 0. Pick the command

The first word of the arguments decides:

| First word | Do |
|---|---|
| `status [run]` | Step S. |
| `list` | List `.swarm/runs/*/run.json`: one line each with id, engine, lane count, created. |
| `stop [run]` | Step X. |
| `launch [run]` | A run planned with `--dry-run`: steps 2, 4, 5 and on, for that run. |
| `merge [run]` | Steps 6 and 7 for that run. |
| `clean [run]` | The cleanup in step 8 for that run. |
| `doctor` | Step 2, and explain anything that is not ok. |
| anything else | It is a task: start at step 1. |

With no run given, use the latest run (the last id in `.swarm/runs/` sorted
by name). Empty arguments: ask what job to swarm, and show the current
settings (step 1).

## 1. Settings

Settings are merged in this order, later wins:

1. Built-in defaults: `sessions: auto`, `subagents: auto`, `engine: auto`,
   `budget_usd: 5` (cli), `permission_mode: acceptEdits`, `confirm: true`,
   `max_sessions: 8`, `max_subagents: 8`.
2. `~/.claude/swarm.json` (the user's own defaults), if it exists.
3. `.claude/swarm.json` in the repository, if it exists.
4. `--preset` from the arguments.
5. Every other flag in the arguments.

Read the files with the Read tool; a missing file is not an error. A
`preset` key in a file expands first and the file's other keys override it.

Presets are optional shortcuts; without one, the counts are `auto`:

| Preset | sessions | subagents per session | budget per session (cli) | drone model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | $2 | `sonnet` |
| `chat` | 3 | 2 | $5 | same as session |
| `swarm` | 6 | 4 | $15 | same as session |

Flags: `--sessions N|auto`, `--subagents M|auto` (0 = no drones), `--budget
USD` (per session, cli engine only; `none` removes the cap), `--model X`
(session model), `--subagent-model Y`, `--effort E`, `--permission-mode P`,
`--engine auto|desktop|cli`, `--yes` (skip the launch confirmation),
`--dry-run` (plan only, launch nothing).

Clamp `sessions` to `max_sessions` and `subagents` to `max_subagents`, and
tell the user when you clamped. Never raise a budget or a count the user did
not ask for. Resolve the engine's `auto` now; `auto` counts are decided in
step 3, once you know how the job splits.

## 2. Preflight

Check, with Bash, from inside the user's repository:

- **A git repository with a commit**: `git rev-parse --show-toplevel` and
  `git rev-parse --verify HEAD` both succeed. If not, say that swarm needs
  git worktrees, and stop.
- **Uncommitted changes**: `git status --porcelain --untracked-files=no`. If
  it lists anything, sessions will not see those changes (they start from
  the last commit): ask whether to go on without them or to let the user
  commit first.
- **cli engine only, the claude CLI**: use `claude` if `command -v claude`
  finds it, otherwise the path in `$CLAUDE_CODE_EXECPATH`. If neither
  exists, tell the user to install the CLI and stop. Then run
  `"<claude>" auth status`: its JSON must say `"loggedIn": true`. If not,
  the sessions cannot start: they are separate processes and need the CLI's
  own login. Give the user the exact command `"<claude>" auth login` to run
  in their own terminal, never run a login yourself, and inside Claude
  Desktop offer the desktop engine instead.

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

**Auto counts.** When `sessions` is `auto`, use one session per lane, as
many lanes as the job really splits into, up to `max_sessions`. When
`subagents` is `auto`, use the number of independent slices in the biggest
lane, up to `max_subagents` (0 when no lane is worth splitting). Pick the
fewest sessions and drones that do the job well: more costs more, and a
small job gets 1-2 sessions, not 8. Say in one line why you chose the counts.

With fixed counts, use fewer sessions than configured when the job does not
split that far, and say why. Never pad a lane to fill a slot. If the job
cannot be split at all, tell the user that /swarm is the wrong tool for it
and stop.

Then create the run as [run files](${CLAUDE_SKILL_DIR}/references/run-files.md)
describes: the run directory, `run.json`, `plan.md` and one `task.md` per
lane. Write each task so that a session with no other context can do it.

## 4. Launch gate

Unless `--yes` was given or `confirm` is `false`, show the user, briefly:
the engine, the lanes (one line each), sessions x subagents and why, the
models, the permission mode, and the cost limit:

- cli: worst case `sessions x budget`, or "no cap" when no budget is set;
- desktop: say plainly that **there is no spending cap**: up to
  `sessions x (1 + subagents)` model contexts may work at once, and the
  usage counts against the user's plan.

Then ask whether to launch. With `--dry-run`, stop here and tell the user
the run id, so they can launch it later with `/swarm launch <run>`.

## 5. Launch

Build every lane's brief (`sessions/<k>/prompt.md`, see
[run files](${CLAUDE_SKILL_DIR}/references/run-files.md)), then start the
sessions with the engine's reference:
[cli](${CLAUDE_SKILL_DIR}/references/cli-engine.md) or
[desktop](${CLAUDE_SKILL_DIR}/references/desktop-engine.md).

Right after launching, tell the user the run id, the sessions and their
branches (link each desktop session), and that `/swarm status` and
`/swarm stop` exist. Then end your turn: you are notified as sessions end.
Do not poll in a loop. A session that ends a turn is not always done (a
desktop session may have stopped to ask the user something): wait until
every lane has its swarm report, or the user tells you to go on.

## 6. Verify every lane

For every lane:

1. Get its final report into `sessions/<k>/report.md` (where it comes from
   depends on the engine; see its reference).
2. Check the claims against the branch, do not trust the report alone:
   `git log --oneline <base_sha>..<branch>` and
   `git diff --stat <base_sha>...<branch>`. A lane that reports done with no
   diff, or with files outside its lane, is not done.
3. Uncommitted work is not merged: `git -C <worktree> status --porcelain`.
   cli: commit it yourself (see the cli reference). desktop: ask that
   session to commit it (SendMessage to its id).
4. Record the lane's state in `run.json`: `done`, `partial`, `blocked` or
   `failed`.
5. Note what is left: failed or partial lanes, "Needs from other sessions",
   decisions the session made alone.

A lane that failed can be retried; ask the user first, it costs more. How
depends on the engine; see its reference.

## 7. Merge and test

Merge every lane's branch into `swarm/<run>/merged`, in its own worktree,
never into the user's branch, as
[merge and clean](${CLAUDE_SKILL_DIR}/references/merge-and-clean.md)
describes. Resolve conflicts with the plan's contracts.

Then, in the merged worktree, run the checks from `plan.md`. Fix small seams
yourself (you may use your own subagents for this). For anything bigger,
report it instead of fixing it.

## 8. Report and clean up

Tell the user, short:

- one line per session: status, cost (cli), drones used, what it changed;
- the merge result and the test results;
- what is left, if anything;
- the total cost (cli).

Then ask whether to merge `swarm/<run>/merged` into their current branch. Do
it only on a clear yes, as a normal `git merge` in their working tree.

Cleanup, when the user wants it, follows
[merge and clean](${CLAUDE_SKILL_DIR}/references/merge-and-clean.md).
Deleting branches, the run's files or desktop sessions loses work: ask first
and name what will be deleted.

## S. Status

Read the run's `run.json`. For every lane, show one line: its state, cost
and drones spawned (cli: `total_cost_usd` and `subagent_stats.spawned` in
`result.json`, once it exists), commits (`git rev-list --count
<base_sha>..<branch>`), diff size (`git diff --shortstat
<base_sha>...<branch>`), and its session id. For a desktop run, add each
session's state from the app (`mcp__ccd_session_mgmt__list_sessions` with
`linked: true`) and link it. Keep the summary to a few lines.

## X. Stop

Confirm with the user, then stop every lane that is still running, as the
engine's reference says, and record `stopped` for it in `run.json`.

## Rules

- Never push, never merge into the user's branch, and never delete branches,
  runs or sessions without the user's yes.
- Never raise counts or budgets past what the user set, and never start more
  sessions than the run has lanes.
- Sessions start from the base commit recorded at planning time. Say so when
  it matters.
- cli sessions' conversations are kept: `claude --resume <session id>` from
  the session's worktree opens one. Desktop sessions are in the sidebar.
