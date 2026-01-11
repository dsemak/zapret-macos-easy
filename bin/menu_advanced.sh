#!/bin/sh
#
# Advanced menu with manual actions.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/discord.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/diagnostics.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/lists.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/pf.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/strategy.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/tests.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/zapretctl.sh"

zme_adv_choose_and_install_lists() {
  require_root
  require_macos
  require_upstream
  local profile
  profile="$(zme_pick_list_profile)"
  install_lists_from_profile "$profile"
}

zme_adv_choose_and_apply_strategy() {
  require_root
  require_macos
  require_upstream
  require_cmd python3
  local sid
  sid="$(zme_pick_strategy)"
  apply_strategy_by_id "$sid"
}

zme_adv_ensure_pf_and_start_fw() {
  require_root
  require_macos
  require_upstream
  ensure_pf_conf
  zapret_start_fw
}

zme_adv_toggle_quic_and_reload_fw() {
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

zme_adv_run_tests_interactive() {
  local g
  g="$(zme_pick_test_group)"
  zme_run_tests "$g"
}

zme_adv_discord_tools_menu() {
  echo
  echo "Discord tools"
  echo
  echo "1) Print Discord domains list (hostlist)"
  echo "2) Print /etc/hosts block (0.0.0.0)"
  echo "3) Clear Discord cache (recommended to close Discord first)"
  echo "4) Kill Discord (best effort)"
  echo "0) Back"
  printf "> "
}

zme_adv_discord_tools_main() {
  require_macos
  require_root
  while true; do
    zme_adv_discord_tools_menu
    local c=""
    zme_readline c || return 0
    case "$c" in
      1) run_action "Discord hostlist" zme_discord_domains_print ;;
      2) run_action "Discord /etc/hosts block" zme_discord_hosts_block_print ;;
      3) run_action "Discord clear cache" zme_discord_clear_cache ;;
      4) run_action "Discord kill" zme_discord_kill ;;
      0) return 0 ;;
      *) echo "Unknown option." ;;
    esac
  done
}

zme_advanced_menu() {
  echo
  echo "Advanced menu"
  echo
  echo "Recommended (manual): 1 -> 3 -> 4 -> 5 -> 8"
  echo
  echo "1) Install/Update upstream zapret ($ZAPRET_BASE)"
  echo "2) Build tpws (if missing)"
  echo "3) Install/Update lists (choose profile)"
  echo "4) Apply strategy (choose from $STRATEGIES_DIR)"
  echo "5) Ensure PF root config + load zapret firewall (start-fw)"
  echo "6) Toggle QUIC block (UDP/443)"
  echo "7) Diagnostics"
  echo "8) Restart zapret"
  echo "9) Stop zapret"
  echo "10) Status"
  echo "11) Run tests"
  echo "12) Discord tools"
  echo "0) Back"
  printf "> "
}

zme_advanced_main() {
  require_macos
  require_root
  require_cmd python3

  while true; do
    zme_advanced_menu
    local choice=""
    zme_readline choice || return 0
    case "$choice" in
      1) run_action "Install/Update upstream zapret" install_or_update_upstream ;;
      2) run_action "Build tpws" build_tpws ;;
      3) run_action "Install/Update lists" zme_adv_choose_and_install_lists ;;
      4) run_action "Apply strategy" zme_adv_choose_and_apply_strategy ;;
      5) run_action "Ensure PF root config + load zapret firewall (start-fw)" zme_adv_ensure_pf_and_start_fw ;;
      6) run_action "Toggle QUIC block (UDP/443)" zme_adv_toggle_quic_and_reload_fw ;;
      7) run_action "Diagnostics" zme_run_diagnostics ;;
      8) run_action "Restart zapret" zapret_restart ;;
      9) run_action "Stop zapret" zapret_stop ;;
      10) run_action "Status" print_status ;;
      11) run_action "Run tests" zme_adv_run_tests_interactive ;;
      12) zme_adv_discord_tools_main ;;
      0) return 0 ;;
      *) echo "Unknown option." ;;
    esac
  done
}


