#!/bin/sh
#
# Start/stop/restart/status wrappers around upstream init script.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"

zapret_restart() { require_upstream; require_tpws; "$ZAPRET_INIT" restart; }
zapret_stop() { require_upstream; "$ZAPRET_INIT" stop; }
zapret_start() { require_upstream; require_tpws; "$ZAPRET_INIT" start; }
zapret_start_fw() { require_upstream; "$ZAPRET_INIT" start-fw; }
zapret_stop_fw() { require_upstream; "$ZAPRET_INIT" stop-fw; }
zapret_restart_fw() { require_upstream; "$ZAPRET_INIT" restart-fw; }
zapret_reload_fw_tables() { require_upstream; "$ZAPRET_INIT" reload-fw-tables; }

print_status() {
  echo
  echo "PF status:"
  pfctl -s info 2>/dev/null | sed -n '1,6p' || true
  echo
  echo "Upstream:"
  if [ -d "$ZAPRET_BASE" ]; then
    echo "  installed at: $ZAPRET_BASE"
    if [ -x "$TPWS_BIN" ]; then
      echo "  tpws: OK ($TPWS_BIN)"
    else
      echo "  tpws: MISSING ($TPWS_BIN)"
    fi
  else
    echo "  not installed"
  fi
  echo
  echo "tpws process:"
  pgrep -fl "$ZAPRET_BASE/tpws/tpws" 2>/dev/null || true
  echo
}


