#!/bin/sh
#
# PF (Packet Filter) configuration helpers for macOS.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"

ensure_pf_conf() {
  # Ensure /etc/pf.conf exists and includes zapret root anchors in correct section order.
  #
  # Strategy:
  # - If pf.conf is missing, create a minimal valid config that keeps com.apple anchors
  #   and also keeps amn/* anchors if they are present in currently loaded config.
  # - If pf.conf exists, ensure rdr-anchor "zapret" is present in translation section
  #   and anchor "zapret" is present in filtering section.
  require_root

  local have_amn=0
  if pfctl -s Anchors 2>/dev/null | grep -qE '(^|/)(amn)(/|\*)' ; then
    have_amn=1
  fi

  if [ ! -f "$PF_CONF" ]; then
    backup_file "$PF_CONF"
    {
      echo 'set limit table-entries 5000000'
      echo
      echo 'scrub-anchor "com.apple/*"'
      echo 'dummynet-anchor "com.apple/*"'
      echo
      echo '# translation (NAT/RDR) must go before filter anchors'
      echo 'nat-anchor "com.apple/*"'
      echo 'rdr-anchor "com.apple/*"'
      if [ "$have_amn" -eq 1 ]; then
        echo
        echo '# keep AmneziaVPN'
        echo 'nat-anchor "amn/*" all'
        echo 'rdr-anchor "amn/*" all'
      fi
      echo
      echo '# zapret'
      echo 'rdr-anchor "zapret"'
      echo
      echo '# filtering anchors'
      echo 'anchor "com.apple/*"'
      if [ "$have_amn" -eq 1 ]; then
        echo 'anchor "amn/*" all'
      fi
      echo 'anchor "zapret"'
      echo
      echo 'load anchor "com.apple" from "/etc/pf.anchors/com.apple"'
    } >"$PF_CONF"
  else
    # Patch existing pf.conf conservatively.
    # We do not attempt to be perfect for all custom configs; we only ensure zapret anchors exist.
    backup_file "$PF_CONF"

    python3 - "$PF_CONF" <<'PY'
import re
import sys
from pathlib import Path

pf = Path(sys.argv[1])
text = pf.read_text(encoding="utf-8", errors="replace")

def has_line(line: str) -> bool:
    return re.search(rf"(?m)^\s*{re.escape(line)}\s*$", text) is not None

need_rdr = not has_line('rdr-anchor "zapret"')
need_anchor = not has_line('anchor "zapret"')
if not need_rdr and not need_anchor:
    sys.exit(0)

lines = text.splitlines(True)

# Find insertion points:
# - translation section: insert rdr-anchor "zapret" after last rdr-anchor line, before first anchor line.
# - filter section: insert anchor "zapret" near other anchor lines (before load anchor com.apple, if present).

first_anchor_idx = None
last_rdr_idx = None
load_com_apple_idx = None

for i, ln in enumerate(lines):
    if first_anchor_idx is None and re.match(r'^\s*anchor\s+"', ln):
        first_anchor_idx = i
    if re.match(r'^\s*rdr-anchor\s+"', ln):
        last_rdr_idx = i
    if load_com_apple_idx is None and re.match(r'^\s*load\s+anchor\s+"com\.apple"\b', ln):
        load_com_apple_idx = i

if need_rdr:
    insert_at = (last_rdr_idx + 1) if last_rdr_idx is not None else 0
    if first_anchor_idx is not None:
        insert_at = min(insert_at, first_anchor_idx)
    lines.insert(insert_at, 'rdr-anchor "zapret"\n')

if need_anchor:
    insert_at = load_com_apple_idx if load_com_apple_idx is not None else len(lines)
    lines.insert(insert_at, 'anchor "zapret"\n')

pf.write_text("".join(lines), encoding="utf-8")
PY
  fi

  # Validate and load.
  pfctl -nf "$PF_CONF" >/dev/null
  pfctl -f "$PF_CONF" >/dev/null
  pfctl -e >/dev/null 2>&1 || true
}

set_quic_block() {
  # $1: 1 enable, 0 disable
  require_root
  mkdir -p "$CUSTOM_D_DIR"
  if [ "$1" = "1" ]; then
    cat >"$CUSTOM_QUIC_FILE" <<'SH'
#!/bin/sh
# Block QUIC/HTTP3 by dropping UDP/443 so clients fall back to TCP/443 (tpws can handle TCP).

zapret_custom_firewall_v4() {
  echo "block drop out quick inet proto udp to port 443"
  echo "block drop in  quick inet proto udp from port 443"
}

zapret_custom_firewall_v6() {
  echo "block drop out quick inet6 proto udp to port 443"
  echo "block drop in  quick inet6 proto udp from port 443"
}
SH
    chmod 0644 "$CUSTOM_QUIC_FILE"
    echo "QUIC block: enabled"
  else
    rm -f "$CUSTOM_QUIC_FILE"
    echo "QUIC block: disabled"
  fi
}


