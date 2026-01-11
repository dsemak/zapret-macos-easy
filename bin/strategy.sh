#!/bin/sh
#
# Strategy selection and application (tpws-only on macOS).
# Strategies are defined as JSON files in $STRATEGIES_DIR.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"

zme_list_strategies() {
  # Prints "id<TAB>name" lines.
  [ -d "$STRATEGIES_DIR" ] || return 0
  find "$STRATEGIES_DIR" -maxdepth 1 -type f -name '*.json' -print 2>/dev/null | sort | while IFS= read -r f; do
    local id
    id="$(basename "$f" .json)"
    local name
    name="$(python3 - "$f" <<'PY' 2>/dev/null || true
import json
import sys

p = sys.argv[1]
try:
    with open(p, "r", encoding="utf-8") as fh:
        obj = json.load(fh)
    v = obj.get("name") or ""
    print(v)
except Exception:
    pass
PY
)"
    [ -n "$name" ] || name="$id"
    printf "%s\t%s\n" "$id" "$name"
  done
}

zme_pick_strategy() {
  # Prints selected strategy id to stdout.
  # Use a subshell so traps are local and never clobber caller traps.
  (
    set -eu
    [ -d "$STRATEGIES_DIR" ] || die "strategies directory not found: $STRATEGIES_DIR"

    local map_file
    map_file="$(mktemp "${TMPDIR:-/tmp}/zme-strategies.XXXXXX")" || die "mktemp failed"
    # shellcheck disable=SC2064
    trap 'rm -f "${map_file:-}" 2>/dev/null || true' INT TERM EXIT
    zme_list_strategies | nl -w1 -s':' >"$map_file"

    zme_ui_echo ""
    zme_ui_echo "Choose strategy:"
    # Pretty print choices.
    while IFS= read -r line; do
      # line format: N:id<TAB>name
      local n id name
      n="$(printf "%s" "$line" | cut -d':' -f1)"
      id="$(printf "%s" "$line" | cut -d':' -f2 | cut -f1)"
      name="$(printf "%s" "$line" | cut -d':' -f2- | cut -f2-)"
      [ -n "$id" ] || continue
      if [ -n "$name" ]; then
        zme_ui_echo "  $n) $name ($id)"
      else
        zme_ui_echo "  $n) $id"
      fi
    done <"$map_file"

    zme_ui_printf "> "
    local choice=""
    zme_readline choice || choice=""
    [ -n "$choice" ] || die "no selection"

    local sel
    sel="$(grep -E "^${choice}:" "$map_file" | head -n 1 | cut -d':' -f2 | cut -f1)"
    [ -n "$sel" ] || die "invalid choice"
    printf "%s" "$sel"
  )
}

apply_strategy_from_file() {
  # $1 - strategy json file path
  require_root
  require_upstream
  require_cmd python3

  local list_general="$ZAPRET_IPSET_DIR/list-general.txt"
  local list_exclude="$ZAPRET_IPSET_DIR/list-exclude.txt"
  local list_google="$ZAPRET_IPSET_DIR/list-google.txt"
  local ipset_all="$ZAPRET_IPSET_DIR/ipset-all.txt"
  local ipset_exclude="$ZAPRET_IPSET_DIR/ipset-exclude.txt"

  for p in "$list_general" "$list_exclude" "$list_google" "$ipset_all" "$ipset_exclude"; do
    [ -f "$p" ] || die "missing required list file: $p"
  done

  local strat_file="$1"
  [ -f "$strat_file" ] || die "strategy file not found: $strat_file"

  backup_file "$ZAPRET_CONFIG"

  python3 - "$ZAPRET_CONFIG" "$strat_file" "$list_general" "$list_exclude" "$list_google" "$ipset_all" "$ipset_exclude" <<'PY'
import json
import re
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
strategy_path = Path(sys.argv[2])
list_general, list_exclude, list_google, ipset_all, ipset_exclude = sys.argv[3:8]

text = cfg_path.read_text(encoding="utf-8", errors="replace") if cfg_path.exists() else ""

def set_scalar(name: str, value: str) -> None:
    global text
    pat = re.compile(rf"^(?P<prefix>\s*{re.escape(name)}\s*=\s*).*$", re.M)
    if pat.search(text):
        text = pat.sub(rf"\g<prefix>{value}", text, count=1)
    else:
        text += ("\n" if text and not text.endswith("\n") else "") + f"{name}={value}\n"

def set_multiline(name: str, body: str) -> None:
    global text
    pat = re.compile(rf'^(?P<name>{re.escape(name)})="(?P<body>[\s\S]*?)"\n', re.M)
    repl = f'{name}="{body}"\n'
    if pat.search(text):
        text = pat.sub(repl, text, count=1)
    else:
        text += ("\n" if text and not text.endswith("\n") else "") + repl

obj = json.loads(strategy_path.read_text(encoding="utf-8"))

defaults = {
    "TPWS_ENABLE": "1",
    "TPWS_PORTS": '"80,443,2053,2083,2087,2096,8443"',
    "DISABLE_IPV6": "0",
    "MODE_FILTER": "none",
    "INIT_APPLY_FW": "1",
}

overrides = obj.get("set") or {}
if not isinstance(overrides, dict):
    raise SystemExit("strategy JSON: 'set' must be an object")

for k, v in {**defaults, **overrides}.items():
    if not isinstance(k, str) or not isinstance(v, str):
        raise SystemExit("strategy JSON: all 'set' keys/values must be strings")
    set_scalar(k, v)

subs = {
    "{{LIST_GENERAL}}": list_general,
    "{{LIST_EXCLUDE}}": list_exclude,
    "{{LIST_GOOGLE}}": list_google,
    "{{IPSET_ALL}}": ipset_all,
    "{{IPSET_EXCLUDE}}": ipset_exclude,
}

tpws_opt = obj.get("tpws_opt")
if tpws_opt is None:
    raise SystemExit("strategy JSON: missing 'tpws_opt'")

if isinstance(tpws_opt, str):
    lines = [ln for ln in tpws_opt.splitlines() if ln.strip()]
elif isinstance(tpws_opt, list) and all(isinstance(x, str) for x in tpws_opt):
    lines = [ln for ln in tpws_opt if ln.strip()]
else:
    raise SystemExit("strategy JSON: 'tpws_opt' must be a string or array of strings")

rendered = []
for ln in lines:
    for k, v in subs.items():
        ln = ln.replace(k, v)
    rendered.append(ln)

body = "\n".join(rendered) + ("\n" if rendered else "")
set_multiline("TPWS_OPT", body)

cfg_path.write_text(text, encoding="utf-8")
PY
}

apply_strategy_by_id() {
  # $1 - strategy id (file name without .json)
  local id="$1"
  local f="$STRATEGIES_DIR/$id.json"
  apply_strategy_from_file "$f"
  echo "Strategy applied: $id"
}


