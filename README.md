# swarm

**`/swarm` for Claude Code: throw a whole swarm at one job.**

`/swarm` splits a big task into lanes and hands each lane to its own Claude
Code session. Every session works in its own git worktree, on its own
branch, and speeds itself up with its own subagents ("drones"). When they
are done, the coordinator checks every lane against its branch, merges them
into one branch, runs the tests and reports back. Your branch is never
touched without your yes.

```
you ─ /swarm <task>
        │  plan: split the job into N lanes that do not overlap
        ├── session 1 (worktree, branch swarm/<run>/s1) ── up to M drones
        ├── session 2 (worktree, branch swarm/<run>/s2) ── up to M drones
        └── session N ...
        │  verify every lane, merge into swarm/<run>/merged, test
        └─ report back
```

How many sessions and how many drones per session is up to you, because
not everyone has a streamer's budget.

## Install

In Claude Code:

```
/plugin marketplace add Door3172/swarm
/plugin install swarm@swarm
```

Restart Claude Code. The command is namespaced by the plugin, so it shows up
as `/swarm:swarm`.

Want the bare `/swarm`? Install it as a personal skill instead: copy the
`skills/swarm` folder of this repository to `~/.claude/skills/swarm`.

## Requirements

- **git**, and a repository with at least one commit: lanes are git worktrees.
- **bash**: macOS and Linux have it; on Windows it comes with Git for Windows.
- **The `claude` CLI, logged in.** Sessions run as separate `claude -p`
  processes. If you use Claude Code inside the desktop app, the CLI has no
  login of its own yet: run `claude auth login` once in a terminal.
  `/swarm doctor` checks all of this and prints the exact command.

## Use

```
/swarm:swarm add dark mode to the settings page, the profile page and the emails
/swarm:swarm --preset lurk migrate the tests from jest to vitest
/swarm:swarm --sessions 4 --subagents 3 --budget 3 port the CLI commands to the new arg parser
/swarm:swarm --dry-run split the monolith's billing module into its own package
```

Then:

| Command | Does |
|---|---|
| `/swarm:swarm status [run]` | One line per session: state, cost, drones used, commits, diff size, session id. |
| `/swarm:swarm stop [run]` | Stops the sessions of a run. |
| `/swarm:swarm merge [run]` | Merges the session branches into `swarm/<run>/merged` and tests the result. |
| `/swarm:swarm launch [run]` | Launches a run that was planned with `--dry-run`. |
| `/swarm:swarm clean [run]` | Removes the run's worktrees; optionally its branches and logs. |
| `/swarm:swarm list` | Lists the runs in this repository. |
| `/swarm:swarm doctor` | Checks git, the CLI and its login. |

Every session is a normal Claude Code conversation. To look inside one, go
to its worktree (`.swarm/runs/<run>/wt/s<k>`) and run
`claude --resume <session id>`; `status` lists the ids.

## What a run does

1. **Plan.** The coordinator (your current session) reads the repository and
   splits the task into lanes that never edit the same file. Where lanes
   meet, it writes the contract (types, APIs, file formats) into every lane
   that needs it.
2. **Gate.** It shows you the lanes, the settings and the worst-case cost,
   and waits for your go.
3. **Launch.** One headless session per lane, each in its own worktree. Each
   session gets lane rules (stay in your lane, use at most M drones at a
   time, never push) and splits its lane across its drones.
4. **Verify.** It reads every session's report and checks it against the
   branch: a lane that says "done" with no diff is not done.
5. **Merge.** Everything goes into `swarm/<run>/merged`, in its own worktree.
   Conflicts are resolved against the plan's contracts, then the tests run.
6. **Report.** Per-lane status and cost, the test results, what is left.
   Merging into your branch, deleting branches and deleting logs each wait
   for your yes.

## Settings

Defaults live in `~/.claude/swarm.json` (yours) and `.claude/swarm.json`
(per repository); flags override both. See
[`swarm.example.json`](swarm.example.json) and the full reference in
[`skills/swarm/references/config.md`](skills/swarm/references/config.md).

| Preset | sessions | drones per session | budget per session | drone model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | $2 | `sonnet` |
| `chat` (default) | 3 | 2 | $5 | same as session |
| `swarm` | 6 | 4 | $15 | same as session |

| Flag | Meaning |
|---|---|
| `--preset lurk\|chat\|swarm` | Start from a preset. |
| `--sessions N` | Parallel sessions (lanes). |
| `--subagents M` | Drones each session may run at once; `0` = none. |
| `--budget USD` | Cap per session (`--max-budget-usd`); `none` removes it. |
| `--model X` / `--subagent-model Y` | Models for sessions / drones. |
| `--effort E` | Effort level for sessions. |
| `--permission-mode P` | Permission mode for sessions (default `acceptEdits`). |
| `--yes` | Skip the launch confirmation. |
| `--dry-run` | Plan only. |

### Cost

Every session and every drone is a full model context: 3 sessions x 2 drones
is up to 9 at once. Keep `budget_usd` set (worst case per run is
`sessions x budget_usd`), use a cheaper `subagent_model`, and start small.

### Permissions

Sessions run unattended, so anything that would need a permission prompt is
denied. The default `acceptEdits` lets them edit files but not run commands.
To let them run your tests, add rules such as `"Bash(npm test *)"` to
`allowed_tools`, or use `auto` mode if your account has it.
`bypassPermissions` lets them run anything: use it only in a throwaway
sandbox. Whatever a session leaves uncommitted is committed to its branch
when it exits, so no work is lost.

## Files

```
.claude-plugin/plugin.json             plugin manifest
.claude-plugin/marketplace.json        makes this repo installable as a marketplace
skills/swarm/SKILL.md                  the /swarm coordinator
skills/swarm/references/session-rules.md   rules every session gets
skills/swarm/references/config.md      settings reference
skills/swarm/scripts/swarm.sh          worktrees, launch, status, stop, merge, clean
```

A run keeps its state in `.swarm/runs/<run>/` inside your repository (kept
out of git through `.git/info/exclude`): the plan, every lane's task, the
sessions' prompts, reports (`result.json`) and logs, and the worktrees.

## Name

The name comes from the "swarm" on xQc's streams. This project is not
affiliated with or endorsed by xQc.

## License

[MIT](LICENSE)
