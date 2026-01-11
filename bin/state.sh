#!/bin/sh
#
# Persistent settings storage for zapret-macos-easy (simple key=value file).
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"

zme_state_dir() {
  # Prefer /var/db on macOS for root-owned state.
  echo "${ZME_STATE_DIR:-/var/db/zapret-macos-easy}"
}

zme_state_file() {
  echo "${ZME_STATE_FILE:-$(zme_state_dir)/settings.conf}"
}

zme_state_ensure() {
  require_root
  local d f
  d="$(zme_state_dir)"
  f="$(zme_state_file)"
  mkdir -p "$d"
  if [ ! -f "$f" ]; then
    : >"$f"
    chmod 0600 "$f" 2>/dev/null || true
  fi
}

zme_state_get() {
  # $1 - key, $2 - default
  local key="$1"
  local def="${2:-}"
  local f
  f="$(zme_state_file)"
  if [ ! -f "$f" ]; then
    printf "%s" "$def"
    return 0
  fi
  python3 - "$f" "$key" "$def" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
key = sys.argv[2]
default = sys.argv[3]

try:
    text = path.read_text(encoding="utf-8", errors="replace")
except FileNotFoundError:
    print(default, end="")
    raise SystemExit(0)

val = None
for ln in text.splitlines():
    s = ln.strip()
    if not s or s.startswith("#"):
        continue
    if "=" not in s:
        continue
    k, v = s.split("=", 1)
    if k.strip() == key:
        val = v.strip()
        break

print(default if val is None else val, end="")
PY
}

zme_state_set() {
  # $1 - key, $2 - value
  require_root
  require_cmd python3
  zme_state_ensure

  local key="$1"
  local value="$2"
  local f
  f="$(zme_state_file)"

  python3 - "$f" "$key" "$value" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
key = sys.argv[2]
value = sys.argv[3]

lines = []
try:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines(True)
except FileNotFoundError:
    lines = []

out = []
found = False
for ln in lines:
    raw = ln.rstrip("\n")
    s = raw.strip()
    if not s or s.startswith("#") or "=" not in s:
        out.append(ln)
        continue
    k, _v = s.split("=", 1)
    if k.strip() == key and not found:
        out.append(f"{key}={value}\n")
        found = True
    else:
        out.append(ln)

if not found:
    if out and not out[-1].endswith("\n"):
        out[-1] = out[-1] + "\n"
    out.append(f"{key}={value}\n")

path.parent.mkdir(parents=True, exist_ok=True)
path.write_text("".join(out), encoding="utf-8")
PY
}

