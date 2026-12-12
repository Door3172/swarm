# Changelog

## 0.2.0 - 2026-12-12

- Markdown only: the helper script is gone. The coordinator now runs the
  `git` and `claude` commands itself, following new references for a run's
  files, the two engines, and merging and cleanup.
- cli engine: every session is its own background task, so the coordinator
  is notified as each one ends; it commits what a session left uncommitted.
- A run's state is in `run.json`.
- The preflight no longer looks at API key environment variables; the CLI's
  own `auth status` decides whether it is logged in.

## 0.1.0 - 2026-12-12

First release.

- `/swarm <task>`: plans the task into lanes that do not overlap, runs one
  Claude Code session per lane in its own git worktree and branch, lets each
  session run its own subagents, then verifies every lane against its branch
  and merges them into `swarm/<run>/merged`.
- Two engines: `desktop` (sessions in the Claude Desktop sidebar, the app's
  login) and `cli` (headless `claude -p` processes with a per-session
  spending cap). `auto` picks one.
- Session and subagent counts default to `auto`, capped by `max_sessions` and
  `max_subagents`; presets `lurk`, `chat` and `swarm` pin them.
- `status`, `stop`, `launch`, `merge`, `clean`, `list` and `doctor`
  subcommands.
- Nothing is merged into your branch, pushed or deleted without your yes.
