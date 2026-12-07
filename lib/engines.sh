# Engine lookup, model discovery, and turn execution (Bash 3.2+).

_ENG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
_ENG_CONF="$_ENG_DIR/engines.conf"

_eng_local_conf() {
  printf '%s/engines.local.conf' "${AGENT_TEAM_HOME:-$HOME/.agents/team}"
}

_eng_abspath() {
  local p=$1 dir base
  dir=$(dirname "$p")
  base=$(basename "$p")
  if dir=$(cd "$dir" 2>/dev/null && pwd); then
    printf '%s/%s\n' "$dir" "$base"
  else
    printf '%s\n' "$p"
  fi
}

# Quote-aware space/tab splitter into global _ENG_TOKENS array.
_eng_tokenize() {
  local s=$1
  local len=${#s}
  local i=0 ch quote="" cur="" in_tok=0
  _ENG_TOKENS=()
  while [ "$i" -lt "$len" ]; do
    ch="${s:$i:1}"
    if [ -n "$quote" ]; then
      if [ "$ch" = "$quote" ]; then
        quote=""
      else
        cur="$cur$ch"
      fi
    else
      case "$ch" in
        "'"|'"')
          quote="$ch"
          in_tok=1
          ;;
        " "|$'\t')
          if [ "$in_tok" -eq 1 ]; then
            _ENG_TOKENS[${#_ENG_TOKENS[@]}]="$cur"
            cur=""
            in_tok=0
          fi
          ;;
        *)
          cur="$cur$ch"
          in_tok=1
          ;;
      esac
    fi
    i=$((i + 1))
  done
  if [ "$in_tok" -eq 1 ]; then
    _ENG_TOKENS[${#_ENG_TOKENS[@]}]="$cur"
  fi
}

_eng_find_in_file() {
  local file=$1 name=$2
  [ -f "$file" ] || return 1
  tr -d '\r' < "$file" | awk -F'|' -v n="$name" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    $1 == n { found = $0 }
    END { if (found != "") { print found; exit 0 } exit 1 }
  '
}

eng_line() {
  local name=$1
  local local_conf
  local_conf=$(_eng_local_conf)
  _eng_find_in_file "$local_conf" "$name" && return 0
  _eng_find_in_file "$_ENG_CONF" "$name"
}

eng_names() {
  local local_conf files=()
  local_conf=$(_eng_local_conf)
  [ -f "$_ENG_CONF" ] && files[${#files[@]}]="$_ENG_CONF"
  [ -f "$local_conf" ] && files[${#files[@]}]="$local_conf"
  [ "${#files[@]}" -gt 0 ] || return 0
  tr -d '\r' < <(cat "${files[@]}") | awk -F'|' '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    $1 != "" && !seen[$1]++ { print $1 }
  '
}

_eng_check_path_token() {
  local tok=$1
  case "$tok" in
    "~") tok="$HOME" ;;
    "~/"*) tok="$HOME/${tok#'~/'}" ;;
  esac
  if [ "${tok#*/}" = "$tok" ]; then
    local found
    found=$(type -P "$tok" 2>/dev/null || true)
    if [ -n "$found" ] && [ -f "$found" ] && [ -x "$found" ]; then
      _eng_abspath "$found"
      return 0
    fi
    return 1
  fi
  case "$tok" in
    *\**|*\?*|*\[*)
      local old_ifs="$IFS" m matches=""
      IFS=$'\n'
      for m in $tok; do
        if [ -f "$m" ] && [ -x "$m" ]; then
          if [ -z "$matches" ]; then
            matches="$m"
          else
            matches="$matches"$'\n'"$m"
          fi
        fi
      done
      IFS="$old_ifs"
      if [ -n "$matches" ]; then
        m=$(printf '%s\n' "$matches" | sort -V | tail -n 1)
        _eng_abspath "$m"
        return 0
      fi
      ;;
    *)
      if [ -f "$tok" ] && [ -x "$tok" ]; then
        _eng_abspath "$tok"
        return 0
      fi
      ;;
  esac
  return 1
}

eng_bin() {
  local name=$1 line rest bins found tok
  line=$(eng_line "$name") || return 1
  rest=${line#*|}
  bins=${rest%%|*}

  found=$(type -P "$name" 2>/dev/null || true)
  if [ -n "$found" ] && [ -f "$found" ] && [ -x "$found" ]; then
    _eng_abspath "$found"
    return 0
  fi

  _eng_tokenize "$bins"
  if [ "${#_ENG_TOKENS[@]}" -gt 0 ]; then
    for tok in "${_ENG_TOKENS[@]}"; do
      if _eng_check_path_token "$tok"; then
        return 0
      fi
    done
  fi

  # Fallback if an unquoted single path with spaces was put in bins
  case "$bins" in
    *" "*|*"	"*)
      case "$bins" in
        *'"'*|*"'"*) ;;
        *)
          if _eng_check_path_token "$bins"; then
            return 0
          fi
          ;;
      esac
      ;;
  esac
  return 1
}

eng_models() {
  local name=$1 line rest models bin spec tok
  line=$(eng_line "$name") || return 1
  rest=${line#*|}; rest=${rest#*|}; rest=${rest#*|}
  models=${rest%%|*}

  case "$models" in
    none|"")
      return 3
      ;;
    list:*)
      spec=${models#list:}
      _eng_tokenize "$spec"
      if [ "${#_ENG_TOKENS[@]}" -gt 0 ]; then
        for tok in "${_ENG_TOKENS[@]}"; do
          printf '%s\n' "$tok"
        done
      fi
      return 0
      ;;
    cmd:*)
      bin=$(eng_bin "$name") || return 1
      spec=${models#cmd:}
      _eng_tokenize "$spec"
      local cmd=("$bin")
      if [ "${#_ENG_TOKENS[@]}" -gt 0 ]; then
        for tok in "${_ENG_TOKENS[@]}"; do
          cmd[${#cmd[@]}]="$tok"
        done
      fi
      # Formats: "id<TAB>label" (agy), "id  label", or bullet lists "  * id (default)" / "  - id" (grok).
      "${cmd[@]}" 2>/dev/null | tr -d '\r' | awk '
        /^[[:space:]]*[*-][[:space:]]+[A-Za-z0-9]/ { sub(/^[[:space:]]*[*-][[:space:]]+/, ""); split($0, a, /[[:space:]]+/); if (a[1] ~ /^[A-Za-z0-9][A-Za-z0-9._\/:-]*$/) print a[1]; next }
        { n = split($0, a, /\t|  +/); if (n >= 2 && a[1] ~ /^[A-Za-z0-9][A-Za-z0-9._\/:-]*$/) print a[1] }
      '
      return 0
      ;;
    *)
      return 3
      ;;
  esac
}

eng_run() {
  local name=$1 model=$2 prompt=$3 timeout_val=${4:-}
  local line rest run_tpl bin
  line=$(eng_line "$name") || return 1
  bin=$(eng_bin "$name") || return 1
  rest=${line#*|}; rest=${rest#*|}
  run_tpl=${rest%%|*}

  _eng_tokenize "$run_tpl"
  local cmd=("$bin")
  local has_timeout=0 use_stdin=0 tok
  if [ "${#_ENG_TOKENS[@]}" -gt 0 ]; then
    for tok in "${_ENG_TOKENS[@]}"; do
      case "$tok" in
        "{model}")
          cmd[${#cmd[@]}]="$model"
          ;;
        "{prompt}")
          cmd[${#cmd[@]}]="$prompt"
          ;;
        "{timeout}")
          cmd[${#cmd[@]}]="$timeout_val"
          has_timeout=1
          ;;
        "<stdin")
          use_stdin=1
          ;;
        *)
          cmd[${#cmd[@]}]="$tok"
          ;;
      esac
    done
  fi

  # Only GNU/coreutils timeout (Windows also has an unrelated timeout.exe).
  if [ "$has_timeout" -eq 0 ] && [ -n "$timeout_val" ] && timeout --version >/dev/null 2>&1; then
    cmd=(timeout "$timeout_val" "${cmd[@]}")
  fi

  if [ "$use_stdin" -eq 1 ]; then
    printf '%s' "$prompt" | "${cmd[@]}" 2>&1
  else
    "${cmd[@]}" 2>&1
  fi
}
