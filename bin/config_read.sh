#!/bin/sh
#
# Safe config reader for upstream zapret config file.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"

zme_cfg_get_scalar() {
  # $1 - config path, $2 - key, $3 - default
  local cfg="$1"
  local key="$2"
  local def="${3:-}"

  [ -n "$cfg" ] || { printf "%s" "$def"; return 0; }
  [ -n "$key" ] || { printf "%s" "$def"; return 0; }

  if [ ! -f "$cfg" ]; then
    printf "%s" "$def"
    return 0
  fi

  require_cmd python3
  python3 - "$cfg" "$key" "$def" <<'PY'
import re
import sys
from pathlib import Path

cfg = Path(sys.argv[1])
key = sys.argv[2]
default = sys.argv[3]

try:
    text = cfg.read_text(encoding="utf-8", errors="replace")
except FileNotFoundError:
    print(default, end="")
    raise SystemExit(0)

pat = re.compile(rf"(?m)^\s*{re.escape(key)}\s*=\s*(?P<val>.*)\s*$")
m = pat.search(text)
if not m:
    print(default, end="")
    raise SystemExit(0)

val = m.group("val").strip()
# Strip simple quotes if present.
if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
    val = val[1:-1]

print(val, end="")
PY
}