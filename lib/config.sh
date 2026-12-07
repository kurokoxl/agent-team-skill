# Team configuration loading, old-key migration, and writing (Bash 3.2+).

# Capture environment overrides once when sourced so repeated cfg_load calls stay idempotent.
_CFG_HAS_ENV_BUILDER=0;      _CFG_ENV_BUILDER=""
_CFG_HAS_ENV_REVIEWER=0;     _CFG_ENV_REVIEWER=""
_CFG_HAS_ENV_JUDGE=0;        _CFG_ENV_JUDGE=""
_CFG_HAS_ENV_TURN_TIMEOUT=0; _CFG_ENV_TURN_TIMEOUT=""
_CFG_HAS_ENV_COOLDOWN_MIN=0; _CFG_ENV_COOLDOWN_MIN=""

[ -n "${BUILDER:-}" ]  && { _CFG_HAS_ENV_BUILDER=1;  _CFG_ENV_BUILDER="$BUILDER"; }
[ -n "${REVIEWER:-}" ] && { _CFG_HAS_ENV_REVIEWER=1; _CFG_ENV_REVIEWER="$REVIEWER"; }
[ -n "${JUDGE:-}" ]    && { _CFG_HAS_ENV_JUDGE=1;    _CFG_ENV_JUDGE="$JUDGE"; }
if [ -n "${TURN_TIMEOUT:-}" ]; then
  _CFG_HAS_ENV_TURN_TIMEOUT=1; _CFG_ENV_TURN_TIMEOUT="$TURN_TIMEOUT"
elif [ -n "${AGY_TIMEOUT:-}" ]; then
  _CFG_HAS_ENV_TURN_TIMEOUT=1; _CFG_ENV_TURN_TIMEOUT="$AGY_TIMEOUT"
fi
if [ -n "${COOLDOWN_MIN:-}" ]; then
  _CFG_HAS_ENV_COOLDOWN_MIN=1; _CFG_ENV_COOLDOWN_MIN="$COOLDOWN_MIN"
elif [ -n "${AGY_COOLDOWN_MIN:-}" ]; then
  _CFG_HAS_ENV_COOLDOWN_MIN=1; _CFG_ENV_COOLDOWN_MIN="$AGY_COOLDOWN_MIN"
fi

_cfg_pc_file() {
  printf '%s/pc.config' "${AGENT_TEAM_HOME:-$HOME/.agents/team}"
}

_cfg_project_file() {
  local root="${REPO:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
  printf '%s/.agents/team/team.config' "$root"
}

split_em() {
  case "$1" in
    *:*)
      EM_ENGINE=${1%%:*}
      EM_MODEL=${1#*:}
      ;;
    *)
      EM_ENGINE=$1
      EM_MODEL=""
      ;;
  esac
}

# Source one config file in a clean subshell after stripping CR, printing KEY=VALUE lines.
_cfg_read_file() {
  local file=$1
  [ -f "$file" ] || return 0
  (
    unset BUILDER REVIEWER JUDGE BUILDER_MODEL REVIEWER_MODEL JUDGE_MODEL TURN_TIMEOUT COOLDOWN_MIN AGY_TIMEOUT AGY_COOLDOWN_MIN
    local tmp
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    tr -d '\r' < "$file" > "$tmp"
    . "$tmp"
    [ -z "${BUILDER:-}" ]      && [ -n "${BUILDER_MODEL:-}" ]   && BUILDER="agy:$BUILDER_MODEL"
    [ -z "${REVIEWER:-}" ]     && [ -n "${REVIEWER_MODEL:-}" ]  && REVIEWER="agy:$REVIEWER_MODEL"
    [ -z "${JUDGE:-}" ]        && [ -n "${JUDGE_MODEL:-}" ]     && JUDGE="agy:$JUDGE_MODEL"
    [ -z "${TURN_TIMEOUT:-}" ] && [ -n "${AGY_TIMEOUT:-}" ]     && TURN_TIMEOUT="$AGY_TIMEOUT"
    [ -z "${COOLDOWN_MIN:-}" ] && [ -n "${AGY_COOLDOWN_MIN:-}" ] && COOLDOWN_MIN="$AGY_COOLDOWN_MIN"
    [ -n "${BUILDER:-}" ]      && printf 'BUILDER=%s\n' "$BUILDER"
    [ -n "${REVIEWER:-}" ]     && printf 'REVIEWER=%s\n' "$REVIEWER"
    [ -n "${JUDGE:-}" ]        && printf 'JUDGE=%s\n' "$JUDGE"
    [ -n "${TURN_TIMEOUT:-}" ] && printf 'TURN_TIMEOUT=%s\n' "$TURN_TIMEOUT"
    [ -n "${COOLDOWN_MIN:-}" ] && printf 'COOLDOWN_MIN=%s\n' "$COOLDOWN_MIN"
    return 0
  )
}

_cfg_apply_file() {
  local file=$1 src=$2 line k v
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    k=${line%%=*}
    v=${line#*=}
    case "$k" in
      BUILDER)      BUILDER=$v;      SRC_BUILDER=$src ;;
      REVIEWER)     REVIEWER=$v;     SRC_REVIEWER=$src ;;
      JUDGE)        JUDGE=$v;        SRC_JUDGE=$src ;;
      TURN_TIMEOUT) TURN_TIMEOUT=$v ;;
      COOLDOWN_MIN) COOLDOWN_MIN=$v ;;
    esac
  done <<EOF
$(_cfg_read_file "$file")
EOF
}

cfg_load() {
  BUILDER="agy:gemini-4-hydrogen-high"
  REVIEWER="agy:gemini-4-neon-medium"
  JUDGE="agy:claude-sonnet-5-5-medium"
  TURN_TIMEOUT="45m"
  COOLDOWN_MIN="360"
  SRC_BUILDER="default"
  SRC_REVIEWER="default"
  SRC_JUDGE="default"

  _cfg_apply_file "$(_cfg_pc_file)" "pc"
  _cfg_apply_file "$(_cfg_project_file)" "project"

  [ "$_CFG_HAS_ENV_BUILDER" -eq 1 ]      && { BUILDER="$_CFG_ENV_BUILDER";           SRC_BUILDER="env"; }
  [ "$_CFG_HAS_ENV_REVIEWER" -eq 1 ]     && { REVIEWER="$_CFG_ENV_REVIEWER";         SRC_REVIEWER="env"; }
  [ "$_CFG_HAS_ENV_JUDGE" -eq 1 ]        && { JUDGE="$_CFG_ENV_JUDGE";               SRC_JUDGE="env"; }
  [ "$_CFG_HAS_ENV_TURN_TIMEOUT" -eq 1 ] && TURN_TIMEOUT="$_CFG_ENV_TURN_TIMEOUT"
  [ "$_CFG_HAS_ENV_COOLDOWN_MIN" -eq 1 ] && COOLDOWN_MIN="$_CFG_ENV_COOLDOWN_MIN"
  return 0
}

_cfg_file_has_role() {
  local file=$1 line k
  [ -f "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    k=${line%%=*}
    case "$k" in
      BUILDER|REVIEWER|JUDGE) return 0 ;;
    esac
  done <<EOF
$(_cfg_read_file "$file")
EOF
  return 1
}

cfg_has_team() {
  _cfg_file_has_role "$(_cfg_pc_file)" && return 0
  _cfg_file_has_role "$(_cfg_project_file)" && return 0
  return 1
}

_cfg_mutate_file() {
  local mode=$1 file=$2
  shift 2
  local specs="" arg tmp
  for arg in "$@"; do
    if [ -z "$specs" ]; then
      specs="$arg"
    else
      specs="$specs"$'\n'"$arg"
    fi
  done

  mkdir -p "$(dirname "$file")"
  tmp=$(mktemp)

  _CFG_SPECS="$specs" _CFG_MODE="$mode" awk '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s)
      sub(/[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s) {
      if (length(s) >= 2) {
        if ((substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") ||
            (substr(s, 1, 1) == "'"'"'" && substr(s, length(s), 1) == "'"'"'")) {
          return substr(s, 2, length(s) - 2)
        }
      }
      return s
    }
    BEGIN {
      mode = ENVIRON["_CFG_MODE"]
      raw = ENVIRON["_CFG_SPECS"]
      n_raw = split(raw, arr, "\n")
      n_order = 0
      for (i = 1; i <= n_raw; i++) {
        if (arr[i] == "") continue
        if (mode == "write") {
          eq = index(arr[i], "=")
          if (eq > 0) {
            k = substr(arr[i], 1, eq - 1)
            v = substr(arr[i], eq + 1)
            new_val[k] = v
            has_new[k] = 1
            if (!(k in seen_order)) {
              seen_order[k] = 1
              order[++n_order] = k
            }
          }
        } else if (mode == "remove") {
          rm_key[arr[i]] = 1
        }
      }
    }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ {
      print $0
      next
    }
    {
      n_seg = split($0, segs, ";")
      out_line = ""
      for (i = 1; i <= n_seg; i++) {
        seg = trim(segs[i])
        if (seg == "") continue
        eq = index(seg, "=")
        if (eq == 0) {
          out_line = (out_line == "" ? seg : out_line "; " seg)
          continue
        }
        k = trim(substr(seg, 1, eq - 1))
        v = trim(substr(seg, eq + 1))

        if (mode == "remove") {
          if (k in rm_key) continue
          out_line = (out_line == "" ? seg : out_line "; " seg)
          continue
        }

        if (k ~ /_FALLBACK$/) {
          continue
        }
        if (k ~ /^(BUILDER|REVIEWER|JUDGE)_MODEL$/) {
          role = substr(k, 1, length(k) - 6)
          if (role in has_new) {
            if (!(role in emitted)) {
              item = role "=" new_val[role]
              emitted[role] = 1
              out_line = (out_line == "" ? item : out_line "; " item)
            }
          } else if (!(role in emitted)) {
            item = role "=agy:" unquote(v)
            emitted[role] = 1
            out_line = (out_line == "" ? item : out_line "; " item)
          }
          continue
        }
        if (k in has_new) {
          if (!(k in emitted)) {
            item = k "=" new_val[k]
            emitted[k] = 1
            out_line = (out_line == "" ? item : out_line "; " item)
          }
          continue
        }
        if (k == "BUILDER" || k == "REVIEWER" || k == "JUDGE") {
          emitted[k] = 1
        }
        out_line = (out_line == "" ? seg : out_line "; " seg)
      }
      if (out_line != "") {
        print out_line
      }
    }
    END {
      if (mode == "write") {
        for (i = 1; i <= n_order; i++) {
          k = order[i]
          if (!(k in emitted)) {
            print k "=" new_val[k]
          }
        }
      }
    }
  ' < <(if [ -f "$file" ]; then tr -d '\r' < "$file"; fi) > "$tmp"

  mv "$tmp" "$file"
}

cfg_write() {
  local file=$1
  shift
  _cfg_mutate_file "write" "$file" "$@"
}

cfg_remove() {
  local file=$1
  shift
  [ -f "$file" ] || return 0
  _cfg_mutate_file "remove" "$file" "$@"
}
