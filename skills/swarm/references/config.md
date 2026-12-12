# /swarm settings

Two optional JSON files hold defaults. Later wins:

1. `~/.claude/swarm.json`: your own defaults, for every repository.
2. `.claude/swarm.json` in a repository: defaults for that repository.
3. `--preset` on the command line.
4. Every other flag on the command line.

A `preset` key in a file is expanded first; the file's other keys override it.

## Keys

| Key | Type | Default | Meaning |
|---|---|---|---|
| `preset` | `lurk` \| `chat` \| `swarm` \| `null` | `null` | Optional starting point for the keys below. `null` = counts are `auto`. |
| `engine` | `auto` \| `desktop` \| `cli` | `auto` | How sessions start. `desktop`: as sessions in the Claude Desktop app (sidebar, the app's login, **no spending cap**). `cli`: as headless `claude -p` processes (needs a logged-in CLI, honors `budget_usd`). `auto`: `desktop` when the app's start-session tool is available, else `cli`. |
| `sessions` | integer >= 1 or `auto` | `auto` | Parallel sessions (lanes). `auto`: the coordinator uses one per lane, as many lanes as the job really splits into, up to `max_sessions`. A fixed number is a ceiling: it may use fewer. |
| `subagents` | integer >= 0 or `auto` | `auto` | Subagents (drones) each session may run at the same time. `auto`: the number of independent slices in the biggest lane, up to `max_subagents`. `0` = sessions work alone. |
| `budget_usd` | number or `null` | `5` | Spending cap **per session**, passed as `--max-budget-usd`. Worst case for a run is `sessions x budget_usd`. `null` = no cap. **cli engine only**: the desktop engine cannot cap spending. |
| `session_model` | string or `null` | `null` | Model for the sessions (`opus`, `sonnet`, a full model id...). `null` = your CLI default. |
| `subagent_model` | string or `null` | `null` | Model for the drones. `null` or `inherit` = same as the session. A cheaper drone model is the easiest way to save. |
| `effort` | `low` ... `max` or `null` | `null` | Effort level for the sessions. |
| `permission_mode` | string | `acceptEdits` | Permission mode of the sessions. They run unattended, so anything that would ask is denied. `acceptEdits` allows file edits only; `auto` (where your account has it) also lets safe commands through; `bypassPermissions` allows everything and is only for throwaway sandboxes. |
| `allowed_tools` | array of strings | `[]` | Extra permission rules for the sessions, e.g. `"Bash(npm test *)"`, so they can run your tests. |
| `confirm` | boolean | `true` | Ask before launching. `--yes` skips it once. |
| `max_sessions` | integer | `8` | Hard ceiling for `sessions`, whatever a preset or flag says. |
| `max_subagents` | integer | `8` | Hard ceiling for `subagents`. |

## Presets

| Preset | sessions | subagents | budget_usd | subagent_model |
|---|---|---|---|---|
| `lurk` | 2 | 1 | 2 | `sonnet` |
| `chat` | 3 | 2 | 5 | `null` |
| `swarm` | 6 | 4 | 15 | `null` |

## Example

```json
{
  "sessions": "auto",
  "subagents": 3,
  "subagent_model": "sonnet",
  "budget_usd": 4,
  "permission_mode": "acceptEdits",
  "allowed_tools": ["Bash(npm test *)", "Bash(npm run lint *)"],
  "max_sessions": 4
}
```

## Cost

Every session is a full Claude Code session, and every drone is a full
subagent. A run with 3 sessions x 2 drones can have up to 9 model contexts
working at the same time. Ways to keep it cheap:

- in Claude Desktop, the counts are your only limit: there is no per-session
  cap, and the usage counts against your plan;
- lower `max_sessions` and `max_subagents`: `auto` never goes past them;
- or pin small counts with `--preset lurk`;
- set `subagent_model` to a cheaper model;
- in the CLI, keep `budget_usd` set: a session that hits it stops and reports;
- use `--dry-run` to see the plan before anything runs.
