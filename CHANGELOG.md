# Changelog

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
