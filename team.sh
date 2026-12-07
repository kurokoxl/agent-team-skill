#!/usr/bin/env bash
# Agent team driver (any project). Run from anywhere inside a git repo.
#   team.sh detect                                                         check installed CLIs and models
#   team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]   configure PC or project team
#   team.sh team                                                           show active team (or NO_TEAM_SET / MISSING)
#   team.sh engine add NAME "RUN" ["MODELS"]                               add or override a local engine
#   team.sh init                                                           set up .agents/team/ in this repo
#   team.sh new <task_dir> ["<topic>"]                                     scaffold a task folder
#   team.sh turn <task> <ROLE> "<instr>" [full|lite] [--use engine:model]  one agent turn (BUILDER|REVIEWER|JUDGE)
#   team.sh discuss <task> [rounds] [--use ROLE=engine:model]...           review -> judge -> (LEAD decides) -> fix
#   team.sh resume <task> [rounds] [--use ROLE=engine:model]...            after LEAD post: fix, then continue
#   team.sh prompt <task> <ROLE> "<instr>" [full|lite]                     print the prompt (for LEAD or subagent)
#   team.sh status <task>                                                  show latest PROGRESS, HANDOFF, and last post
# Agents talk through <task>/THREAD.md and log to <task>/PROGRESS.md.
set -u
SKILL_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO"
TEAM=.agents/team

. "$SKILL_DIR/lib/engines.sh"
. "$SKILL_DIR/lib/config.sh"
cfg_load
QUOTA_RE='quota|rate.?limit|resource.?exhausted|exceeded|429|out of credits|usage limit|try again later'

get() { eval "printf '%s\n' \"\${$1:-}\""; }   # get BUILDER

inline() { # file max_bytes
  local f=$1 max=${2:-2500} sz
  [ -f "$f" ] || { echo "(missing: $f)"; return; }
  sz=$(wc -c < "$f" | tr -d '[:space:]')
  if [ "$sz" -gt "$max" ]; then
    head -c "$max" "$f"
    printf '\n[truncated — open %s if needed]\n' "$f"
  else
    cat "$f"
    printf '\n'
  fi
}

knowledge_status() {
  local f name hdr sha paths cur dirty
  for f in "$TEAM/knowledge/"*.md; do
    [ -f "$f" ] || continue
    name=$(basename "$f")
    [ "$name" = "INDEX.md" ] && continue
    hdr=$(grep -m1 '^<!-- verified:' "$f" 2>/dev/null) || { echo "- $name: UNSTAMPED"; continue; }
    sha=$(printf '%s' "$hdr" | sed -n 's/^<!-- verified:[[:space:]]*\([^[:space:]]*\).*/\1/p')
    paths=$(printf '%s' "$hdr" | sed -n 's/.*paths:[[:space:]]*\(.*\)-->/\1/p' | xargs 2>/dev/null || true)
    if [ -z "$sha" ]; then
      echo "- $name: UNSTAMPED"
      continue
    fi
    if [ -z "$paths" ] || [ "$paths" = "none" ] || [ "$sha" = "none" ] || ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      echo "- $name: STAMP=$sha (manual/external)"
      continue
    fi
    if ! cur=$(git log -1 --format=%H -- $paths 2>/dev/null) || ! dirty=$(git status --porcelain -- $paths 2>/dev/null) || [ -z "$cur" ]; then
      echo "- $name: UNSTAMPED"
      continue
    fi
    if [ -n "$dirty" ]; then
      echo "- $name: STALE ($sha -> dirty) — inspect uncommitted changes: git diff -- $paths"
    else
      case "$cur" in
        "$sha"*) echo "- $name: FRESH ($sha) — trust notes, skip reading $paths" ;;
        *) echo "- $name: STALE ($sha -> ${cur:0:7}) — inspect only: git diff $sha..HEAD -- $paths" ;;
      esac
    fi
  done
}

prompt_for() { # role task instr [mode=full]
  local role=$1 task=$2 instr=$3 mode=${4:-full} mem step1 step5 idx_block=""
  mem=$(echo "$role" | tr 'A-Z' 'a-z')
  if [ "$mode" = "lite" ]; then
    step1="1. Read first (lite): only HANDOFF.md (loaded below), $task/THREAD.md (rules at top + posts after HANDOFF.md \"Last THREAD post\", or from latest LEAD post if placeholder/stale; older posts only if cited), and cited file:line ranges (open REQUIREMENTS.md/PLAN.md/SPEC.md or knowledge/*.md only if a disputed ID cites them). Follow LEAD's plan and latest LEAD posts."
    step5="5. Before you finish: overwrite $task/HANDOFF.md (<= 35 lines). Update $TEAM/memory/$mem.md only for a new durable lesson (<= 40 lines; merge/prune). Do NOT edit $TEAM/knowledge/*.md (list any durable code facts under \"Knowledge candidates:\" in $task/HANDOFF.md). No secrets, passwords, tokens or personal/customer data anywhere."
  else
    step1="1. Read first: $task/CONTEXT.md if present (use it instead of grepping for target code/tests), $task/REQUIREMENTS.md, $task/PLAN.md, and $task/SPEC.md if present; read $TEAM/knowledge/*.md topic files ONLY if INDEX.md points to them and freshness is STALE/UNSTAMPED (if FRESH, trust notes and skip their source files); and $task/THREAD.md (rules at top + posts after HANDOFF.md \"Last THREAD post\", or from latest LEAD post if placeholder/stale; older posts only if cited). Follow LEAD's plan and latest LEAD posts; if the plan looks wrong, post a QUESTION instead of improvising."
    step5="5. Before you finish: overwrite $task/HANDOFF.md (<= 35 lines). Update $TEAM/memory/$mem.md with durable lessons (<= 40 lines; merge/prune, no duplicates). Do NOT edit $TEAM/knowledge/*.md unless you are REVIEWER on VERDICT: PASS (or LEAD at closeout); list any durable code facts under \"Knowledge candidates:\" in $task/HANDOFF.md. No secrets, passwords, tokens or personal/customer data anywhere."
    idx_block="### $TEAM/knowledge/INDEX.md
$(inline "$TEAM/knowledge/INDEX.md" 1500)"
  fi
  cat <<EOF
You are the $role of an agent team.
Rules: evidence beats opinion (file:line or test); edit only SPEC.md scope; never deploy/push/ssh/run destructive commands; project non-negotiables override all except the owner.
Do NOT open: SKILL.md, discuss.log, other roles' memory files, other task folders, base/ (unless the instruction or SPEC.md cites them).
0. Log progress: append one line per event to $task/PROGRESS.md as "<HH:MM> $role <STARTED|STEP|DONE|BLOCKED|QUESTION> <plan step #> — <what>". Log STARTED now, STEP per milestone (file edited, test run + result), DONE or BLOCKED (with reason) at the end. End your DONE line with "| opened: <file:lines, ...>" listing every file/range you read.
$step1
2. Open only the code files and line ranges this task needs (grep first, <=150 lines per read of SOURCE files — not diffs/task docs — unless SPEC asks for a full file). Do not read the whole codebase.
3. Your task this turn: $instr
4. Post in $task/THREAD.md: append a new post at the end in the thread format. End with one line: "Handoff: HANDOFF.md updated | Open: <IDs or none> | Do NOT re-check: <settled IDs>". Never edit others' posts.
$step5
Never deploy, push, ssh into production or run destructive commands. Respect the project's non-negotiables.

## Knowledge freshness
$(knowledge_status)

## Already loaded — do NOT re-read
### $TEAM/knowledge/project.md
$(inline "$TEAM/knowledge/project.md" 2500)
### $TEAM/memory/$mem.md
$(inline "$TEAM/memory/$mem.md" 2000)
### $task/HANDOFF.md
$(inline "$task/HANDOFF.md" 2500)
EOF
  [ -n "$idx_block" ] && printf '%s\n' "$idx_block"
  return 0
}

down_file() { # engine model
  local e=$1 m=$2
  m=${m//\//_}
  m=${m//:/_}
  printf '%s/.down_%s_%s\n' "$TEAM" "$e" "$m"
}

is_down() { # engine model
  local cdf
  [ "${COOLDOWN_MIN:-0}" -gt 0 ] 2>/dev/null || return 1
  cdf=$(down_file "$1" "$2")
  [ -f "$cdf" ] && [ -n "$(find "$cdf" -mmin -"$COOLDOWN_MIN" 2>/dev/null)" ]
}

_record_use() { # task role em
  local task=$1 role=$2 em=$3 reason=""
  mkdir -p "$task"
  if [ -f "$task/.fail_$role" ]; then
    reason=$(tr -d '\r' < "$task/.fail_$role" | head -n 1)
    rm -f "$task/.fail_$role"
  fi
  if [ -z "$reason" ]; then
    split_em "$(get "$role")"
    if ! eng_bin "$EM_ENGINE" >/dev/null 2>&1; then
      reason="missing"
    elif is_down "$EM_ENGINE" "$EM_MODEL"; then
      reason="quota"
    else
      reason="manual"
    fi
  fi
  printf '%s %s\n' "$em" "$reason" > "$task/.use_$role"
}

_try_engine() { # task role mode prompt em before [bypass_down=0]
  local task=$1 role=$2 mode=$3 p=$4 em=$5 before=$6 bypass_down=${7:-0}
  local e m out rc after
  split_em "$em"
  e=$EM_ENGINE
  m=$EM_MODEL
  if ! eng_bin "$e" >/dev/null 2>&1; then
    echo "[$(date +%H:%M:%S)] $role $em skipped (missing)" | tee -a "$task/discuss.log"
    _TURN_FAIL_EM="$em"
    _TURN_FAIL_REASON="missing"
    return 1
  fi
  if [ "$bypass_down" -eq 0 ] && is_down "$e" "$m"; then
    echo "[$(date +%H:%M:%S)] $role $em skipped (quota)" | tee -a "$task/discuss.log"
    _TURN_FAIL_EM="$em"
    _TURN_FAIL_REASON="quota"
    return 1
  fi
  echo "[$(date +%H:%M:%S)] $role turn on $em ($mode)" | tee -a "$task/discuss.log"
  out=$(eng_run "$e" "$m" "$p" "$TURN_TIMEOUT"); rc=$?
  [ -n "$out" ] && printf '%s\n' "$out" >> "$task/discuss.log"
  after=$(wc -c < "$task/THREAD.md")
  if [ "$rc" -eq 124 ]; then
    _TURN_FAIL_EM="$em"
    _TURN_FAIL_REASON="timeout"
    return 1
  elif [ "$rc" -ne 0 ]; then
    if printf '%s\n' "$out" | tail -20 | grep -qiE "$QUOTA_RE"; then
      mkdir -p "$TEAM"
      touch "$(down_file "$e" "$m")"
      _TURN_FAIL_EM="$em"
      _TURN_FAIL_REASON="quota"
    else
      _TURN_FAIL_EM="$em"
      _TURN_FAIL_REASON="error"
    fi
    return 1
  elif [ "$after" != "$before" ]; then
    return 0
  elif printf '%s\n' "$out" | tail -20 | grep -qiE "$QUOTA_RE"; then
    mkdir -p "$TEAM"
    touch "$(down_file "$e" "$m")"
    _TURN_FAIL_EM="$em"
    _TURN_FAIL_REASON="quota"
    return 1
  else
    echo "[$(date +%H:%M:%S)] NO_POST role=$role (turn ended without a THREAD post)" | tee -a "$task/discuss.log"
    return 2
  fi
}

turn() { # task role instr [mode=full] [--use engine:model]
  [ $# -ge 3 ] || { echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"; exit 2; }
  local task=$1 role=$2 instr=$3 mode="full" use_em=""
  shift 3
  case "$role" in
    BUILDER|REVIEWER|JUDGE) ;;
    *) echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"; exit 2 ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      full|lite) mode=$1 ;;
      --use)
        shift
        [ $# -gt 0 ] || { echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"; exit 2; }
        case "$1" in
          *:*)
            [ -n "${1%%:*}" ] && [ -n "${1#*:}" ] || { echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"; exit 2; }
            ;;
          *) echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"; exit 2 ;;
        esac
        use_em=$1
        ;;
      *)
        echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model]"
        exit 2
        ;;
    esac
    shift
  done

  mkdir -p "$task"
  [ -f "$task/THREAD.md" ] || cp "$SKILL_DIR/thread_template.md" "$task/THREAD.md"
  [ -f "$task/HANDOFF.md" ] || [ ! -f "$SKILL_DIR/templates/handoff.md" ] || cp "$SKILL_DIR/templates/handoff.md" "$task/HANDOFF.md"
  touch "$task/PROGRESS.md"

  local p primary before trc=0
  p=$(prompt_for "$role" "$task" "$instr" "$mode")
  primary=$(get "$role")
  before=$(wc -c < "$task/THREAD.md")
  _TURN_FAIL_EM=""
  _TURN_FAIL_REASON=""

  if [ -n "$use_em" ]; then
    _try_engine "$task" "$role" "$mode" "$p" "$use_em" "$before" 1 || trc=$?
    if [ "$trc" -eq 0 ]; then
      _record_use "$task" "$role" "$use_em"
      rm -f "$task/.fail_$role"
      return 0
    elif [ "$trc" -eq 2 ]; then
      _record_use "$task" "$role" "$use_em"
      return 1
    fi
  else
    local saved_em="" saved_reason="" saved_line=""
    if [ -f "$task/.use_$role" ]; then
      saved_line=$(tr -d '\r' < "$task/.use_$role" | head -n 1)
      saved_em=${saved_line%% *}
      [ "$saved_line" != "$saved_em" ] && saved_reason=${saved_line#* }
    fi

    if [ -n "$saved_em" ] && [ "$saved_reason" != "quota" ]; then
      _try_engine "$task" "$role" "$mode" "$p" "$saved_em" "$before" 0 || trc=$?
      if [ "$trc" -eq 0 ]; then
        rm -f "$task/.fail_$role"
        return 0
      elif [ "$trc" -eq 2 ]; then
        return 1
      fi
      local stick_em="$_TURN_FAIL_EM" stick_reason="$_TURN_FAIL_REASON"
      if [ -n "$primary" ] && [ "$primary" != "$saved_em" ]; then
        trc=0
        _try_engine "$task" "$role" "$mode" "$p" "$primary" "$before" 0 || trc=$?
        if [ "$trc" -eq 0 ]; then
          rm -f "$task/.fail_$role"
          return 0
        elif [ "$trc" -eq 2 ]; then
          return 1
        fi
      fi
      _TURN_FAIL_EM="$stick_em"
      _TURN_FAIL_REASON="$stick_reason"
    else
      _try_engine "$task" "$role" "$mode" "$p" "$primary" "$before" 0 || trc=$?
      if [ "$trc" -eq 0 ]; then
        rm -f "$task/.fail_$role"
        return 0
      elif [ "$trc" -eq 2 ]; then
        return 1
      fi
      if [ -n "$saved_em" ] && [ "$saved_em" != "$primary" ]; then
        trc=0
        _try_engine "$task" "$role" "$mode" "$p" "$saved_em" "$before" 0 || trc=$?
        if [ "$trc" -eq 0 ]; then
          rm -f "$task/.fail_$role"
          return 0
        elif [ "$trc" -eq 2 ]; then
          return 1
        fi
      fi
    fi
  fi

  [ -z "$use_em" ] && printf '%s\n' "$_TURN_FAIL_REASON" > "$task/.fail_$role"
  echo "[$(date +%H:%M:%S)] NEEDS_FALLBACK role=$role engine=$_TURN_FAIL_EM reason=$_TURN_FAIL_REASON" | tee -a "$task/discuss.log"
  return 4
}

last_post() { awk '/^### \[[0-9]+\]/{buf=""; cap=1} cap{buf=buf $0 "\n"} END{printf "%s", buf}' "$1/THREAD.md"; }
verdict() { last_post "$1" | grep -E '^[[:space:]*_>]*VERDICT: (PASS|FAIL)[[:space:]*_]*$' | tail -1; }

FIX_INSTR="Fix ONLY findings the JUDGE marked AGREE in its latest ruling, plus findings the LEAD marked CONFIRMED in a later LEAD post. Never fix a finding the JUDGE marked DISAGREE unless the LEAD CONFIRMED it, and never fix one the LEAD REJECTED. Stay within SPEC.md scope. Add tests, run the test commands in SPEC.md/CONTEXT.md/REPORT.md, append results to REPORT.md, post a summary per finding ID, record per finding ID in HANDOFF.md (file:start-end, test cmd + pass/fail counts, untouched files REVIEWER can skip), and refresh any diff files named in SPEC.md."

# Review loop (per round):
#   REVIEWER posts findings + VERDICT  ->  PASS ends the loop
#   JUDGE replies per finding: AGREE / DISAGREE: <evidence> / QUESTION
#   any DISAGREE/QUESTION -> stop with LEAD_DECISION_NEEDED (exit 3); LEAD posts CONFIRMED/REJECTED per ID,
#                            then runs: team.sh resume <task> [rounds]
#   otherwise              -> BUILDER fixes the AGREE items, next round re-reviews only the fixes
_LOOP_USE_BUILDER=""
_LOOP_USE_REVIEWER=""
_LOOP_USE_JUDGE=""

_loop_take_use() { # role -> sets _LOOP_USE_ARG and clears role var
  _LOOP_USE_ARG=""
  case "$1" in
    BUILDER)  _LOOP_USE_ARG=$_LOOP_USE_BUILDER;  _LOOP_USE_BUILDER="" ;;
    REVIEWER) _LOOP_USE_ARG=$_LOOP_USE_REVIEWER; _LOOP_USE_REVIEWER="" ;;
    JUDGE)    _LOOP_USE_ARG=$_LOOP_USE_JUDGE;    _LOOP_USE_JUDGE="" ;;
  esac
}

_run_stage_turn() { # task role instr mode rounds round
  local task=$1 role=$2 instr=$3 mode=$4 rounds=$5 round=$6 trc=0
  mkdir -p "$task"
  printf '%s %s\n' "$role" "$round" > "$task/.stage"
  _loop_take_use "$role"
  if [ -n "$_LOOP_USE_ARG" ]; then
    turn "$task" "$role" "$instr" "$mode" --use "$_LOOP_USE_ARG" || trc=$?
  else
    turn "$task" "$role" "$instr" "$mode" || trc=$?
  fi
  if [ "$trc" -eq 4 ]; then
    echo "continue: team.sh resume $task $rounds --use $role=<engine:model>" | tee -a "$task/discuss.log"
    return 4
  fi
  return "$trc"
}

_parse_loop_args() { # cmd task [rounds] [--use ROLE=engine:model]...
  local cmd=$1 task=$2; shift 2
  _LOOP_ROUNDS=2
  _LOOP_USE_BUILDER=""
  _LOOP_USE_REVIEWER=""
  _LOOP_USE_JUDGE=""
  local got_rounds=0 pair role em
  while [ $# -gt 0 ]; do
    case "$1" in
      --use)
        shift
        [ $# -gt 0 ] || { echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."; exit 2; }
        pair=$1
        case "$pair" in
          BUILDER=*|REVIEWER=*|JUDGE=*) ;;
          *) echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."; exit 2 ;;
        esac
        role=${pair%%=*}
        em=${pair#*=}
        case "$em" in
          *:*)
            [ -n "${em%%:*}" ] && [ -n "${em#*:}" ] || { echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."; exit 2; }
            ;;
          *) echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."; exit 2 ;;
        esac
        case "$role" in
          BUILDER)  _LOOP_USE_BUILDER=$em ;;
          REVIEWER) _LOOP_USE_REVIEWER=$em ;;
          JUDGE)    _LOOP_USE_JUDGE=$em ;;
        esac
        ;;
      *[!0-9]*|"")
        echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."
        exit 2
        ;;
      *)
        [ "$got_rounds" -eq 0 ] || { echo "usage: team.sh $cmd <task> [rounds] [--use ROLE=engine:model]..."; exit 2; }
        _LOOP_ROUNDS=$1
        got_rounds=1
        ;;
    esac
    shift
  done
  return 0
}

review_rounds() { # task first_round last_round [start_role=REVIEWER]
  local task=$1 first=$2 last=$3 start_role=${4:-REVIEWER} r rev_instr jpost ids stage_role
  stage_role=$start_role
  for r in $(seq "$first" "$last"); do
    if [ "$stage_role" = "REVIEWER" ]; then
      if [ "$r" -eq 1 ]; then
        rev_instr="Review round 1: start from the diff files named in SPEC.md/CONTEXT.md (or git diff); open source files only for surrounding context or callers. Check against REQUIREMENTS/SPEC and the non-negotiables. Number findings F1.<n> with file:line and a concrete fix. Nits under 'Nits'. End with VERDICT: PASS or VERDICT: FAIL."
      else
        rev_instr="Re-review round $r: verify ONLY BUILDER's fixes for the findings fixed last round and any lines newly touched since. Do NOT re-audit unchanged code or settled IDs (JUDGE DISAGREE + LEAD REJECTED, or already fixed) unless a fix touched them, and do NOT re-run tests BUILDER just passed unless disputing runtime behaviour. Number any new regression F${r}.<n>. End with VERDICT: PASS or VERDICT: FAIL."
      fi
      _run_stage_turn "$task" REVIEWER "$rev_instr" full "$last" "$r" || return $?
      if verdict "$task" | grep -q PASS; then
        rm -f "$task/.stage"
        echo "PASS (round $r)" | tee -a "$task/discuss.log"
        return 0
      fi
      stage_role="JUDGE"
    fi

    if [ "$stage_role" = "JUDGE" ]; then
      _run_stage_turn "$task" JUDGE "Reply to EVERY finding ID in the REVIEWER's latest post (not Nits): open the cited code, verify (a tiny test if the claim is about runtime behaviour), and answer AGREE (real, must fix) / DISAGREE: <evidence> (claim wrong, or true but harmless/out of scope) / QUESTION: <what LEAD must decide>. One line of evidence each. No code changes." lite "$last" "$r" || return $?
      jpost=$(last_post "$task")
      if echo "$jpost" | grep -qwE 'DISAGREE|QUESTION'; then
        ids=$(echo "$jpost" | grep -wE 'DISAGREE|QUESTION' | grep -oE 'F[0-9]+\.[0-9]+' | sort -u | tr '\n' ' ')
        echo "[$(date +%H:%M:%S)] LEAD_DECISION_NEEDED round=$r ids: ${ids:-see JUDGE post} — LEAD posts 'F<id>: CONFIRMED|REJECTED' in THREAD.md, then runs: team.sh resume $task" | tee -a "$task/discuss.log"
        rm -f "$task/.stage"
        echo "$r" > "$task/.review_round"
        return 3
      fi
      if echo "$jpost" | grep -qwE 'AGREE'; then
        stage_role="BUILDER"
      else
        echo "JUDGE agreed with no finding (round $r); skipping BUILDER fix." | tee -a "$task/discuss.log"
        stage_role="REVIEWER"
        continue
      fi
    fi

    if [ "$stage_role" = "BUILDER" ]; then
      _run_stage_turn "$task" BUILDER "$FIX_INSTR" full "$last" "$r" || return $?
      stage_role="REVIEWER"
    fi
  done
  rm -f "$task/.stage"
  echo "No PASS after round $last; LEAD decides." | tee -a "$task/discuss.log"
}

discuss() { # task [rounds] [--use ROLE=engine:model]...
  local task=$1
  _parse_loop_args discuss "$@"
  review_rounds "$task" 1 "$_LOOP_ROUNDS" REVIEWER
}

resume() { # task [rounds] [--use ROLE=engine:model]...  — after LEAD posted CONFIRMED/REJECTED decisions or NEEDS_FALLBACK
  local task=$1
  _parse_loop_args resume "$@"
  local rounds=$_LOOP_ROUNDS r role
  if [ -f "$task/.stage" ]; then
    read -r role r < "$task/.stage" || true
    case "${role:-}" in
      BUILDER|REVIEWER|JUDGE) ;;
      *) role="REVIEWER" ;;
    esac
    case "${r:-}" in
      *[!0-9]*|"") r=1 ;;
    esac
    [ "$r" -le "$rounds" ] || { rm -f "$task/.stage"; echo "No PASS after round $rounds; LEAD decides." | tee -a "$task/discuss.log"; return 0; }
    review_rounds "$task" "$r" "$rounds" "$role"
    return $?
  fi
  r=$(cat "$task/.review_round" 2>/dev/null || echo 1)
  rm -f "$task/.review_round"
  _run_stage_turn "$task" BUILDER "$FIX_INSTR" full "$rounds" "$r" || return $?
  rm -f "$task/.stage"
  [ "$r" -lt "$rounds" ] || { echo "Fixes applied after round $r (max $rounds); LEAD reviews or runs team.sh discuss again." | tee -a "$task/discuss.log"; return 0; }
  review_rounds "$task" $((r + 1)) "$rounds" REVIEWER
}

new_task() { # task_dir [topic]
  local task=$1 topic=${2:-$(basename "$1")} t
  mkdir -p "$task"
  touch "$task/PROGRESS.md"
  t=${topic//\\/\\\\}; t=${t//&/\\&}; t=${t//\//\\/}
  [ -f "$task/THREAD.md" ] || sed "s/<TOPIC>/$t/" "$SKILL_DIR/thread_template.md" > "$task/THREAD.md"
  [ -f "$task/HANDOFF.md" ] || [ ! -f "$SKILL_DIR/templates/handoff.md" ] || cp "$SKILL_DIR/templates/handoff.md" "$task/HANDOFF.md"
  [ -f "$task/CONTEXT.md" ] || [ ! -f "$SKILL_DIR/templates/context.md" ] || cp "$SKILL_DIR/templates/context.md" "$task/CONTEXT.md"
  echo "Created $task (fill REQUIREMENTS.md, PLAN.md, CONTEXT.md/SPEC.md, and first LEAD post in THREAD.md)."
}

status() { # task_dir
  local task=$1
  [ -f "$task/PROGRESS.md" ] && tail -n 6 "$task/PROGRESS.md" || echo "(no PROGRESS.md)"
  echo "---"
  [ -f "$task/HANDOFF.md" ] && cat "$task/HANDOFF.md" || echo "(no HANDOFF.md)"
  echo "---"
  [ -f "$task/THREAD.md" ] && last_post "$task" | head -n 60 || echo "(no THREAD.md)"
}

init() {
  mkdir -p "$TEAM/knowledge" "$TEAM/memory"
  [ -f "$TEAM/knowledge/INDEX.md" ] || cp "$SKILL_DIR/templates/INDEX.md" "$TEAM/knowledge/INDEX.md"
  [ -f "$TEAM/knowledge/project.md" ] || cp "$SKILL_DIR/templates/project.md" "$TEAM/knowledge/project.md"
  local r; for r in lead builder reviewer judge; do
    [ -f "$TEAM/memory/$r.md" ] || sed "s/<ROLE>/$(echo $r | tr a-z A-Z)/" "$SKILL_DIR/templates/memory.md" > "$TEAM/memory/$r.md"
  done
  [ -f "$TEAM/team.config" ] || cp "$SKILL_DIR/templates/team.config" "$TEAM/team.config"
  if [ -d .git ]; then
    mkdir -p .git/info
    grep -qxF "work/" .git/info/exclude 2>/dev/null || echo "work/" >> .git/info/exclude
    grep -qxF ".agents/team/.down_*" .git/info/exclude 2>/dev/null || echo ".agents/team/.down_*" >> .git/info/exclude
  fi
  team_cmd
  echo "Initialised $REPO/$TEAM. Next: LEAD fills $TEAM/knowledge/project.md (incl. non-negotiables)."
}

team_cmd() {
  if ! cfg_has_team; then
    echo "NO_TEAM_SET"
  fi
  local role val src status
  for role in BUILDER REVIEWER JUDGE; do
    eval "val=\${$role}"
    eval "src=\${SRC_$role}"
    split_em "$val"
    if eng_bin "$EM_ENGINE" >/dev/null 2>&1; then
      status="ok"
    else
      status="MISSING"
    fi
    printf '%s %s from=%s %s\n' "$role" "$val" "$src" "$status"
  done
}

setup_cmd() {
  local target_pc=0 mode="" arg role em pairs=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --pc)
        target_pc=1
        ;;
      --defaults)
        [ -z "$mode" ] || { echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"; exit 2; }
        mode="defaults"
        ;;
      --use-pc)
        [ -z "$mode" ] || { echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"; exit 2; }
        mode="use-pc"
        ;;
      BUILDER=*|REVIEWER=*|JUDGE=*)
        [ -z "$mode" ] || [ "$mode" = "pairs" ] || { echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"; exit 2; }
        mode="pairs"
        pairs[${#pairs[@]}]="$1"
        ;;
      *)
        echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"
        exit 2
        ;;
    esac
    shift
  done

  [ -n "$mode" ] || { echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"; exit 2; }

  local target_file
  if [ "$target_pc" -eq 1 ]; then
    target_file="$(_cfg_pc_file)"
  else
    target_file="$(_cfg_project_file)"
  fi

  if [ "$mode" = "use-pc" ]; then
    [ "$target_pc" -eq 0 ] || { echo "usage: team.sh setup --use-pc (applies to project team.config)"; exit 2; }
    cfg_remove "$target_file" BUILDER REVIEWER JUDGE BUILDER_MODEL REVIEWER_MODEL JUDGE_MODEL BUILDER_FALLBACK REVIEWER_FALLBACK JUDGE_FALLBACK
    return 0
  fi

  local models_out mrc
  if [ "$mode" = "defaults" ]; then
    local def_pairs=(
      "BUILDER=agy:gemini-4-hydrogen-high"
      "REVIEWER=agy:gemini-4-neon-medium"
      "JUDGE=agy:claude-sonnet-5-5-medium"
    )
    local write_pairs=()
    for arg in "${def_pairs[@]}"; do
      role=${arg%%=*}
      em=${arg#*=}
      split_em "$em"
      if eng_line "$EM_ENGINE" >/dev/null 2>&1 && eng_bin "$EM_ENGINE" >/dev/null 2>&1; then
        models_out=$(eng_models "$EM_ENGINE" 2>/dev/null)
        mrc=$?
        if [ "$mrc" -eq 0 ] && [ -n "$models_out" ] && ! printf '%s\n' "$models_out" | grep -qxF "$EM_MODEL"; then
          echo "WARN: model $EM_MODEL not in $EM_ENGINE list"
        fi
        write_pairs[${#write_pairs[@]}]="$arg"
      else
        echo "ASK role=$role (default engine $EM_ENGINE missing)"
      fi
    done
    if [ "${#write_pairs[@]}" -gt 0 ]; then
      cfg_write "$target_file" "${write_pairs[@]}"
    fi
    return 0
  fi

  for arg in "${pairs[@]}"; do
    em=${arg#*=}
    case "$em" in
      *:*) ;;
      *) echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"; exit 2 ;;
    esac
    split_em "$em"
    if [ -z "$EM_ENGINE" ] || [ -z "$EM_MODEL" ]; then
      echo "usage: team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]"
      exit 2
    fi
    if ! eng_line "$EM_ENGINE" >/dev/null 2>&1 || ! eng_bin "$EM_ENGINE" >/dev/null 2>&1; then
      echo "SETUP_REFUSED engine=$EM_ENGINE (not found on this PC) — pick another"
      exit 2
    fi
  done

  for arg in "${pairs[@]}"; do
    em=${arg#*=}
    split_em "$em"
    models_out=$(eng_models "$EM_ENGINE" 2>/dev/null)
    mrc=$?
    if [ "$mrc" -eq 0 ] && [ -n "$models_out" ] && ! printf '%s\n' "$models_out" | grep -qxF "$EM_MODEL"; then
      echo "WARN: model $EM_MODEL not in $EM_ENGINE list"
    fi
  done

  cfg_write "$target_file" "${pairs[@]}"
}

detect() {
  local name line rest models status bin found_str m_str ids
  for name in $(eng_names); do
    line=$(eng_line "$name") || continue
    rest=${line#*|}; rest=${rest#*|}; rest=${rest#*|}
    models=${rest%%|*}
    status=${rest#*|}
    bin=$(eng_bin "$name" 2>/dev/null || true)
    if [ -n "$bin" ]; then
      found_str="FOUND $bin"
    else
      found_str="MISSING"
    fi
    case "$models" in
      list:*)
        ids=$(eng_models "$name" 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]*$//')
        m_str="models: known: $ids"
        ;;
      cmd:*)
        if [ -n "$bin" ]; then
          ids=$(eng_models "$name" 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]*$//')
          if [ -n "$ids" ]; then
            m_str="models: $ids"
          else
            m_str="models: type your own"
          fi
        else
          m_str="models: type your own"
        fi
        ;;
      *)
        m_str="models: type your own"
        ;;
    esac
    printf '%s %s %s %s\n' "$name" "$found_str" "$status" "$m_str"
  done
  if ! timeout --version >/dev/null 2>&1; then
    echo "WARN: no timeout command"
  fi
}

engine_add() {
  local name=$1 run_tpl=$2 models=${3:-none}
  local local_conf="${AGENT_TEAM_HOME:-$HOME/.agents/team}/engines.local.conf"
  mkdir -p "$(dirname "$local_conf")"
  local new_line="$name||$run_tpl|$models|untested"
  local tmp replaced=0 line
  tmp=$(mktemp)
  if [ -f "$local_conf" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      if [ "${line%%|*}" = "$name" ]; then
        printf '%s\n' "$new_line" >> "$tmp"
        replaced=1
      else
        printf '%s\n' "$line" >> "$tmp"
      fi
    done < "$local_conf"
  fi
  if [ "$replaced" -eq 0 ]; then
    printf '%s\n' "$new_line" >> "$tmp"
  fi
  mv "$tmp" "$local_conf"
}

case "${1:-}" in
  init) init ;;
  detect) detect ;;
  team) team_cmd ;;
  setup) shift; setup_cmd "$@" ;;
  engine)
    [ "${2:-}" = "add" ] && [ -n "${3:-}" ] && [ -n "${4:-}" ] || { echo "usage: team.sh engine add <NAME> \"<RUN>\" [\"<MODELS>\"]"; exit 2; }
    case "$3" in
      *"|"*|*[[:space:]]*) echo "usage: team.sh engine add <NAME> \"<RUN>\" [\"<MODELS>\"]"; exit 2 ;;
    esac
    engine_add "$3" "$4" "${5:-none}"
    ;;
  new) [ -n "${2:-}" ] || { echo "usage: team.sh new <task_dir> [\"<topic>\"]"; exit 2; }; new_task "$2" "${3:-}" ;;
  turn) shift; turn "$@" ;;
  discuss) shift; [ $# -ge 1 ] || { echo "usage: team.sh discuss <task> [rounds] [--use ROLE=engine:model]..."; exit 2; }; discuss "$@" ;;
  resume) shift; [ $# -ge 1 ] || { echo "usage: team.sh resume <task> [rounds] [--use ROLE=engine:model]..."; exit 2; }; resume "$@" ;;
  prompt) [ -n "${4:-}" ] || { echo "usage: team.sh prompt <task> <ROLE> \"<instr>\" [full|lite]"; exit 2; }; prompt_for "$3" "$2" "$4" "${5:-full}" ;;
  status) [ -n "${2:-}" ] || { echo "usage: team.sh status <task>"; exit 2; }; status "$2" ;;
  *) echo "usage: team.sh init | detect | team | setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...] | engine add <NAME> \"<RUN>\" [\"<MODELS>\"] | new <task> [\"<topic>\"] | turn <task> <ROLE> \"<instr>\" [full|lite] [--use engine:model] | discuss <task> [rounds] [--use ROLE=engine:model]... | resume <task> [rounds] [--use ROLE=engine:model]... | prompt <task> <ROLE> \"<instr>\" [full|lite] | status <task>"; exit 2 ;;
esac
