#!/usr/bin/env bash
# swarm.sh - launcher and bookkeeping for /swarm runs.
#
# A run fans one job out to N Claude Code sessions. Every session works in
# its own git worktree on its own branch, and may use up to M subagents
# ("drones") of its own. This script does the mechanical parts: worktrees,
# launching, waiting, status, stopping, merging and cleanup. The planning and
# judging is done by the session that runs /swarm (the coordinator).
#
# Two engines:
#   cli      this script starts each session as a headless `claude -p`
#            process (needs a logged-in claude CLI; supports a spending cap)
#   desktop  the coordinator starts each session through the Claude Desktop
#            app; this script only renders the briefs and keeps the records
#
# Usage: swarm.sh <command> [args]
#   doctor [--engine E]         check git (and for cli: the claude CLI and
#                               its login)
#   init [options]              create a run; prints the run directory
#   brief <run> <k>             print session k's full brief (rules + task)
#   register <run> <k> [--session-id ID] [--branch B] [--worktree W]
#                      [--state S]
#                               record what the coordinator learned about a
#                               session it started (desktop engine)
#   launch <run> [--detach] [--only 1,3]
#                               cli engine: start the sessions; waits for all
#                               of them unless --detach
#   status [run]                one line per session (latest run by default)
#   list                        list runs in this repo
#   stop <run>                  cli engine: stop the sessions still running
#   merge <run> [--continue]    merge every session branch into
#                               swarm/<run-id>/merged in its own worktree
#   clean <run> [--delete-branches] [--purge]
#                               remove the run's worktrees (and branches,
#                               and the run's logs)
#
# init options:
#   --engine cli|desktop  --sessions N  --subagents M  --model X
#   --subagent-model Y  --effort E  --budget USD  --permission-mode P
#   --allowed-tools "A,B,C"  --task-slug S
#
# <run> is a run id (e.g. 20261212-153000-auth-refactor) or a path to the
# run directory.
#
# Environment:
#   SWARM_CLAUDE_BIN   claude executable to use (default: `claude` on PATH,
#                      then $CLAUDE_CODE_EXECPATH)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RULES_TEMPLATE="$SKILL_DIR/references/session-rules.md"

die()  { printf 'swarm: %s\n' "$*" >&2; exit 1; }
warn() { printf 'swarm: warning: %s\n' "$*" >&2; }
now()  { date '+%Y-%m-%d %H:%M:%S'; }

# ---------------------------------------------------------------- helpers --

repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || die "not inside a git repository"
}

swarm_home() { printf '%s/.swarm' "$(repo_root)"; }

claude_bin() {
  if [ -n "${SWARM_CLAUDE_BIN:-}" ]; then printf '%s' "$SWARM_CLAUDE_BIN"; return; fi
  if command -v claude >/dev/null 2>&1; then command -v claude; return; fi
  if [ -n "${CLAUDE_CODE_EXECPATH:-}" ] && [ -x "${CLAUDE_CODE_EXECPATH}" ]; then
    printf '%s' "$CLAUDE_CODE_EXECPATH"; return
  fi
  return 1
}

# Variables that tie a process to the Claude Code session that launched it.
# Child sessions must start clean, as standalone sessions of their own.
CHILD_ENV_UNSET=(
  CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_CODE_HOST_SESSION_ID
  CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_ENTRYPOINT
  CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN
  CLAUDE_CODE_SESSION_ATTENDED CLAUDE_PID CLAUDE_EFFORT
)
child_env() {
  local args=() v
  for v in "${CHILD_ENV_UNSET[@]}"; do args+=(-u "$v"); done
  env "${args[@]}" "$@"
}

gen_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    uuidgen | tr 'A-Z' 'a-z'; return
  fi
  local h
  h=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  printf '%s-%s-4%s-%02x%s-%s\n' "${h:0:8}" "${h:8:4}" "${h:13:3}" \
    $(( (0x${h:16:2} & 0x3f) | 0x80 )) "${h:18:2}" "${h:20:12}"
}

# run.env is KEY=VALUE, one per line; values are taken literally.
env_get() { # file key
  local line
  line=$(grep -m1 "^$2=" "$1" 2>/dev/null) || { printf ''; return; }
  printf '%s' "${line#*=}"
}

resolve_run() { # id-or-path -> absolute run dir
  local arg="${1:-}" home
  home="$(swarm_home)/runs"
  if [ -z "$arg" ]; then
    arg=$(ls -1 "$home" 2>/dev/null | sort | tail -n1)
    [ -n "$arg" ] || die "no runs yet in $home"
  fi
  if [ -d "$arg" ] && [ -f "$arg/run.env" ]; then (cd "$arg" && pwd); return; fi
  if [ -d "$home/$arg" ]; then printf '%s/%s' "$home" "$arg"; return; fi
  die "no such run: $arg"
}

session_ids() { # run dir -> 1 2 3 ...
  ls -1 "$1/sessions" 2>/dev/null | grep -E '^[0-9]+$' | sort -n
}

pid_alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }

# Kill a process and everything under it, children first. `ps -ef` puts the
# pid in column 2 and the parent pid in column 3 on Linux, macOS and MSYS.
kill_tree() {
  local pid="$1" child
  for child in $(ps -ef 2>/dev/null | awk -v p="$pid" 'NR > 1 && $3 == p { print $2 }'); do
    kill_tree "$child"
  done
  kill "$pid" 2>/dev/null || true
}

json_num() { # file key -> first numeric value of "key":
  grep -o "\"$2\":[0-9.eE+-]*" "$1" 2>/dev/null | head -n1 | cut -d: -f2
}

session_state() { # session dir
  local s="$1"
  # Desktop sessions: the coordinator records the state it saw in the app.
  if [ -f "$s/state" ]; then cat "$s/state"; return; fi
  if [ -f "$s/stopped" ]; then echo stopped; return; fi
  if [ ! -f "$s/pid" ]; then echo pending; return; fi
  if [ ! -f "$s/exit_code" ]; then
    if pid_alive "$(cat "$s/pid")"; then echo running; else echo lost; fi
    return
  fi
  if [ "$(cat "$s/exit_code")" != "0" ]; then echo failed; return; fi
  if grep -q '"is_error":true' "$s/result.json" 2>/dev/null; then echo error; return; fi
  echo done
}

# ------------------------------------------------------------------ doctor --

cmd_doctor() {
  local ok=1 bin ver engine=cli
  while [ $# -gt 0 ]; do
    case "$1" in
      --engine) engine="$2"; shift 2 ;;
      *) die "doctor: unknown option $1" ;;
    esac
  done
  case "$engine" in cli|desktop) ;; *) die "--engine must be cli or desktop" ;; esac
  echo "engine:       $engine"
  if git rev-parse --show-toplevel >/dev/null 2>&1; then
    echo "git repo:     $(repo_root)"
    if ! git rev-parse --verify -q HEAD >/dev/null; then
      echo "              no commits yet: make a first commit before swarming"; ok=0
    fi
  else
    echo "git repo:     NOT a git repository (swarm needs git worktrees)"; ok=0
  fi

  if [ "$engine" = desktop ]; then
    echo "claude CLI:   not needed (the app starts the sessions)"
  elif bin=$(claude_bin); then
    ver=$("$bin" --version 2>/dev/null | head -n1)
    echo "claude CLI:   $bin ($ver)"
    local auth
    auth=$(child_env "$bin" auth status 2>/dev/null || true)
    if printf '%s' "$auth" | grep -q '"loggedIn": *true'; then
      echo "login:        ok"
    elif [ -n "${ANTHROPIC_API_KEY:-}" ]; then
      echo "login:        ANTHROPIC_API_KEY is set"
    else
      echo "login:        NOT logged in. Sessions started by swarm run on their own,"
      echo "              outside this app, so the CLI needs its own login. Run once"
      echo "              in a terminal:"
      echo "                \"$bin\" auth login"
      if [ "${CLAUDE_CODE_ENTRYPOINT:-}" = claude-desktop ]; then
        echo "              Or, inside Claude Desktop, use the desktop engine,"
        echo "              which needs no CLI login."
      fi
      ok=0
    fi
  else
    echo "claude CLI:   NOT found. Put \`claude\` on PATH or set SWARM_CLAUDE_BIN."; ok=0
  fi

  if git rev-parse --show-toplevel >/dev/null 2>&1; then
    if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
      echo "working tree: has uncommitted changes. Sessions start from HEAD and"
      echo "              will NOT see them."
    else
      echo "working tree: clean"
    fi
  fi
  [ "$ok" = 1 ] && { echo "ready"; return 0; }
  return 1
}

# -------------------------------------------------------------------- init --

cmd_init() {
  local sessions=3 subagents=2 model="" sub_model="" effort="" budget=""
  local perm="acceptEdits" tools="" slug="" engine="cli"
  while [ $# -gt 0 ]; do
    case "$1" in
      --engine)          engine="$2"; shift 2 ;;
      --sessions)        sessions="$2"; shift 2 ;;
      --subagents)       subagents="$2"; shift 2 ;;
      --model)           model="$2"; shift 2 ;;
      --subagent-model)  sub_model="$2"; shift 2 ;;
      --effort)          effort="$2"; shift 2 ;;
      --budget)          budget="$2"; shift 2 ;;
      --permission-mode) perm="$2"; shift 2 ;;
      --allowed-tools)   tools="$2"; shift 2 ;;
      --task-slug)       slug="$2"; shift 2 ;;
      *) die "init: unknown option $1" ;;
    esac
  done
  case "$sessions"  in ''|*[!0-9]*) die "--sessions must be a whole number" ;; esac
  case "$subagents" in ''|*[!0-9]*) die "--subagents must be a whole number" ;; esac
  [ "$sessions" -ge 1 ] || die "--sessions must be at least 1"
  case "$engine" in cli|desktop) ;; *) die "--engine must be cli or desktop" ;; esac
  [ "$perm" = "bypassPermissions" ] && \
    warn "bypassPermissions lets every session run any command unasked"
  if [ "$engine" = desktop ] && [ -n "$budget" ]; then
    warn "the desktop engine has no spending cap: --budget is recorded but not enforced"
  fi

  local root base id dir exclude
  root=$(repo_root)
  base=$(git rev-parse --verify -q HEAD) || die "no commits yet: commit something first"
  slug=$(printf '%s' "$slug" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-' | sed 's/--*/-/g; s/^-//; s/-$//' | cut -c1-40)
  id="$(date +%Y%m%d-%H%M%S)${slug:+-$slug}"
  dir="$root/.swarm/runs/$id"
  mkdir -p "$dir/sessions" || die "cannot create $dir"
  for k in $(seq 1 "$sessions"); do mkdir -p "$dir/sessions/$k"; done

  # Keep .swarm out of git status without touching the repo's .gitignore.
  exclude="$(git rev-parse --git-common-dir)/info/exclude"
  mkdir -p "$(dirname "$exclude")"
  grep -qx '.swarm/' "$exclude" 2>/dev/null || printf '.swarm/\n' >> "$exclude"

  {
    echo "RUN_ID=$id"
    echo "ENGINE=$engine"
    echo "CREATED=$(now)"
    echo "BASE_SHA=$base"
    echo "BASE_BRANCH=$(git rev-parse --abbrev-ref HEAD)"
    echo "SESSIONS=$sessions"
    echo "SUBAGENTS=$subagents"
    echo "MODEL=$model"
    echo "SUBAGENT_MODEL=$sub_model"
    echo "EFFORT=$effort"
    echo "BUDGET_USD=$budget"
    echo "PERMISSION_MODE=$perm"
    echo "ALLOWED_TOOLS=$tools"
  } > "$dir/run.env"
  printf '%s\n' "$dir"
}

# ------------------------------------------------------------------ launch --

# The rules template has blocks that apply only to some runs:
#   <!-- if:TAG -->  ...  <!-- /if -->     (one line each, not nested)
# Tags: cli, desktop, drones, nodrones, cli-drones, desktop-drones.
render_rules() { # run_dir k -> stdout
  local dir="$1" k="$2" env="$1/run.env"
  local run n m engine sub_model branch tags drone_model=""
  [ -f "$RULES_TEMPLATE" ] || die "missing $RULES_TEMPLATE"
  run=$(env_get "$env" RUN_ID)
  n=$(env_get "$env" SESSIONS)
  m=$(env_get "$env" SUBAGENTS)
  engine=$(env_get "$env" ENGINE); engine=${engine:-cli}
  sub_model=$(env_get "$env" SUBAGENT_MODEL)
  branch="swarm/$run/s$k"
  if [ "$m" -gt 0 ]; then
    tags=" $engine drones $engine-drones "
  else
    tags=" $engine nodrones "
  fi
  if [ -n "$sub_model" ] && [ "$sub_model" != inherit ]; then
    drone_model=", with \`model: \"$sub_model\"\`"
  fi
  awk -v tags="$tags" '
    /^<!-- if:[a-z-]+ -->$/ {
      t = $0; sub(/^<!-- if:/, "", t); sub(/ -->$/, "", t)
      inblk = 1; keep = index(tags, " " t " ") > 0; next
    }
    /^<!-- \/if -->$/ { inblk = 0; next }
    !inblk || keep { print }
  ' "$RULES_TEMPLATE" | sed \
    -e "s|{{RUN_ID}}|$run|g" -e "s|{{K}}|$k|g" -e "s|{{N}}|$n|g" \
    -e "s|{{SUBAGENTS}}|$m|g" -e "s|{{BRANCH}}|$branch|g" \
    -e "s|{{DRONE_MODEL}}|$drone_model|g"
}

# The full brief a desktop session gets as its first message.
cmd_brief() {
  local dir k s
  dir=$(resolve_run "${1:-}"); k="${2:-}"
  s="$dir/sessions/$k"
  [ -n "$k" ] && [ -d "$s" ] || die "brief: no session $k in this run"
  [ -s "$s/task.md" ] || die "session $k has no task.md yet"
  {
    render_rules "$dir" "$k"
    printf '\n---\n\n# Your workstream (session %s of %s)\n\n' "$k" "$(env_get "$dir/run.env" SESSIONS)"
    cat "$s/task.md"
  } > "$s/prompt.md"
  cat "$s/prompt.md"
}

cmd_register() {
  local dir k s
  dir=$(resolve_run "${1:-}"); k="${2:-}"; shift 2 2>/dev/null || die "register: need <run> <k>"
  s="$dir/sessions/$k"
  [ -d "$s" ] || die "register: no session $k in this run"
  while [ $# -gt 0 ]; do
    case "$1" in
      --session-id) printf '%s\n' "$2" > "$s/session_id"; shift 2 ;;
      --branch)     printf '%s\n' "$2" > "$s/branch"; shift 2 ;;
      --worktree)   printf '%s\n' "$2" > "$s/worktree"; shift 2 ;;
      --state)
        case "$2" in
          started|done|partial|blocked|failed|stopped) printf '%s\n' "$2" > "$s/state" ;;
          *) die "--state must be started, done, partial, blocked, failed or stopped" ;;
        esac
        shift 2 ;;
      *) die "register: unknown option $1" ;;
    esac
  done
  [ -f "$s/started_at" ] || date '+%Y-%m-%d %H:%M:%S' > "$s/started_at"
  echo "session $k: recorded"
}

agents_json() { # subagent model -> stdout
  local model="$1" model_part=""
  if [ -n "$model" ] && [ "$model" != "inherit" ]; then
    model_part=",\"model\":\"$model\""
  fi
  printf '{"swarm-drone":{"description":"%s","prompt":"%s"%s}}' \
    "A focused worker for one slice of a swarm session's workstream. Give it a self-contained slice, the files it owns, and what done looks like." \
    "You are a swarm drone: a subagent that does one slice of a larger job, in parallel with other drones. Do exactly the slice you were given and edit only the files it says you own; if the slice needs a change elsewhere, do not make it, report it. Work without asking questions: nobody can answer them. Check your own work where you can (build, tests, re-reading the diff). Finish with a short report: what you changed (file paths), what you checked and how, and anything you did not finish." \
    "$model_part"
}

start_session() { # run_dir k
  local dir="$1" k="$2" s="$1/sessions/$2"
  local env="$dir/run.env" run n m branch wt sid bin
  run=$(env_get "$env" RUN_ID)
  n=$(env_get "$env" SESSIONS)
  m=$(env_get "$env" SUBAGENTS)
  bin=$(claude_bin) || die "claude CLI not found"
  [ -s "$s/task.md" ] || die "session $k has no task.md"

  if [ -f "$s/pid" ] && [ ! -f "$s/exit_code" ] && pid_alive "$(cat "$s/pid")"; then
    warn "session $k is already running"; return 0
  fi
  rm -f "$s/exit_code" "$s/stopped" "$s/ended_at"

  branch="swarm/$run/s$k"
  wt="$dir/wt/s$k"
  if [ ! -d "$wt" ]; then
    if git show-ref --verify -q "refs/heads/$branch"; then
      git worktree add -q "$wt" "$branch" >/dev/null || die "worktree for session $k failed"
    else
      git worktree add -q -b "$branch" "$wt" "$(env_get "$env" BASE_SHA)" >/dev/null \
        || die "worktree for session $k failed"
    fi
  fi
  sid=$(gen_uuid)
  printf '%s\n' "$branch" > "$s/branch"
  printf '%s\n' "$wt" > "$s/worktree"
  printf '%s\n' "$sid" > "$s/session_id"

  render_rules "$dir" "$k" > "$s/rules.md"
  agents_json "$(env_get "$env" SUBAGENT_MODEL)" > "$s/agents.json"
  {
    printf '# Swarm run %s - session %s of %s\n\n' "$run" "$k" "$n"
    printf 'Your branch: `%s`. Your working directory is your own worktree.\n\n' "$branch"
    cat "$s/task.md"
  } > "$s/prompt.md"

  local args=(-p --output-format json --session-id "$sid"
              --append-system-prompt "$(cat "$s/rules.md")")
  local v
  if [ "$m" -gt 0 ]; then
    args+=(--agents "$(cat "$s/agents.json")")
  else
    args+=(--disallowedTools "Agent,Task")
  fi
  v=$(env_get "$env" MODEL);           [ -n "$v" ] && args+=(--model "$v")
  v=$(env_get "$env" EFFORT);          [ -n "$v" ] && args+=(--effort "$v")
  v=$(env_get "$env" BUDGET_USD);      [ -n "$v" ] && args+=(--max-budget-usd "$v")
  v=$(env_get "$env" PERMISSION_MODE); [ -n "$v" ] && args+=(--permission-mode "$v")
  if "$bin" --help 2>/dev/null | grep -q -- '--name'; then
    args+=(--name "swarm $run s$k")
  fi
  v=$(env_get "$env" ALLOWED_TOOLS);   [ -n "$v" ] && args+=(--allowedTools "$v")

  (
    trap '' HUP
    date '+%Y-%m-%d %H:%M:%S' > "$s/started_at"
    cd "$wt" || exit 1
    child_env "$bin" "${args[@]}" < "$s/prompt.md" > "$s/result.json" 2> "$s/stderr.log"
    code=$?
    # Commit whatever the session left uncommitted, so no work is lost and
    # the branch always shows what the session did.
    if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
      git add -A >/dev/null 2>&1 && \
      git commit -q -m "swarm $run: session $k work (auto-commit)" >/dev/null 2>&1
    fi
    date '+%Y-%m-%d %H:%M:%S' > "$s/ended_at"
    printf '%s\n' "$code" > "$s/exit_code"
  ) &
  printf '%s\n' "$!" > "$s/pid"
  printf 'started session %s on %s (session id %s)\n' "$k" "$branch" "$sid"
}

cmd_launch() {
  local dir="" detach=0 only=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --detach) detach=1; shift ;;
      --only)   only="$2"; shift 2 ;;
      *) dir="$1"; shift ;;
    esac
  done
  dir=$(resolve_run "$dir")
  if [ "$(env_get "$dir/run.env" ENGINE)" = desktop ]; then
    die "this run uses the desktop engine: the coordinator starts its sessions through the app"
  fi
  claude_bin >/dev/null || die "claude CLI not found (see: swarm.sh doctor)"
  cd "$(repo_root)" || exit 1

  local k pids=()
  for k in $(session_ids "$dir"); do
    if [ -n "$only" ] && ! printf ',%s,' "$only" | grep -q ",$k,"; then continue; fi
    start_session "$dir" "$k" || die "could not start session $k"
    pids+=("$(cat "$dir/sessions/$k/pid")")
  done
  [ ${#pids[@]} -gt 0 ] || die "no sessions to start"
  printf 'launched: %s\n' "$(env_get "$dir/run.env" RUN_ID)"

  if [ "$detach" = 1 ]; then
    disown -a 2>/dev/null || true
    echo "detached; check progress with: swarm.sh status $(basename "$dir")"
    return 0
  fi
  local p
  for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
  echo "all sessions finished"
  cmd_status "$dir"
}

# ------------------------------------------------------------------ status --

cmd_status() {
  local dir; dir=$(resolve_run "${1:-}")
  local env="$dir/run.env" base total=0 k s state cost spawned commits stat sid
  base=$(env_get "$env" BASE_SHA)
  printf 'run %s  base %s  sessions %s x subagents %s  budget/session %s\n' \
    "$(env_get "$env" RUN_ID)" "${base:0:8}" "$(env_get "$env" SESSIONS)" \
    "$(env_get "$env" SUBAGENTS)" "$(env_get "$env" BUDGET_USD | sed 's/^$/none/')"
  printf '%-4s %-8s %-9s %-8s %-7s %-28s %s\n' \
    "#" "state" "cost" "drones" "commits" "changes" "session id"
  for k in $(session_ids "$dir"); do
    s="$dir/sessions/$k"
    state=$(session_state "$s")
    cost=$(json_num "$s/result.json" total_cost_usd)
    spawned=$(json_num "$s/result.json" spawned)
    commits="-"; stat="-"
    if [ -f "$s/branch" ] && git show-ref --verify -q "refs/heads/$(cat "$s/branch")"; then
      commits=$(git rev-list --count "$base..$(cat "$s/branch")" 2>/dev/null || echo "?")
      stat=$(git diff --shortstat "$base...$(cat "$s/branch")" 2>/dev/null \
             | sed -E 's/ files? changed/f/; s/ insertions?\(\+\)/+/; s/ deletions?\(-\)/-/; s/,//g; s/^ +//')
      [ -n "$stat" ] || stat="no changes"
    fi
    sid=$(cat "$s/session_id" 2>/dev/null || echo "-")
    if [ -n "$cost" ]; then
      total=$(awk -v a="$total" -v b="$cost" 'BEGIN{printf "%.4f", a+b}')
      cost=$(awk -v c="$cost" 'BEGIN{printf "$%.2f", c}')
    else
      cost="-"
    fi
    printf '%-4s %-8s %-9s %-8s %-7s %-28s %s\n' \
      "$k" "$state" "$cost" "${spawned:--}" "$commits" "$stat" "$sid"
  done
  if [ "$(env_get "$env" ENGINE)" = desktop ]; then
    printf 'desktop engine: the sessions are in the app sidebar; cost is not tracked here\n'
  else
    printf 'total cost so far: $%.2f\n' "$total"
    printf 'open a session:    claude --resume <session id>   (from its worktree)\n'
  fi
}

cmd_list() {
  local home; home="$(swarm_home)/runs"
  [ -d "$home" ] || { echo "no runs yet"; return 0; }
  local r
  for r in $(ls -1 "$home" | sort); do
    printf '%s  sessions=%s subagents=%s  created %s\n' "$r" \
      "$(env_get "$home/$r/run.env" SESSIONS)" "$(env_get "$home/$r/run.env" SUBAGENTS)" \
      "$(env_get "$home/$r/run.env" CREATED)"
  done
}

# -------------------------------------------------------------------- stop --

cmd_stop() {
  local dir; dir=$(resolve_run "${1:-}")
  local k s pid
  if [ "$(env_get "$dir/run.env" ENGINE)" = desktop ]; then
    echo "desktop run: stop its sessions in the app. Their ids:"
    for k in $(session_ids "$dir"); do
      printf '  session %s: %s\n' "$k" "$(cat "$dir/sessions/$k/session_id" 2>/dev/null || echo 'not started')"
    done
    return 0
  fi
  for k in $(session_ids "$dir"); do
    s="$dir/sessions/$k"
    [ -f "$s/pid" ] || continue
    [ -f "$s/exit_code" ] && continue
    pid=$(cat "$s/pid")
    if pid_alive "$pid"; then
      # Mark it first, so the session's own wrapper knows it was stopped.
      date '+%Y-%m-%d %H:%M:%S' > "$s/stopped"
      kill_tree "$pid"
      echo "stopped session $k"
    fi
  done
  if command -v taskkill >/dev/null 2>&1; then
    # On Windows the claude.exe child is not always reached through the
    # MSYS process tree; find it by its session id instead.
    for k in $(session_ids "$dir"); do
      s="$dir/sessions/$k"
      [ -f "$s/stopped" ] && [ -f "$s/session_id" ] || continue
      powershell.exe -NoProfile -Command \
        "Get-CimInstance Win32_Process | Where-Object { \$_.CommandLine -like '*$(cat "$s/session_id")*' } | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force }" \
        >/dev/null 2>&1 || true
    done
  fi
}

# ------------------------------------------------------------------- merge --

cmd_merge() {
  local dir="" cont=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --continue) cont=1; shift ;;
      *) dir="$1"; shift ;;
    esac
  done
  dir=$(resolve_run "$dir")
  cd "$(repo_root)" || exit 1
  local env="$dir/run.env" run base mbranch mwt done_list k branch
  run=$(env_get "$env" RUN_ID)
  base=$(env_get "$env" BASE_SHA)
  mbranch="swarm/$run/merged"
  mwt="$dir/wt/merged"
  done_list="$dir/merged.txt"
  touch "$done_list"

  if [ ! -d "$mwt" ]; then
    if git show-ref --verify -q "refs/heads/$mbranch"; then
      git worktree add -q "$mwt" "$mbranch" >/dev/null || die "merge worktree failed"
    else
      git worktree add -q -b "$mbranch" "$mwt" "$base" >/dev/null || die "merge worktree failed"
    fi
  fi

  if git -C "$mwt" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    [ "$cont" = 1 ] || die "a merge is in progress in $mwt: resolve it, then run merge --continue"
    if [ -n "$(git -C "$mwt" diff --name-only --diff-filter=U)" ]; then
      die "conflicts remain in: $(git -C "$mwt" diff --name-only --diff-filter=U | tr '\n' ' ')"
    fi
    git -C "$mwt" add -A && git -C "$mwt" commit -q --no-edit || die "could not commit the resolved merge"
    cat "$dir/merging" >> "$done_list" 2>/dev/null; rm -f "$dir/merging"
    echo "committed resolved merge"
  fi

  for k in $(session_ids "$dir"); do
    branch=$(cat "$dir/sessions/$k/branch" 2>/dev/null) || continue
    grep -qx "$k" "$done_list" && continue
    git show-ref --verify -q "refs/heads/$branch" || { warn "no branch for session $k"; continue; }
    if [ "$(git rev-list --count "$base..$branch")" = 0 ]; then
      echo "session $k: no commits, skipped"; echo "$k" >> "$done_list"; continue
    fi
    if git -C "$mwt" merge -q --no-ff -m "swarm $run: merge session $k" "$branch" >/dev/null 2>&1; then
      echo "session $k: merged"; echo "$k" >> "$done_list"
    else
      echo "$k" > "$dir/merging"
      echo "session $k: CONFLICT in:"
      git -C "$mwt" diff --name-only --diff-filter=U | sed 's/^/  /'
      echo "resolve in $mwt, then run: swarm.sh merge $run --continue"
      return 2
    fi
  done
  echo "all sessions merged into $mbranch"
  echo "worktree: $mwt"
  git -C "$mwt" diff --shortstat "$base" | sed 's/^/total:/'
}

# ------------------------------------------------------------------- clean --

cmd_clean() {
  local dir="" del=0 purge=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --delete-branches) del=1; shift ;;
      --purge) purge=1; shift ;;
      *) dir="$1"; shift ;;
    esac
  done
  dir=$(resolve_run "$dir")
  cd "$(repo_root)" || exit 1
  local run k s wt
  run=$(env_get "$dir/run.env" RUN_ID)
  for k in $(session_ids "$dir"); do
    s="$dir/sessions/$k"
    if [ "$(session_state "$s")" = running ]; then
      die "session $k is still running: stop the run first"
    fi
  done
  for wt in "$dir"/wt/*; do
    [ -d "$wt" ] || continue
    git worktree remove --force "$wt" && echo "removed worktree $wt"
  done
  git worktree prune
  if [ "$del" = 1 ]; then
    git for-each-ref --format='%(refname:short)' "refs/heads/swarm/$run/" | while read -r b; do
      git branch -q -D "$b" && echo "deleted branch $b"
    done
  fi
  if [ "$purge" = 1 ]; then
    rm -rf "$dir" && echo "deleted run directory $dir"
  fi
}

# -------------------------------------------------------------------- main --

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  doctor) cmd_doctor "$@" ;;
  init)   cmd_init "$@" ;;
  brief)  cmd_brief "$@" ;;
  register) cmd_register "$@" ;;
  launch) cmd_launch "$@" ;;
  status) cmd_status "$@" ;;
  list)   cmd_list "$@" ;;
  stop)   cmd_stop "$@" ;;
  merge)  cmd_merge "$@" ;;
  clean)  cmd_clean "$@" ;;
  ""|-h|--help|help) sed -n '2,49p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command: $cmd (try --help)" ;;
esac
