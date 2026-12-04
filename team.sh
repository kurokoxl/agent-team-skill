#!/usr/bin/env bash
# Agent team driver (any project). Run from anywhere inside a git repo.
#   team.sh init                                            set up .agents/team/ in this repo
#   team.sh new <task_dir> ["<topic>"]                      scaffold a task folder
#   team.sh turn <task_dir> <ROLE> "<instr>" [full|lite]    one agent turn (BUILDER|REVIEWER|JUDGE)
#   team.sh discuss <task_dir> [rounds]                     review -> judge -> (LEAD decides disputes) -> fix, until VERDICT: PASS
#   team.sh resume <task_dir> [rounds]                      after LEAD's CONFIRMED/REJECTED post: fix, then continue the loop
#   team.sh prompt <task_dir> <ROLE> "<instr>" [full|lite]  print the prompt (for LEAD via Agent tool)
#   team.sh status <task_dir>                               show latest PROGRESS, HANDOFF, and last post
# Agents talk through <task_dir>/THREAD.md and log to <task_dir>/PROGRESS.md.
set -u
SKILL_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO"
TEAM=.agents/team

# Defaults (override in .agents/team/team.config or env)
BUILDER_MODEL=gemini-4-hydrogen-high;     BUILDER_FALLBACK=haiku
REVIEWER_MODEL=gemini-4-neon-medium;      REVIEWER_FALLBACK=sonnet
JUDGE_MODEL=claude-sonnet-5-5-medium;     JUDGE_FALLBACK=sonnet
AGY_TIMEOUT=45m
AGY_COOLDOWN_MIN=360
[ -f "$TEAM/team.config" ] && . "$TEAM/team.config"

find_bin() { # name, candidate globs...
  local name=$1; shift
  command -v "$name" 2>/dev/null && return
  command -v "$name.exe" 2>/dev/null && return
  local c; for c in "$@"; do ls -d $c 2>/dev/null; done | sort -V | tail -1
}
AGY=${AGY:-$(find_bin agy "$HOME/AppData/Local/agy/bin/agy.exe" "/c/Users/${USERNAME:-${USER:-x}}/AppData/Local/agy/bin/agy.exe" "$HOME/.local/bin/agy")}
CLAUDE=${CLAUDE:-$(find_bin claude "$HOME/AppData/Roaming/Claude/claude-code/*/*/claude.exe" "/c/Users/${USERNAME:-${USER:-x}}/AppData/Roaming/Claude/claude-code/*/*/claude.exe" "$HOME/.claude/local/claude")}
QUOTA_RE='quota|rate.?limit|resource.?exhausted|exceeded|429|out of credits|usage limit|try again later'

get() { eval echo "\${$1_$2}"; }   # get BUILDER MODEL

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

turn() { # task role instr [mode=full]
  local task=$1 role=$2 instr=$3 mode=${4:-full} p m out rc before after cdf skip
  mkdir -p "$task"
  [ -f "$task/THREAD.md" ] || cp "$SKILL_DIR/thread_template.md" "$task/THREAD.md"
  [ -f "$task/HANDOFF.md" ] || [ ! -f "$SKILL_DIR/templates/handoff.md" ] || cp "$SKILL_DIR/templates/handoff.md" "$task/HANDOFF.md"
  touch "$task/PROGRESS.md"
  p=$(prompt_for "$role" "$task" "$instr" "$mode")
  m=$(get "$role" MODEL)
  before=$(wc -c < "$task/THREAD.md")
  cdf="$TEAM/.agy_down_$m"
  skip=0
  [ -f "$cdf" ] && [ -n "$(find "$cdf" -mmin -"$AGY_COOLDOWN_MIN" 2>/dev/null)" ] && skip=1
  rc=1; out="agy not found"
  if [ "$skip" -eq 1 ]; then
    out="agy cooldown"
    echo "[$(date +%H:%M:%S)] $role agy skipped for $m (cooldown; rm $cdf to retry)" | tee -a "$task/discuss.log"
  elif [ -n "$AGY" ]; then
    echo "[$(date +%H:%M:%S)] $role turn on agy $m ($mode)" | tee -a "$task/discuss.log"
    out=$("$AGY" --model "$m" --dangerously-skip-permissions --add-dir . --print-timeout "$AGY_TIMEOUT" -p "$p" 2>&1); rc=$?
    echo "$out" >> "$task/discuss.log"
    if [ "$rc" -ne 0 ] && echo "$out" | tail -20 | grep -qiE "$QUOTA_RE"; then
      mkdir -p "$TEAM"
      touch "$cdf"
    fi
  fi
  after=$(wc -c < "$task/THREAD.md")
  if [ "$rc" -ne 0 ] || { echo "$out" | tail -20 | grep -qiE "$QUOTA_RE" && [ "$after" = "$before" ]; }; then
    m=$(get "$role" FALLBACK)
    echo "[$(date +%H:%M:%S)] $role agy unavailable (rc=$rc) -> fallback Claude Code $m" | tee -a "$task/discuss.log"
    if [ -z "$CLAUDE" ]; then
      echo "[$(date +%H:%M:%S)] FALLBACK_NEEDS_LEAD role=$role model=$m (claude CLI not found)" | tee -a "$task/discuss.log"; return 1
    fi
    out=$(printf '%s' "$p" | "$CLAUDE" -p --model "$m" --dangerously-skip-permissions --add-dir . 2>&1); rc=$?
    echo "$out" >> "$task/discuss.log"
    if [ "$rc" -ne 0 ] || echo "$out" | grep -qiE "failed to authenticate|not logged in|oauth"; then
      echo "[$(date +%H:%M:%S)] FALLBACK_NEEDS_LEAD role=$role model=$m (claude CLI not usable): LEAD runs this turn via the Agent tool" | tee -a "$task/discuss.log"
      return 1
    fi
  fi
  after=$(wc -c < "$task/THREAD.md")
  if [ "$after" = "$before" ]; then
    echo "[$(date +%H:%M:%S)] NO_POST role=$role (turn ended without a THREAD post)" | tee -a "$task/discuss.log"
    return 1
  fi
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
review_rounds() { # task first_round last_round
  local task=$1 first=$2 last=$3 r rev_instr jpost ids
  for r in $(seq "$first" "$last"); do
    if [ "$r" -eq 1 ]; then
      rev_instr="Review round 1: start from the diff files named in SPEC.md/CONTEXT.md (or git diff); open source files only for surrounding context or callers. Check against REQUIREMENTS/SPEC and the non-negotiables. Number findings F1.<n> with file:line and a concrete fix. Nits under 'Nits'. End with VERDICT: PASS or VERDICT: FAIL."
    else
      rev_instr="Re-review round $r: verify ONLY BUILDER's fixes for the findings fixed last round and any lines newly touched since. Do NOT re-audit unchanged code or settled IDs (JUDGE DISAGREE + LEAD REJECTED, or already fixed) unless a fix touched them, and do NOT re-run tests BUILDER just passed unless disputing runtime behaviour. Number any new regression F${r}.<n>. End with VERDICT: PASS or VERDICT: FAIL."
    fi
    turn "$task" REVIEWER "$rev_instr" || return 1
    if verdict "$task" | grep -q PASS; then echo "PASS (round $r)" | tee -a "$task/discuss.log"; return 0; fi
    turn "$task" JUDGE "Reply to EVERY finding ID in the REVIEWER's latest post (not Nits): open the cited code, verify (a tiny test if the claim is about runtime behaviour), and answer AGREE (real, must fix) / DISAGREE: <evidence> (claim wrong, or true but harmless/out of scope) / QUESTION: <what LEAD must decide>. One line of evidence each. No code changes." lite || return 1
    jpost=$(last_post "$task")
    if echo "$jpost" | grep -qwE 'DISAGREE|QUESTION'; then
      ids=$(echo "$jpost" | grep -wE 'DISAGREE|QUESTION' | grep -oE 'F[0-9]+\.[0-9]+' | sort -u | tr '\n' ' ')
      echo "[$(date +%H:%M:%S)] LEAD_DECISION_NEEDED round=$r ids: ${ids:-see JUDGE post} — LEAD posts 'F<id>: CONFIRMED|REJECTED' in THREAD.md, then runs: team.sh resume $task" | tee -a "$task/discuss.log"
      echo "$r" > "$task/.review_round"
      return 3
    fi
    if echo "$jpost" | grep -qwE 'AGREE'; then
      turn "$task" BUILDER "$FIX_INSTR" || return 1
    else
      echo "JUDGE agreed with no finding (round $r); skipping BUILDER fix." | tee -a "$task/discuss.log"
    fi
  done
  echo "No PASS after round $last; LEAD decides." | tee -a "$task/discuss.log"
}

discuss() { # task rounds
  review_rounds "$1" 1 "${2:-2}"
}

resume() { # task [rounds]  — after LEAD posted CONFIRMED/REJECTED decisions
  local task=$1 rounds=${2:-2} r
  r=$(cat "$task/.review_round" 2>/dev/null || echo 1)
  rm -f "$task/.review_round"
  turn "$task" BUILDER "$FIX_INSTR" || return 1
  [ "$r" -lt "$rounds" ] || { echo "Fixes applied after round $r (max $rounds); LEAD reviews or runs team.sh discuss again." | tee -a "$task/discuss.log"; return 0; }
  review_rounds "$task" $((r + 1)) "$rounds"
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
    grep -qxF ".agents/team/.agy_down_*" .git/info/exclude 2>/dev/null || echo ".agents/team/.agy_down_*" >> .git/info/exclude
  fi
  echo "agy:    ${AGY:-NOT FOUND}"; echo "claude: ${CLAUDE:-NOT FOUND}"
  echo "Initialised $REPO/$TEAM. Next: LEAD fills $TEAM/knowledge/project.md (incl. non-negotiables)."
}

case "${1:-}" in
  init) init ;;
  new) [ -n "${2:-}" ] || { echo "usage: team.sh new <task_dir> [\"<topic>\"]"; exit 2; }; new_task "$2" "${3:-}" ;;
  turn) [ -n "${4:-}" ] || { echo "usage: team.sh turn <task> <ROLE> \"<instr>\" [full|lite]"; exit 2; }; turn "$2" "$3" "$4" "${5:-full}" ;;
  discuss) [ -n "${2:-}" ] || { echo "usage: team.sh discuss <task> [rounds]"; exit 2; }; discuss "$2" "${3:-2}" ;;
  resume) [ -n "${2:-}" ] || { echo "usage: team.sh resume <task> [rounds]"; exit 2; }; resume "$2" "${3:-2}" ;;
  prompt) [ -n "${4:-}" ] || { echo "usage: team.sh prompt <task> <ROLE> \"<instr>\" [full|lite]"; exit 2; }; prompt_for "$3" "$2" "$4" "${5:-full}" ;;
  status) [ -n "${2:-}" ] || { echo "usage: team.sh status <task>"; exit 2; }; status "$2" ;;
  *) echo "usage: team.sh init | new <task> [\"<topic>\"] | turn <task> <ROLE> \"<instr>\" [full|lite] | discuss <task> [rounds] | resume <task> [rounds] | prompt <task> <ROLE> \"<instr>\" [full|lite] | status <task>"; exit 2 ;;
esac
