<p align="center"><img src=".claude-plugin/icon.png" width="128" alt="swarm icon"></p>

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
        ├── session 1 (own worktree and branch) ── up to M drones
        ├── session 2 (own worktree and branch) ── up to M drones
        └── session N ...
        │  verify every lane, merge into swarm/<run>/merged, test
        └─ report back
```

How many sessions and how many drones per session is up to you, because
not everyone has a streamer's budget.

## Install

**As a personal skill (gives you the bare `/swarm`, works in the CLI and in
Claude Desktop):** copy the `skills/swarm` folder of this repository to
`~/.claude/skills/swarm`.

**As a plugin**, in the Claude Code CLI:

```
/plugin marketplace add Door3172/swarm
/plugin install swarm@swarm
```

or from any terminal:

```
claude plugin marketplace add Door3172/swarm
claude plugin install swarm@swarm
```

Restart Claude Code. A plugin's command is namespaced, so it shows up as
`/swarm:swarm`.

## Two engines: Desktop and CLI

| | Claude Desktop (`desktop`) | Terminal CLI (`cli`) |
|---|---|---|
| Sessions are | sessions in the app's sidebar | headless `claude -p` processes |
| You can | open, watch, talk to and stop each one | `claude --resume <id>` afterwards |
| Login | the app's own | the CLI needs its own login (`claude auth login`) |
| Spending cap per session | **none** | `--budget` / `budget_usd` |

`/swarm` picks `desktop` when it runs inside Claude Desktop's Code tab and
`cli` everywhere else; `--engine` overrides it.

**Desktop has no spending cap.** Only the number of sessions and drones
limits a run, and the usage counts against your plan. For small runs,
lower `max_sessions` / `max_subagents` or use `--preset lurk`.

## Requirements

- **git**, and a repository with at least one commit: lanes are git worktrees.
- **bash**: macOS and Linux have it; on Windows it comes with Git for Windows.
- **cli engine only: the `claude` CLI, logged in.** Sessions run as separate
  `claude -p` processes with their own login. `/swarm doctor` checks this and
  prints the exact command.

## Use

Usually all you type is the task; everything else is `auto`:

```
/swarm:swarm add dark mode to the settings page, the profile page and the emails
```

Flags are there when you want them:

```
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

Every session is a normal Claude Code conversation. In Claude Desktop they
are in the sidebar. With the CLI engine, go to a session's worktree
(`.swarm/runs/<run>/wt/s<k>`) and run `claude --resume <session id>`;
`status` lists the ids.

(The examples use the plugin's `/swarm:swarm`; with the personal-skill
install it is just `/swarm`.)

## What a run does

1. **Plan.** The coordinator (your current session) reads the repository and
   splits the task into lanes that never edit the same file. Where lanes
   meet, it writes the contract (types, APIs, file formats) into every lane
   that needs it.
2. **Gate.** It shows you the lanes, the settings and the cost limit (or
   that there is none), and waits for your go.
3. **Launch.** One session per lane, each in its own worktree: a sidebar
   session in Claude Desktop, a headless process with the CLI. Each session
   gets lane rules (stay in your lane, use at most M drones at a time, never
   push) and splits its lane across its drones.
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

By default everything is `auto`: just type `/swarm <task>`. The coordinator
looks at how the job splits and picks the number of sessions (one per lane)
and drones per session (the slices in the biggest lane) itself, never more
than `max_sessions` (8) and `max_subagents` (8), and it tells you its pick at
the launch gate. A small job gets 1-2 sessions, not 8. Lower the two maxima
in your `swarm.json` to make runs cheaper.

Presets pin the counts instead:

| Preset | sessions | drones per session | budget per session (cli) | drone model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | $2 | `sonnet` |
| `chat` | 3 | 2 | $5 | same as session |
| `swarm` | 6 | 4 | $15 | same as session |

| Flag | Meaning |
|---|---|
| `--preset lurk\|chat\|swarm` | Pin the counts to a preset. |
| `--sessions N\|auto` | Parallel sessions (lanes); default `auto`. |
| `--subagents M\|auto` | Drones each session may run at once; default `auto`; `0` = none. |
| `--budget USD` | Cap per session (`--max-budget-usd`), cli engine only; `none` removes it. |
| `--engine auto\|desktop\|cli` | How sessions start (see above). |
| `--model X` / `--subagent-model Y` | Models for sessions / drones. |
| `--effort E` | Effort level for sessions. |
| `--permission-mode P` | Permission mode for sessions (default `acceptEdits`). |
| `--yes` | Skip the launch confirmation. |
| `--dry-run` | Plan only. |

### Cost

Every session and every drone is a full model context: 3 sessions x 2 drones
is up to 9 at once. With the CLI, keep `budget_usd` set (worst case per run
is `sessions x budget_usd`). In Claude Desktop there is no cap, so keep the
counts low. Either way, a cheaper `subagent_model` helps, and so does
starting small.

### Permissions

CLI sessions run unattended, so anything that would need a permission prompt
is denied. The default `acceptEdits` lets them edit files but not run
commands. To let them run your tests, add rules such as `"Bash(npm test *)"`
to `allowed_tools`, or use `auto` mode if your account has it.
`bypassPermissions` lets them run anything: use it only in a throwaway
sandbox. Whatever a CLI session leaves uncommitted is committed to its
branch when it exits, so no work is lost.

Desktop sessions start in the permission mode you set (never higher than the
coordinator's), and their permission prompts come to you in the app. They
are told to commit their work before they report.

## Files

The plugin is Markdown only: no scripts. The coordinator runs the `git` and
`claude` commands itself, following the references.

```
.claude-plugin/plugin.json                   plugin manifest
.claude-plugin/marketplace.json              makes this repo installable as a marketplace
skills/swarm/SKILL.md                        the /swarm coordinator
skills/swarm/references/run-files.md         a run's files, and how a session's brief is built
skills/swarm/references/session-rules.md     rules every session gets
skills/swarm/references/cli-engine.md        starting sessions as `claude -p` processes
skills/swarm/references/desktop-engine.md    starting sessions in Claude Desktop
skills/swarm/references/merge-and-clean.md   merging the lanes, cleaning up
skills/swarm/references/config.md            settings reference
```

A run keeps its state in `.swarm/runs/<run>/` inside your repository (kept
out of git through `.git/info/exclude`): `run.json`, the plan, every lane's
task and brief, the sessions' reports and logs, and the worktrees.

## Privacy

swarm collects, stores and sends no data of its own. It has no server, no
telemetry and no MCP servers. Everything it does happens on your computer:
it tells Claude Code to run `git` and `claude` commands in your repository,
and it keeps a run's plan, briefs, reports and logs in `.swarm/` inside that
repository, where you can read or delete them. The sessions it starts are
ordinary Claude Code sessions: what they send to Anthropic is covered by
Anthropic's own terms and privacy policy, as for any Claude Code session.

## Support

Questions and bug reports: [GitHub issues](https://github.com/Door3172/swarm/issues).

## Name

The name comes from the "swarm" on xQc's streams. This project is not
affiliated with or endorsed by xQc.

## License

[MIT](LICENSE)
