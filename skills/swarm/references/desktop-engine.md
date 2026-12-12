# desktop engine

Every lane runs as a session in the Claude Desktop app, in its own git
worktree, started with the app's start-session tool
(`mcp__ccd_session__start_session`). The sessions show in the sidebar and use
the app's login; the user can open, watch, answer and stop each one.

**There is no spending cap in this engine.** Say so at the launch gate.

## Starting a lane

The user started /swarm and said go at the gate, so they asked for these
sessions. For lane k:

1. **Brief**: build `sessions/<k>/prompt.md` as [run files](run-files.md)
   says, and pass it unchanged as the `prompt`.
2. **Start the session** with the start-session tool:
   - `initiation`: `"user_asked"`, `context`: `"fresh"`, `use_worktree`: `true`
   - `title`: `swarm s<k>: <lane in a few words>` (under 60 characters)
   - `name`: `swarm-s<k>`
   - `branch_name`: `swarm-<run>-s<k>`, shortened if needed
   - `source_branch`: the run's `base_branch`, unless it is `HEAD`
   - `background`: the overall task, that this is lane k of N of a swarm
     run, and that a coordinator session merges the branches
   - `model`, `effort`, `permission_mode`: from the settings, when set. The
     app refuses a higher model or permission mode than yours: then say so
     and use what it allows.
   - `wake_when_done`: `true`
3. **Record it**: look the session up
   (`mcp__ccd_session_mgmt__get_session` with the id the start returned) for
   its branch and worktree path, and save the session id, branch, worktree
   and state `running` in `run.json`. The app names the branch (it adds the
   user's prefix and a suffix), so always take it from there.

Follow the app's own rules for starting sessions (a title line before each
start). Start every lane before you end your turn.

## When a lane ends a turn

The app continues you with a note that quotes the session's latest report.
If it holds the swarm report, save it to `sessions/<k>/report.md`. If the
session stopped to ask the user something instead, leave it to the user and
wait.

Costs are not reported per session in this engine.

## Stopping a lane

Stop its turn with `mcp__ccd_session_mgmt__stop_session` and its session id,
and record `stopped` in `run.json`.

## Retrying a lane

Ask the user first: it costs more. Send the same session a message
(SendMessage to its session id) with what is missing; it keeps its worktree,
branch and context.

## Cleaning up

The sessions' worktrees belong to the app. Do not remove them with git.
Offer to archive the sessions instead (only on the user's yes); the app then
cleans up their worktrees.
