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

You are the **coordinator**. You plan, launch, check and merge. The sessions
do the work. The helper script does the mechanical parts:

```
SWARM="${CLAUDE_SKILL_DIR}/scripts/swarm.sh"
bash "$SWARM" <command> ...
```

Run it with the Bash tool (Git Bash on Windows), from inside the user's
repository. `bash "$SWARM" --help` lists every command.

The user typed: `$ARGUMENTS`

## Engines

How the sessions are started:

| Engine | Sessions are | Needs | Spending cap |
|---|---|---|---|
| `desktop` | sessions in the Claude Desktop app, started with its start-session tool (`mcp__ccd_session__start_session`); they show in the sidebar and the user can open, watch and stop each one | Claude Desktop (Code tab) | **none**: only the counts and the user's plan limit it |
| `cli` | headless `claude -p` processes started by the script | a logged-in `claude` CLI | `--max-budget-usd` per session |

`auto` (the default) picks `desktop` when the start-session tool is in your
tool list or loads with ToolSearch (`select:mcp__ccd_session__start_session`),
and `cli` otherwise.

## 0. Pick the command

The first word of the arguments decides:

| First word | Do |
|---|---|
| `status [run]` | Step S. |
| `list` | `bash "$SWARM" list`. |
| `stop [run]` | Step X. |
| `launch [run]` | A run planned with `--dry-run`: steps 2, 4, 5 and on, for that run. |
| `merge [run]` | Steps 6 and 7 for that run. |
| `clean [run]` | The cleanup in step 8 for that run. |
| `doctor` | `bash "$SWARM" doctor --engine <engine>` and explain anything that is not ok. |
| anything else | It is a task: start at step 1. |

With no run given, the script uses the latest run. Empty arguments: ask what
job to swarm, and show the current settings (step 1).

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
Full reference: [config](${CLAUDE_SKILL_DIR}/references/config.md).

Presets are optional shortcuts; without one, the counts are `auto`:

| Preset | sessions | subagents per session | budget per session (cli) | drone model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | $2 | `sonnet` |
| `chat` | 3 | 2 | $5 | same as session |
| `swarm` | 6 | 4 | $15 | same as session |

Flags: `--sessions N|auto`, `--subagents M|auto` (0 = no drones), `--budget USD` (per
session, cli engine only; `none` removes the cap), `--model X` (session
model), `--subagent-model Y`, `--effort E`, `--permission-mode P`,
`--engine auto|desktop|cli`, `--yes` (skip the launch confirmation),
`--dry-run` (plan only, launch nothing).

Clamp `sessions` to `max_sessions` and `subagents` to `max_subagents`, and
tell the user when you clamped. Never raise a budget or a count the user did
not ask for. Resolve the engine's `auto` now; `auto` counts are decided in
step 3, once you know how the job splits.

## 2. Preflight

Run `bash "$SWARM" doctor --engine <engine>`. If it does not end with
`ready`, stop and tell the user what to fix, in their words:

- **Not logged in** (cli): the sessions run as separate `claude` processes,
  so the CLI needs its own login. Give them the exact `auth login` command
  the doctor printed, to run in their own terminal. Never run a login
  yourself. Inside Claude Desktop, offer the desktop engine instead.
- **Uncommitted changes**: sessions start from the last commit and will not
  see them. Ask whether to go on without them or to let them commit first.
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

Create the run, then write the plan into it:

```
bash "$SWARM" init --engine <engine> --sessions <N> --subagents <M> \
  --task-slug "<3-5 words>" [--budget <USD>] [--model <X>] \
  [--subagent-model <Y>] [--effort <E>] --permission-mode <P> \
  [--allowed-tools "<A>,<B>"]
```

It prints the run directory and records the base commit and branch in
`run.env`. With the Write tool, write:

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
the engine, the lanes (one line each), sessions x subagents, the models, the
permission mode, and the cost limit:

- cli: worst case `sessions x budget`, or "no cap" when no budget is set;
- desktop: say plainly that **there is no spending cap**: up to
  `sessions x (1 + subagents)` model contexts may work at once, and the
  usage counts against the user's plan.

Then ask whether to launch. With `--dry-run`, stop here and tell the user
the run id, so they can launch it later with `/swarm launch <run>`.

## 5. Launch

### 5a. cli engine

```
bash "$SWARM" launch <run dir>
```

Start it **in the background** (Bash `run_in_background`): it starts every
session and returns when the last one ends, and you are notified then. Do not
poll in a loop. If your tools have no background runs, use
`launch <run dir> --detach` and check `status` only when the user asks.

Each session gets the lane rules
([session-rules](${CLAUDE_SKILL_DIR}/references/session-rules.md)) as part of
its system prompt and its `task.md` as the first message, and may use up to
M `swarm-drone` subagents at a time.

### 5b. desktop engine

The user started /swarm and said go at the gate, so they asked for these
sessions. For every lane k = 1..N:

1. `bash "$SWARM" brief <run dir> <k>` prints the lane's full brief: the
   lane rules followed by its task. Pass it unchanged as the `prompt`.
2. Start the session with the start-session tool:
   - `initiation`: `"user_asked"`, `context`: `"fresh"`, `use_worktree`: `true`
   - `title`: `swarm s<k>: <lane in a few words>` (under 60 characters)
   - `name`: `swarm-s<k>`; `branch_name`: `swarm-<run id>-s<k>` (shorten the
     run id if needed)
   - `source_branch`: `BASE_BRANCH` from `run.env`, unless it is `HEAD`
   - `background`: the overall task, that this is lane k of N of a swarm
     run, and that a coordinator session merges the branches
   - `model`, `effort`, `permission_mode`: from the settings, when set.
     The app refuses a higher model or permission mode than yours: then say
     so and use what it allows.
   - `wake_when_done`: `true`
3. Look up the new session (`mcp__ccd_session_mgmt__get_session` with the id
   the start returned) for its branch and worktree path, and record them:
   `bash "$SWARM" register <run dir> <k> --session-id <id> --branch <branch> --worktree <path> --state started`

Follow the app's own rules for starting sessions (title line before each
start, one message per batch). Then tell the user the run id and link every
session, and end your turn. The app continues you as sessions end their
turns. A session that ends a turn is not always done: it may have stopped to
ask the user something. Wait until every lane has its swarm report, or the
user tells you to go on.

## 6. Verify every lane

Run `bash "$SWARM" status <run>`. Then for every session:

1. Get its final report:
   - cli: `<run dir>/sessions/<k>/result.json`; its `result` field holds the
     report, and `is_error`, `terminal_reason` and `total_cost_usd` say how
     it ended (`budget` means it hit its cap);
   - desktop: the note the app gave you when that session ended its turn.
     Save it to `<run dir>/sessions/<k>/report.md`.
2. Check the claims against the branch, do not trust the report alone:
   `git log --oneline <BASE_SHA>..<branch>` and
   `git diff --stat <BASE_SHA>...<branch>`. A lane that reports done with no
   diff, or with files outside its lane, is not done. Desktop: also run
   `git -C <worktree> status --porcelain`; uncommitted work is not merged,
   so ask that session to commit it (SendMessage to its id).
3. Desktop: record the outcome with
   `bash "$SWARM" register <run dir> <k> --state done|partial|blocked|failed`.
4. Note what is left: failed or partial lanes, "Needs from other sessions",
   decisions the session made alone.

A lane that failed can be retried; ask the user first, it costs more:

- cli: `bash "$SWARM" launch <run dir> --only <k>` (new session, same branch);
- desktop: send the same session a message with what is missing.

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

- one line per session: status, cost (cli), drones used, what it changed;
- the merge result and the test results;
- what is left, if anything;
- the total cost (cli).

Then ask whether to merge `swarm/<run>/merged` into their current branch. Do
it only on a clear yes, as a normal `git merge` in their working tree.

Cleanup, when the user wants it: `bash "$SWARM" clean <run dir>` removes the
worktrees the script made. `--delete-branches` also deletes the
`swarm/<run>/*` branches and `--purge` deletes the run's logs and reports:
both lose work, so ask first and name what will be deleted. Desktop
sessions' worktrees belong to the app: offer to archive those sessions
(only on the user's yes), and the app cleans them up.

## S. Status

`bash "$SWARM" status [run]`, then summarize it in a few lines. For a
desktop run, add each session's state from the app
(`mcp__ccd_session_mgmt__list_sessions` with `linked: true`) and link it.

## X. Stop

Confirm with the user, then:

- cli: `bash "$SWARM" stop <run>`;
- desktop: stop each of the run's sessions that is still working with
  `mcp__ccd_session_mgmt__stop_session` (the ids are in `status`), and
  record `--state stopped` for each.

## Rules

- Never push, never merge into the user's branch, and never delete branches,
  runs or sessions without the user's yes.
- Never raise counts or budgets past what the user set, and never start more
  sessions than the run has lanes.
- Sessions start from the last commit at `init` time. Say so when it matters.
- cli sessions' conversations are kept: `claude --resume <session id>` from
  the session's worktree opens one. Desktop sessions are in the sidebar.
