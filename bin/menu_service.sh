#!/bin/sh
#
# Service-like interactive menu.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/auto.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/diagnostics.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/discord.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/config_read.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/hosts.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/launchd.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/lists.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/menu_advanced.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/pf.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/state.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/strategy.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/tests.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/update.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/zapretctl.sh"

zme_service_auto_update_status() {
  local v
  v="$(zme_state_get auto_update_check 1)"
  case "$v" in
    1|y|Y|yes|YES|true|TRUE|on|ON) echo "ON" ;;
    *) echo "OFF" ;;
  esac
}

zme_service_auto_update_toggle() {
  require_root
  local cur
  cur="$(zme_service_auto_update_status)"
  if [ "$cur" = "ON" ]; then
    zme_state_set auto_update_check 0
    echo "Auto-Update Check: OFF"
  else
    zme_state_set auto_update_check 1
    echo "Auto-Update Check: ON"
  fi
}

zme_service_game_filter_status() {
  # Status, mapped to real behavior on macOS:
  # enabled  -> zapret firewall rules are applied (PF anchor has rules)
  # disabled -> zapret firewall rules are not applied
  #
  # NOTE: best-effort detection via pfctl.
  if pfctl -a zapret -s rules 2>/dev/null | awk 'NF{found=1} END{exit(found?0:1)}'; then
    echo "enabled"
  else
    echo "disabled"
  fi
}

zme_service_game_filter_toggle() {
  require_root
  require_macos
  require_upstream

  local cur
  cur="$(zme_service_game_filter_status)"

  if [ "$cur" = "enabled" ]; then
    # Disable filtering without stopping daemons.
    zapret_stop_fw || true
    zme_state_set game_filter disabled
  else
    # Enable filtering and ensure daemons are running.
    ensure_pf_conf
    zapret_start || true
    zme_state_set game_filter enabled
  fi

  echo "Game Filter: $(zme_service_game_filter_status)"
}

zme_service_auto_update_check_if_enabled() {
  local cur
  cur="$(zme_service_auto_update_status)"
  [ "$cur" = "ON" ] || return 0
  # Best-effort; do not fail the menu if git/network is missing.
  if have_cmd git; then
    zme_check_for_updates || true
  fi
}

zme_service_ipset_filter_status() {
  # Status for list-based filtering.
  #
  # upstream supports MODE_FILTER=none|ipset|hostlist|autohostlist.
  #
  # We map:
  # - none   -> MODE_FILTER=none
  # - loaded -> MODE_FILTER=ipset
  # - any    -> MODE_FILTER=ipset + ipset list files temporarily hidden (so PF uses "to any")
  #
  # This wrapper controls "any" via a marker file and reversible backups.
  local any_marker
  any_marker="$(zme_state_dir)/ipset-any.enabled"
  if [ -f "$any_marker" ]; then
    echo "any"
    return 0
  fi

  if [ ! -f "$ZAPRET_CONFIG" ]; then
    echo "none"
    return 0
  fi
  local mode
  mode="$(zme_cfg_get_scalar "$ZAPRET_CONFIG" MODE_FILTER "none")"
  case "$mode" in
    ""|none) echo "none" ;;
    ipset) echo "loaded" ;;
    *) echo "loaded" ;;
  esac
}

zme_service_set_mode_filter() {
  # $1 - new MODE_FILTER value
  require_root
  require_upstream
  require_cmd python3
  local v="$1"
  backup_file "$ZAPRET_CONFIG"

  python3 - "$ZAPRET_CONFIG" "$v" <<'PY'
import re
import sys
from pathlib import Path

cfg = Path(sys.argv[1])
val = sys.argv[2]

text = cfg.read_text(encoding="utf-8", errors="replace") if cfg.exists() else ""
pat = re.compile(r"(?m)^(?P<prefix>\s*MODE_FILTER\s*=\s*).*$")
if pat.search(text):
    text = pat.sub(rf"\g<prefix>{val}", text, count=1)
else:
    text += ("\n" if text and not text.endswith("\n") else "") + f"MODE_FILTER={val}\n"
cfg.write_text(text, encoding="utf-8")
PY
}

zme_service_ipset_any_files() {
  # Prints list of ipset files that control PF tables for MODE_FILTER=ipset on macOS.
  # These are upstream zapret ip list outputs.
  local d="$ZAPRET_IPSET_DIR"
  printf "%s\n" \
    "$d/zapret-ip.txt" \
    "$d/zapret-ip.txt.gz" \
    "$d/zapret-ip6.txt" \
    "$d/zapret-ip6.txt.gz" \
    "$d/zapret-ip-user.txt" \
    "$d/zapret-ip-user.txt.gz" \
    "$d/zapret-ip-user6.txt" \
    "$d/zapret-ip-user6.txt.gz"
}

zme_service_ipset_any_enable() {
  # Enable IPSet Filter=any by hiding list files, so upstream PF falls back to "to any".
  require_root
  require_macos
  require_upstream

  local st
  st="$(zme_state_dir)"
  mkdir -p "$st/ipset-any-backup"

  local marker="$st/ipset-any.enabled"
  if [ -f "$marker" ]; then
    return 0
  fi

  zme_service_ipset_any_files | while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$f" ] || continue
    local base
    base="$(basename "$f")"
    # Preserve the exact file name in the backup directory.
    mv "$f" "$st/ipset-any-backup/$base"
  done

  : >"$marker"
}

zme_service_ipset_any_disable() {
  # Disable IPSet Filter=any by restoring hidden list files.
  require_root
  require_macos
  require_upstream

  local st
  st="$(zme_state_dir)"
  local marker="$st/ipset-any.enabled"
  local bdir="$st/ipset-any-backup"

  [ -f "$marker" ] || return 0

  if [ -d "$bdir" ]; then
    find "$bdir" -maxdepth 1 -type f -print 2>/dev/null | while IFS= read -r f; do
      local base
      base="$(basename "$f")"
      mv "$f" "$ZAPRET_IPSET_DIR/$base"
    done
  fi

  rm -f "$marker" 2>/dev/null || true
}

zme_service_ipset_filter_cycle() {
  # Cycle none -> loaded -> any -> none.
  require_root
  require_macos
  require_upstream

  local cur
  cur="$(zme_service_ipset_filter_status)"
  case "$cur" in
    none)
      zme_service_ipset_any_disable
      zme_service_set_mode_filter "ipset"
      ;;
    loaded)
      zme_service_set_mode_filter "ipset"
      zme_service_ipset_any_enable
      ;;
    any|*)
      zme_service_ipset_any_disable
      zme_service_set_mode_filter "none"
      ;;
  esac

  # Apply immediately (firewall rules depend on MODE_FILTER and ipset files presence).
  zapret_restart_fw || true
  echo "IPSet Filter: $(zme_service_ipset_filter_status)"
}

zme_service_status_lines() {
  local pf_enabled
  pf_enabled="$(pfctl -s info 2>/dev/null | awk -F': ' '/Status:/ {print $2}' | head -n 1 || true)"
  [ -n "$pf_enabled" ] || pf_enabled="unknown"

  local upstream="missing"
  [ -d "$ZAPRET_BASE" ] && upstream="installed"

  local tpws="missing"
  [ -x "$TPWS_BIN" ] && tpws="ok"

  local quic="off"
  [ -f "$CUSTOM_QUIC_FILE" ] && quic="on"

  local ipset_filter
  ipset_filter="$(zme_service_ipset_filter_status)"

  echo "Status:"
  printf "  - %-18s %s\n" "PF:" "$pf_enabled"
  printf "  - %-18s %s\n" "Upstream:" "$upstream ($ZAPRET_BASE)"
  printf "  - %-18s %s\n" "tpws:" "$tpws ($TPWS_BIN)"
  printf "  - %-18s %s\n" "QUIC block:" "$quic"
  printf "  - %-18s %s\n" "Game Filter:" "$(zme_service_game_filter_status)"
  printf "  - %-18s %s\n" "IPSet Filter:" "$ipset_filter"
  printf "  - %-18s %s\n" "Auto-Update Check:" "$(zme_service_auto_update_status)"
}

zme_service_menu() {
  echo
  echo "zapret-macos-easy"
  echo
  zme_service_status_lines
  echo
  echo "1) Install Service"
  echo "2) Remove Services"
  echo "3) Game Filter"
  echo "4) IPSet Filter"
  echo "5) Auto-Update Check"
  echo "6) Update IPSet List"
  echo "7) Update Hosts File"
  echo "8) Check for Updates"
  echo "9) Run Diagnostics"
  echo "10) Run Tests"
  echo "0) Exit"
  printf "> "
}

zme_service_choose_and_install_lists() {
  require_root
  require_macos
  require_upstream
  local profile
  profile="$(zme_pick_list_profile)"
  install_lists_from_profile "$profile"

  # Applying an update should take effect immediately.
  ensure_pf_conf
  zapret_restart_fw || true
}

zme_service_choose_and_apply_strategy() {
  require_root
  require_macos
  require_upstream
  require_cmd python3
  local sid
  sid="$(zme_pick_strategy)"
  apply_strategy_by_id "$sid"
}

zme_service_ensure_pf_and_start_fw() {
  require_root
  require_macos
  require_upstream
  ensure_pf_conf
  zapret_start_fw
}

zme_service_toggle_quic_and_reload_fw() {
  require_root
  require_macos
  require_upstream
  if [ -f "$CUSTOM_QUIC_FILE" ]; then
    set_quic_block 0
  else
    set_quic_block 1
  fi
  ensure_pf_conf
  zapret_start_fw
}

zme_service_run_tests_flowseal() {
  # "Standard tests" + "DPI checkers".
  while true; do
    zme_ui_echo ""
    zme_ui_echo "Run Tests"
    zme_ui_echo ""
    zme_ui_echo "  1) Standard tests"
    zme_ui_echo "  2) DPI checkers"
    zme_ui_echo "  0) Back"
    zme_ui_printf "> "
    local c=""
    zme_readline c || c=""
    case "$c" in
      1)
        # Prefer dedicated group if present.
        if zme_run_tests standard; then
          true
        else
          return 1
        fi
        ;;
      2)
        zme_run_tests dpi
        ;;
      0) return 0 ;;
      *) zme_ui_echo "Invalid choice." ;;
    esac
  done
}

zme_service_main() {
  require_macos
  require_root
  require_cmd python3

  # Persisted settings live in /var/db and require root.
  zme_state_ensure

  # Optional: check updates on menu open if enabled.
  zme_service_auto_update_check_if_enabled

  while true; do
    zme_service_menu
    local choice=""
    zme_readline choice || exit 0
    case "$choice" in
      1) run_action "Install Service" zme_launchd_install ;;
      2) run_action "Remove Services" zme_launchd_remove ;;
      3) run_action "Game Filter" zme_service_game_filter_toggle ;;
      4) run_action "IPSet Filter" zme_service_ipset_filter_cycle ;;
      5) run_action "Auto-Update Check" zme_service_auto_update_toggle ;;
      6) run_action "Update IPSet List" zme_service_choose_and_install_lists ;;
      7) run_action "Update Hosts File" zme_hosts_update_discord ;;
      8) run_action "Check for Updates" zme_check_and_maybe_apply_updates ;;
      9) run_action "Run Diagnostics" zme_run_diagnostics ;;
      10) run_action "Run Tests" zme_service_run_tests_flowseal ;;
      0) exit 0 ;;
      *) echo "Unknown option." ;;
    esac
  done
}

