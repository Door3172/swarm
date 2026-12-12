# cli engine

Every lane runs as a headless `claude -p` process in its own git worktree.
You start one process per lane with the Bash tool in the background, and
you are notified when each one ends.

`<claude>` is the CLI found in preflight (`claude`, or the path in
`$CLAUDE_CODE_EXECPATH`). `<run>` is the run id and `<dir>` the run
directory, `.swarm/runs/<run>` under the repository root. Use absolute
paths in the commands, and quote them: paths may contain spaces.

## Starting a lane

For lane k:

1. **Worktree and branch**, from the base commit:
   `git worktree add -b swarm/<run>/s<k> "<dir>/wt/s<k>" <base_sha>`.
   Record the branch and worktree in `run.json`.
2. **Brief**: `sessions/<k>/prompt.md`, built as
   [run files](run-files.md) says.
3. **Drones** (subagents > 0): write `sessions/<k>/agents.json` with this
   content; add `"model": "<subagent_model>"` to the inner object only when
   a drone model is set:

   ```json
   {"swarm-drone": {
     "description": "A focused worker for one slice of a swarm session's workstream. Give it a self-contained slice, the files it owns, and what done looks like.",
     "prompt": "You are a swarm drone: a subagent that does one slice of a larger job, in parallel with other drones. Do exactly the slice you were given and edit only the files it says you own; if the slice needs a change elsewhere, do not make it, report it. Work without asking questions: nobody can answer them. Check your own work where you can (build, tests, re-reading the diff). Finish with a short report: what you changed (file paths), what you checked and how, and anything you did not finish."
   }}
   ```

4. **Start it**: one Bash call per lane, with `run_in_background: true`.
   The command changes into the lane's worktree, starts `<claude>` with the
   brief on standard input, writes its JSON output to
   `sessions/<k>/result.json` and its errors to `sessions/<k>/stderr.log`,
   and then writes the exit status to `sessions/<k>/exit_code`. Shaped like
   this (one line in practice):

   ```
   cd "<dir>/wt/s<k>" && env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_ENTRYPOINT
     "<claude>" -p --output-format json <flags>
     < "<dir>/sessions/<k>/prompt.md" > "<dir>/sessions/<k>/result.json"
     2> "<dir>/sessions/<k>/stderr.log"; echo $? > "<dir>/sessions/<k>/exit_code"
   ```

   The `env -u` part starts the session as a standalone session instead of a
   child of yours. `<flags>`, each only when it applies:

   | Flag | When |
   |---|---|
   | `--name "swarm <run> s<k>"` | `"<claude>" --help` lists `--name` |
   | `--agents "$(cat "<dir>/sessions/<k>/agents.json")"` | subagents > 0 |
   | `--disallowedTools "Agent,Task"` | subagents = 0 |
   | `--model <session_model>` | a session model is set |
   | `--effort <effort>` | an effort is set |
   | `--max-budget-usd <budget_usd>` | a budget is set |
   | `--permission-mode <permission_mode>` | always |
   | `--allowedTools "<rule>,<rule>"` | `allowed_tools` is not empty; put it last |

5. Record the background task's id in `run.json` (`task_id`) and set the
   lane's state to `running`.

Start every lane before you end your turn.

## When a lane ends

You are notified when its background task ends. Then:

1. **Commit what it left**: if `git -C "<dir>/wt/s<k>" status --porcelain`
   lists anything, run `git -C "<dir>/wt/s<k>" add -A` and
   `git -C "<dir>/wt/s<k>" commit -m "swarm <run>: session <k> work (auto-commit)"`.
   A session that is not allowed to run git leaves its work uncommitted on
   purpose; this is how it reaches the branch.
2. **Read `result.json`** (JSON, one object): `result` is the session's
   final report: save it to `sessions/<k>/report.md`. Also note
   `session_id` (save it in `run.json`), `is_error`, `terminal_reason`
   (`budget` means it hit its cap), `total_cost_usd` and
   `subagent_stats.spawned`. An empty or missing `result.json`, or a
   non-zero `exit_code`: read `stderr.log`, and treat the lane as failed.

## Stopping a lane

Stop its background task with your tool for stopping background tasks
(TaskStop or similar, with the `task_id` from `run.json`). Then make sure
no session process is left, by the session name: on Windows,
`Get-CimInstance Win32_Process` filtered on a `CommandLine` that contains
`swarm <run> s<k>`, and `Stop-Process` on what it finds; on macOS and Linux,
`pkill -f "swarm <run> s<k>"`. Record `stopped` in `run.json`.

## Retrying a lane

Ask the user first: it is a new session and costs more. Fix the lane's
`task.md` if that is why it failed, rebuild its `prompt.md`, delete its old
`exit_code`, and start it again with step 4. The worktree and branch stay,
so it continues from what the failed attempt committed.
