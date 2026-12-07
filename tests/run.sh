#!/usr/bin/env bash
set -u

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GIT_BIN_DIR="$(dirname "$(command -v git)")"
BASE_PATH="$REPO_ROOT/tests/fakebin:$GIT_BIN_DIR:/usr/bin:/bin"

_test_fails=0

fail() {
  echo "  FAIL: $*" >&2
  _test_fails=$((_test_fails + 1))
}

assert_eq() {
  local expected=$1 actual=$2 msg=${3:-assert_eq}
  if [ "$expected" != "$actual" ]; then
    echo "  FAIL ($msg): expected=[$expected] actual=[$actual]" >&2
    _test_fails=$((_test_fails + 1))
    return 1
  fi
  return 0
}

assert_contains() {
  local haystack=$1 needle=$2 msg=${3:-assert_contains}
  case "$haystack" in
    *"$needle"*) return 0 ;;
    *)
      echo "  FAIL ($msg): [$needle] not found in [$haystack]" >&2
      _test_fails=$((_test_fails + 1))
      return 1
      ;;
  esac
}

test_detect_found_and_missing() {
  local out agy_line
  out=$(bash "$REPO_ROOT/team.sh" detect) || { fail "team.sh detect exited non-zero"; return; }
  assert_contains "$out" "agy FOUND" "agy should be FOUND"
  assert_contains "$out" "codex MISSING" "codex should be MISSING"
  agy_line=$(printf '%s\n' "$out" | grep '^agy ' || true)
  assert_contains "$agy_line" "models: m-one m-two" "agy models"
  case "$agy_line" in
    *"models: m-one m-two") ;;
    *) fail "agy line has unexpected models suffix: $agy_line" ;;
  esac
}

test_detect_known_list() {
  local out claude_line
  out=$(bash "$REPO_ROOT/team.sh" detect) || { fail "team.sh detect exited non-zero"; return; }
  claude_line=$(printf '%s\n' "$out" | grep '^claude ' || true)
  assert_contains "$claude_line" "known: haiku sonnet opus" "claude known list"
}

test_local_engine_overrides() {
  bash "$REPO_ROOT/team.sh" engine add agy "x {prompt}" || { fail "engine add failed"; return; }
  if [ ! -f "$REPO_ROOT/lib/engines.sh" ]; then
    fail "lib/engines.sh missing"
    return
  fi
  . "$REPO_ROOT/lib/engines.sh"
  local line
  line=$(eng_line agy) || { fail "eng_line agy failed"; return; }
  assert_eq "agy||x {prompt}|none|untested" "$line" "local override"
}

test_engine_add_new() {
  bash "$REPO_ROOT/team.sh" engine add mycli "-m {model} {prompt}" || { fail "engine add mycli failed"; return; }
  local out my_line
  out=$(bash "$REPO_ROOT/team.sh" detect) || { fail "detect failed"; return; }
  my_line=$(printf '%s\n' "$out" | grep '^mycli ' || true)
  assert_contains "$my_line" "untested" "mycli untested"
  assert_contains "$my_line" "type your own" "mycli type your own"
}

test_prompt_passthrough() {
  if [ ! -f "$REPO_ROOT/lib/engines.sh" ]; then
    fail "lib/engines.sh missing"
    return
  fi
  . "$REPO_ROOT/lib/engines.sh"
  local p expected
  p='a "b" $HOME `x`
c'
  expected="$FAKE_LOG/expected.prompt"
  printf '%s' "$p" > "$expected"
  eng_run agy m "$p" 1m >/dev/null || { fail "eng_run agy failed"; return; }
  cmp -s "$expected" "$FAKE_LOG/agy.prompt" || fail "agy prompt mismatch"
  eng_run claude m "$p" 1m >/dev/null || { fail "eng_run claude failed"; return; }
  cmp -s "$expected" "$FAKE_LOG/claude.prompt" || fail "claude prompt mismatch"
}

test_bin_path_with_space() {
  if [ ! -f "$REPO_ROOT/lib/engines.sh" ]; then
    fail "lib/engines.sh missing"
    return
  fi
  mkdir -p "$HOME/my bin"
  cp "$REPO_ROOT/tests/fakebin/copilot" "$HOME/my bin/copilot"
  chmod +x "$HOME/my bin/copilot"
  mkdir -p "$AGENT_TEAM_HOME"
  printf 'copilot|"~/my bin/copilot"|-p {prompt} --model {model}|none|untested\n' > "$AGENT_TEAM_HOME/engines.local.conf"
  local clean_path="$GIT_BIN_DIR:/usr/bin:/bin"
  local bin rc=0
  PATH="$clean_path" bash -c '
    set -u
    . "$1/lib/engines.sh"
    bin=$(eng_bin copilot) || exit 1
    [ "$bin" = "$HOME/my bin/copilot" ] || { echo "wrong bin: $bin" >&2; exit 1; }
    eng_run copilot auto "hello space" 1m >/dev/null
  ' _ "$REPO_ROOT" || rc=$?
  assert_eq "0" "$rc" "bin path with space execution"
  local got
  got=$(cat "$FAKE_LOG/copilot.prompt" 2>/dev/null || true)
  assert_eq "hello space" "$got" "copilot prompt from space path"
}

test_timeout_wrap() {
  if [ ! -f "$REPO_ROOT/lib/engines.sh" ]; then
    fail "lib/engines.sh missing"
    return
  fi
  . "$REPO_ROOT/lib/engines.sh"
  local rc=0
  FAKE_MODE_COPILOT=sleep eng_run copilot m p 1s >/dev/null || rc=$?
  assert_eq "124" "$rc" "timeout wrap rc 124"
}

test_defaults_only() {
  local out
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team.sh team exited non-zero"; return; }
  assert_contains "$out" "NO_TEAM_SET" "defaults only NO_TEAM_SET"
  assert_contains "$out" "BUILDER agy:gemini-4-hydrogen-high from=default" "default builder"
}

test_no_team_set() {
  rm -rf "$AGENT_TEAM_HOME"
  local out rc=0
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || rc=$?
  assert_eq "0" "$rc" "no_team_set exit 0"
  assert_contains "$out" "NO_TEAM_SET" "no_team_set output"
}

test_old_project_config() {
  mkdir -p .agents/team
  cat > .agents/team/team.config <<'EOF'
# Agent team models for this project (sourced by team.sh). Primary = agy model id, FALLBACK = Claude Code model.
BUILDER_MODEL=gemini-4-hydrogen-high;     BUILDER_FALLBACK=haiku
REVIEWER_MODEL=gemini-4-neon-medium;      REVIEWER_FALLBACK=sonnet
JUDGE_MODEL=claude-sonnet-5-5-medium;     JUDGE_FALLBACK=sonnet
AGY_TIMEOUT=45m
AGY_COOLDOWN_MIN=360
EOF
  local out
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team failed"; return; }
  assert_contains "$out" "BUILDER agy:gemini-4-hydrogen-high from=project" "old project builder"
  assert_contains "$out" "REVIEWER agy:gemini-4-neon-medium from=project" "old project reviewer"
  assert_contains "$out" "JUDGE agy:claude-sonnet-5-5-medium from=project" "old project judge"
  case "$out" in
    *haiku*) fail "old BUILDER_FALLBACK=haiku should have no effect: $out" ;;
  esac
}

test_old_project_beats_new_pc() {
  mkdir -p "$AGENT_TEAM_HOME" .agents/team
  printf 'BUILDER=copilot:auto\n' > "$AGENT_TEAM_HOME/pc.config"
  printf 'BUILDER_MODEL=x\n' > .agents/team/team.config
  local out
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team failed"; return; }
  assert_contains "$out" "BUILDER agy:x from=project" "old project beats new pc"
}

test_pc_then_project() {
  mkdir -p "$AGENT_TEAM_HOME" .agents/team
  cat > "$AGENT_TEAM_HOME/pc.config" <<'EOF'
BUILDER=agy:m-one
REVIEWER=copilot:auto
JUDGE=claude:sonnet
EOF
  printf 'JUDGE=claude:opus\n' > .agents/team/team.config
  local out
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team failed"; return; }
  assert_contains "$out" "BUILDER agy:m-one from=pc" "builder from pc"
  assert_contains "$out" "REVIEWER copilot:auto from=pc" "reviewer from pc"
  assert_contains "$out" "JUDGE claude:opus from=project" "judge from project"
}

test_env_wins() {
  mkdir -p "$AGENT_TEAM_HOME" .agents/team
  printf 'BUILDER=agy:m-one\n' > "$AGENT_TEAM_HOME/pc.config"
  printf 'BUILDER=copilot:auto\n' > .agents/team/team.config
  local out
  out=$(BUILDER=claude:haiku bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team failed"; return; }
  assert_contains "$out" "BUILDER claude:haiku from=env" "env wins"
}

test_split_first_colon() {
  if [ ! -f "$REPO_ROOT/lib/config.sh" ]; then
    fail "lib/config.sh missing"
    return
  fi
  . "$REPO_ROOT/lib/engines.sh"
  . "$REPO_ROOT/lib/config.sh"
  split_em "opencode:opencode/grok"
  assert_eq "opencode" "$EM_ENGINE" "opencode engine"
  assert_eq "opencode/grok" "$EM_MODEL" "opencode model"
  split_em "x:y:z"
  assert_eq "x" "$EM_ENGINE" "x engine"
  assert_eq "y:z" "$EM_MODEL" "y:z model"
}

test_crlf_config() {
  mkdir -p .agents/team
  printf 'BUILDER=claude:opus\nREVIEWER=copilot:auto\nJUDGE=agy:m-one\n' > .agents/team/team.config
  local out_lf out_crlf
  out_lf=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team lf failed"; return; }
  printf 'BUILDER=claude:opus\r\nREVIEWER=copilot:auto\r\nJUDGE=agy:m-one\r\n' > .agents/team/team.config
  out_crlf=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team crlf failed"; return; }
  assert_eq "$out_lf" "$out_crlf" "crlf loads same as lf"
}

test_setup_refuses_missing() {
  local out rc=0
  out=$(bash "$REPO_ROOT/team.sh" setup --pc BUILDER=codex:m 2>&1) || rc=$?
  assert_eq "2" "$rc" "setup refuses missing rc 2"
  assert_contains "$out" "SETUP_REFUSED" "setup refuses missing message"
  [ ! -f "$AGENT_TEAM_HOME/pc.config" ] || fail "pc.config should not be created"
}

test_setup_writes_and_converts() {
  mkdir -p .agents/team
  cat > .agents/team/team.config <<'EOF'
# Keep this comment
BUILDER_MODEL=gemini-4-hydrogen-high;     BUILDER_FALLBACK=haiku
REVIEWER_MODEL=gemini-4-neon-medium;      REVIEWER_FALLBACK=sonnet
JUDGE_MODEL=claude-sonnet-5-5-medium;     JUDGE_FALLBACK=sonnet
AGY_TIMEOUT=45m
AGY_COOLDOWN_MIN=360
EOF
  bash "$REPO_ROOT/team.sh" setup REVIEWER=copilot:auto >/dev/null 2>&1 || { fail "setup failed"; return; }
  local content
  content=$(cat .agents/team/team.config)
  assert_contains "$content" "# Keep this comment" "keeps comments"
  assert_contains "$content" "BUILDER=agy:gemini-4-hydrogen-high" "converts builder"
  assert_contains "$content" "REVIEWER=copilot:auto" "writes reviewer"
  assert_contains "$content" "JUDGE=agy:claude-sonnet-5-5-medium" "converts judge"
  case "$content" in
    *_MODEL*) fail "should have no *_MODEL keys: $content" ;;
    *_FALLBACK*) fail "should have no *_FALLBACK keys: $content" ;;
  esac
}

test_setup_defaults_missing_engine() {
  local no_agy_bin="$HOME/no_agy_bin"
  mkdir -p "$no_agy_bin"
  cp "$REPO_ROOT/tests/fakebin/claude" "$no_agy_bin/claude"
  cp "$REPO_ROOT/tests/fakebin/copilot" "$no_agy_bin/copilot"
  chmod +x "$no_agy_bin/claude" "$no_agy_bin/copilot"
  local out rc=0
  out=$(PATH="$no_agy_bin:$GIT_BIN_DIR:/usr/bin:/bin" bash "$REPO_ROOT/team.sh" setup --pc --defaults 2>&1) || rc=$?
  assert_eq "0" "$rc" "setup --defaults rc 0"
  assert_contains "$out" "ASK role=BUILDER" "ask builder"
  assert_contains "$out" "ASK role=REVIEWER" "ask reviewer"
  assert_contains "$out" "ASK role=JUDGE" "ask judge"
}

test_use_pc() {
  mkdir -p "$AGENT_TEAM_HOME" .agents/team
  cat > "$AGENT_TEAM_HOME/pc.config" <<'EOF'
BUILDER=agy:m-one
REVIEWER=copilot:auto
JUDGE=claude:sonnet
EOF
  cat > .agents/team/team.config <<'EOF'
BUILDER=claude:haiku
REVIEWER_MODEL=old-rev
JUDGE=copilot:auto
EOF
  bash "$REPO_ROOT/team.sh" setup --use-pc >/dev/null 2>&1 || { fail "setup --use-pc failed"; return; }
  local out
  out=$(bash "$REPO_ROOT/team.sh" team 2>&1) || { fail "team failed"; return; }
  assert_contains "$out" "BUILDER agy:m-one from=pc" "builder from pc after --use-pc"
  assert_contains "$out" "REVIEWER copilot:auto from=pc" "reviewer from pc after --use-pc"
  assert_contains "$out" "JUDGE claude:sonnet from=pc" "judge from pc after --use-pc"
}

test_turn_ok() {
  local out rc=0
  out=$(BUILDER=agy:m FAKE_MODE_AGY=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "0" "$rc" "turn ok rc 0"
  assert_contains "$(cat work/t/THREAD.md)" "### [9] FAKE" "thread post added"
  assert_contains "$(cat work/t/discuss.log)" "BUILDER turn on agy:m (full)" "discuss log line"
}

test_turn_quota_marks_down() {
  local out rc=0
  out=$(BUILDER=agy:m FAKE_MODE_AGY=quota bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "4" "$rc" "turn quota rc 4"
  assert_contains "$(cat work/t/discuss.log)" "NEEDS_FALLBACK role=BUILDER engine=agy:m reason=quota" "quota needs fallback"
  [ -f .agents/team/.down_agy_m ] || fail ".down_agy_m should exist"
}

test_turn_missing() {
  local out rc=0
  out=$(BUILDER=codex:x bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "4" "$rc" "turn missing rc 4"
  assert_contains "$(cat work/t/discuss.log)" "NEEDS_FALLBACK role=BUILDER engine=codex:x reason=missing" "missing needs fallback"
}

test_turn_error() {
  local out rc=0
  out=$(BUILDER=copilot:m FAKE_MODE_COPILOT=error bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "4" "$rc" "turn error rc 4"
  assert_contains "$(cat work/t/discuss.log)" "NEEDS_FALLBACK role=BUILDER engine=copilot:m reason=error" "error needs fallback"
}

test_turn_timeout() {
  local out rc=0
  out=$(BUILDER=copilot:m TURN_TIMEOUT=1s FAKE_MODE_COPILOT=sleep bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "4" "$rc" "turn timeout rc 4"
  assert_contains "$(cat work/t/discuss.log)" "NEEDS_FALLBACK role=BUILDER engine=copilot:m reason=timeout" "timeout needs fallback"
}

test_turn_nopost() {
  local out rc=0 log
  out=$(BUILDER=agy:m FAKE_MODE_AGY=nopost bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" 2>&1) || rc=$?
  assert_eq "1" "$rc" "turn nopost rc 1"
  log=$(cat work/t/discuss.log)
  assert_contains "$log" "NO_POST role=BUILDER" "nopost log line"
  case "$log" in
    *NEEDS_FALLBACK*) fail "nopost should not log NEEDS_FALLBACK: $log" ;;
  esac
}

test_use_flag() {
  local rc=0
  BUILDER=agy:m FAKE_MODE_AGY=quota bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "initial quota rc 4"
  rc=0
  BUILDER=agy:m FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" --use claude:haiku >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "use flag rc 0"
  [ -f "$FAKE_LOG/claude.args" ] || fail "claude should have run"
  assert_eq "claude:haiku quota" "$(cat work/t/.use_BUILDER 2>/dev/null || true)" ".use_BUILDER content"
}

test_use_file_while_down() {
  mkdir -p .agents/team work/t
  touch .agents/team/.down_agy_m
  printf 'claude:haiku quota\n' > work/t/.use_BUILDER
  local rc=0 log
  BUILDER=agy:m FAKE_MODE_AGY=ok FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "use file while down rc 0"
  log=$(cat work/t/discuss.log)
  assert_contains "$log" "skipped (quota)" "agy skipped quota"
  [ -f "$FAKE_LOG/claude.args" ] || fail "claude should have run"
  [ ! -f "$FAKE_LOG/agy.args" ] || fail "agy should not have run while down"
  case "$log" in
    *NEEDS_FALLBACK*) fail "should not log NEEDS_FALLBACK: $log" ;;
  esac
}

test_use_file_after_cooldown() {
  mkdir -p .agents/team work/t
  touch .agents/team/.down_agy_m
  printf 'claude:haiku quota\n' > work/t/.use_BUILDER
  local rc=0
  COOLDOWN_MIN=0 BUILDER=agy:m FAKE_MODE_AGY=ok FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "after cooldown rc 0"
  [ -f "$FAKE_LOG/agy.args" ] || fail "agy should be tried first after cooldown"
  [ ! -f "$FAKE_LOG/claude.args" ] || fail "claude should not run when agy succeeds"
}

test_use_file_error_sticks() {
  mkdir -p work/t
  printf 'claude:haiku error\n' > work/t/.use_BUILDER
  local rc=0
  BUILDER=agy:m FAKE_MODE_AGY=ok FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "use file error sticks rc 0"
  [ -f "$FAKE_LOG/claude.args" ] || fail "claude should run first"
  [ ! -f "$FAKE_LOG/agy.args" ] || fail "agy should never be called when error sticks"
}

test_use_fails_too() {
  mkdir -p .agents/team work/t
  touch .agents/team/.down_agy_m
  printf 'claude:haiku quota\n' > work/t/.use_BUILDER
  local rc=0
  BUILDER=agy:m FAKE_MODE_AGY=quota FAKE_MODE_CLAUDE=error bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "use fails too rc 4"
  assert_contains "$(cat work/t/discuss.log)" "NEEDS_FALLBACK role=BUILDER engine=claude:haiku reason=error" "fallback reports .use engine"
}

test_discuss_stops_and_resumes() {
  local out rc=0
  out=$(REVIEWER=agy:m-rev JUDGE=copilot:auto BUILDER=copilot:auto FAKE_MODE_AGY=quota FAKE_MODE_COPILOT=ok bash "$REPO_ROOT/team.sh" discuss work/t 1 2>&1) || rc=$?
  assert_eq "4" "$rc" "discuss quota rc 4"
  assert_eq "REVIEWER 1" "$(cat work/t/.stage 2>/dev/null || true)" ".stage should be REVIEWER 1"
  assert_contains "$out" "continue: team.sh resume work/t 1 --use REVIEWER=" "continue line printed"
  rc=0
  out=$(REVIEWER=agy:m-rev JUDGE=copilot:auto BUILDER=copilot:auto FAKE_MODE_CLAUDE=ok FAKE_MODE_COPILOT=ok bash "$REPO_ROOT/team.sh" resume work/t 1 --use REVIEWER=claude:sonnet 2>&1) || rc=$?
  assert_eq "0" "$rc" "resume rc 0"
  assert_contains "$(cat "$FAKE_LOG/claude.prompt" 2>/dev/null || true)" "Review round 1" "resumed at REVIEWER round 1"
  [ ! -f work/t/.stage ] || fail ".stage should be removed after discuss completes"
}

test_resume_without_stage() {
  mkdir -p work/t
  printf '1\n' > work/t/.review_round
  local rc=0
  BUILDER=agy:m REVIEWER=copilot:auto JUDGE=copilot:auto FAKE_MODE_AGY=ok FAKE_MODE_COPILOT=ok bash "$REPO_ROOT/team.sh" resume work/t 1 >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "resume without stage rc 0"
  [ -f "$FAKE_LOG/agy.args" ] || fail "BUILDER should run"
  assert_contains "$(cat "$FAKE_LOG/agy.prompt" 2>/dev/null || true)" "Fix ONLY findings" "starts with BUILDER fix"
  [ ! -f "$FAKE_LOG/copilot.args" ] || fail "REVIEWER/JUDGE should not run when r==rounds"
  [ ! -f work/t/.review_round ] || fail ".review_round should be removed"
}

test_use_failed_override_not_saved() {
  local rc=0
  BUILDER=agy:m FAKE_MODE_AGY=quota bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "initial quota rc 4"
  assert_eq "quota" "$(cat work/t/.fail_BUILDER 2>/dev/null || true)" ".fail_BUILDER is quota"
  rc=0
  BUILDER=agy:m bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" --use codex:x >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "missing override rc 4"
  [ ! -f work/t/.use_BUILDER ] || fail ".use_BUILDER should be absent after failed override"
  assert_eq "quota" "$(cat work/t/.fail_BUILDER 2>/dev/null || true)" ".fail_BUILDER still quota"
}

test_use_reason_kept_after_bad_override() {
  local rc=0
  BUILDER=agy:m FAKE_MODE_AGY=quota bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "initial quota rc 4"
  rc=0
  BUILDER=agy:m bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" --use codex:x >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "bad override rc 4"
  rc=0
  BUILDER=agy:m FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" --use claude:haiku >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "good override rc 0"
  assert_eq "claude:haiku quota" "$(cat work/t/.use_BUILDER 2>/dev/null || true)" ".use_BUILDER kept quota reason"
  rm -f "$FAKE_LOG/agy.args" "$FAKE_LOG/claude.args"
  rc=0
  COOLDOWN_MIN=0 BUILDER=agy:m FAKE_MODE_AGY=ok FAKE_MODE_CLAUDE=ok bash "$REPO_ROOT/team.sh" turn work/t BUILDER "do work" >/dev/null 2>&1 || rc=$?
  assert_eq "0" "$rc" "plain turn after cooldown rc 0"
  [ -f "$FAKE_LOG/agy.args" ] || fail "agy should run first after cooldown"
  [ ! -f "$FAKE_LOG/claude.args" ] || fail "claude should not run when agy succeeds"
}

test_engine_add_rejects_bad_name() {
  local bad out rc
  for bad in "" "a|b" "a b"; do
    rc=0
    out=$(bash "$REPO_ROOT/team.sh" engine add "$bad" "-p {prompt}" 2>&1) || rc=$?
    assert_eq "2" "$rc" "engine add [$bad] rc 2"
    assert_contains "$out" "usage: team.sh engine add" "engine add [$bad] usage"
  done
  [ ! -f "$AGENT_TEAM_HOME/engines.local.conf" ] || fail "engines.local.conf should not be written"
}

test_discuss_use_passthrough() {
  local rc=0
  REVIEWER=agy:m-rev JUDGE=copilot:auto BUILDER=copilot:auto FAKE_MODE_AGY=quota FAKE_MODE_COPILOT=ok bash "$REPO_ROOT/team.sh" discuss work/t 1 >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "discuss quota rc 4"
  rc=0
  REVIEWER=agy:m-rev JUDGE=copilot:auto BUILDER=copilot:auto FAKE_MODE_COPILOT=ok bash "$REPO_ROOT/team.sh" resume work/t 1 --use REVIEWER=codex:x >/dev/null 2>&1 || rc=$?
  assert_eq "4" "$rc" "resume missing --use rc 4"
  [ ! -f work/t/.use_REVIEWER ] || fail ".use_REVIEWER should not exist after failed override"
}

run_one() {
  local t=$1
  local tmpdir
  tmpdir=$(mktemp -d)
  local rc=0
  (
    export HOME="$tmpdir/home"
    export AGENT_TEAM_HOME="$tmpdir/team_home"
    export FAKE_LOG="$tmpdir/fake_log"
    export PATH="$BASE_PATH"
    mkdir -p "$HOME" "$FAKE_LOG" "$tmpdir/repo"
    cd "$tmpdir/repo"
    git init -q
    _test_fails=0
    "$t"
    [ "$_test_fails" -eq 0 ]
  ) || rc=$?
  rm -rf "$tmpdir"
  return "$rc"
}

if [ $# -ge 1 ]; then
  tests="$1"
else
  tests=$(declare -F | awk '$3 ~ /^test_/ {print $3}')
fi

total=0
passed=0
failed_names=""

for t in $tests; do
  total=$((total + 1))
  if run_one "$t"; then
    passed=$((passed + 1))
  else
    failed_names="$failed_names $t"
  fi
done

if [ "$passed" -eq "$total" ]; then
  echo "PASS $passed/$total"
  exit 0
else
  echo "FAIL:$failed_names ($passed/$total)"
  exit 1
fi
