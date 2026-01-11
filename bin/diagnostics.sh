#!/bin/sh
#
# Diagnostics similar in spirit to Flowseal "Run Diagnostics".
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/discord.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/pf.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"

zme_diag_print_kv() {
  # $1 key, $2 value
  printf "  - %-24s %s\n" "$1:" "$2"
}

zme_run_diagnostics() {
  require_macos
  require_root

  echo
  echo "Diagnostics"
  echo

  local issues=0

  # Basic commands.
  for c in python3 pfctl curl; do
    if have_cmd "$c"; then
      zme_diag_print_kv "$c" "OK"
    else
      zme_diag_print_kv "$c" "MISSING"
      issues=$((issues + 1))
    fi
  done

  # Upstream presence.
  if [ -d "$ZAPRET_BASE" ]; then
    zme_diag_print_kv "upstream dir" "$ZAPRET_BASE"
  else
    zme_diag_print_kv "upstream dir" "MISSING ($ZAPRET_BASE)"
    issues=$((issues + 1))
  fi

  if [ -x "$ZAPRET_INIT" ]; then
    zme_diag_print_kv "init script" "OK ($ZAPRET_INIT)"
  else
    zme_diag_print_kv "init script" "MISSING ($ZAPRET_INIT)"
    issues=$((issues + 1))
  fi

  if [ -f "$ZAPRET_CONFIG" ]; then
    zme_diag_print_kv "config" "OK ($ZAPRET_CONFIG)"
  else
    zme_diag_print_kv "config" "MISSING ($ZAPRET_CONFIG)"
    issues=$((issues + 1))
  fi

  if [ -x "$TPWS_BIN" ]; then
    zme_diag_print_kv "tpws" "OK ($TPWS_BIN)"
  else
    zme_diag_print_kv "tpws" "MISSING ($TPWS_BIN)"
    issues=$((issues + 1))
  fi

  # Lists expected by built-in strategies.
  local f
  for f in list-general.txt list-exclude.txt list-google.txt ipset-all.txt ipset-exclude.txt; do
    if [ -f "$ZAPRET_IPSET_DIR/$f" ]; then
      zme_diag_print_kv "list/$f" "OK"
    else
      zme_diag_print_kv "list/$f" "MISSING"
      issues=$((issues + 1))
    fi
  done

  # PF status.
  local pf_enabled="unknown"
  pf_enabled="$(pfctl -s info 2>/dev/null | awk -F': ' '/Status:/ {print $2}' | head -n 1 || true)"
  [ -n "$pf_enabled" ] || pf_enabled="unknown"
  zme_diag_print_kv "pf status" "$pf_enabled"

  if [ -f "$PF_CONF" ]; then
    zme_diag_print_kv "pf.conf" "OK ($PF_CONF)"
    if ! grep -qE '^\s*rdr-anchor\s+"zapret"\s*$' "$PF_CONF"; then
      zme_diag_print_kv "pf zapret rdr-anchor" "MISSING in pf.conf"
      issues=$((issues + 1))
    fi
    if ! grep -qE '^\s*anchor\s+"zapret"\s*$' "$PF_CONF"; then
      zme_diag_print_kv "pf zapret anchor" "MISSING in pf.conf"
      issues=$((issues + 1))
    fi
  else
    zme_diag_print_kv "pf.conf" "MISSING ($PF_CONF)"
    issues=$((issues + 1))
  fi

  # Running processes.
  if pgrep -f "$ZAPRET_BASE/tpws/tpws" >/dev/null 2>&1; then
    zme_diag_print_kv "tpws process" "RUNNING"
  else
    zme_diag_print_kv "tpws process" "NOT RUNNING"
  fi

  if [ -f "$CUSTOM_QUIC_FILE" ]; then
    zme_diag_print_kv "quic block" "ENABLED ($CUSTOM_QUIC_FILE)"
  else
    zme_diag_print_kv "quic block" "DISABLED"
  fi

  echo
  if [ "$issues" -eq 0 ]; then
    echo "Result: OK"
  else
    echo "Result: FOUND ISSUES ($issues)"
  fi

  echo
  if prompt_yes_no "Clear Discord cache now?" "n"; then
    zme_discord_kill || true
    zme_discord_clear_cache || true
    echo "Discord cache cleanup: done (best effort)"
  fi

  [ "$issues" -eq 0 ]
}


