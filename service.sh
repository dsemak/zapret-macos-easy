#!/bin/sh
#
set -eu

REPO_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

print_help() {
  cat <<'TXT'
Usage: ./service.sh <command> [args]

Commands:
  menu                 Run interactive menu
  diag                 Run diagnostics
  test [group]         Run tests (default: all)
  auto                 Run auto mode (interactive)
  check-updates         Check for updates (wrapper + upstream)
  toggle-auto-update    Toggle Auto-Update Check setting
  update-discord-hosts  Update upstream zapret hostlist for Discord (zapret-hosts-user.txt)
  update-ipset-list     Alias: install/update lists into /opt/zapret/ipset (interactive profile pick)
  update-hosts-file     Update /etc/hosts (managed markers)
  service-install       Install launchd service
  service-remove        Remove launchd service
  service-status        Show launchd service status
  discord-hostlist     Print Discord domains list (for hostlist)
  discord-hosts        Print /etc/hosts block (0.0.0.0)
  discord-clear-cache  Clear Discord cache (macOS)
  discord-kill         Kill Discord (best effort)
  status               Show status (PF + tpws process)
  restart              Restart zapret
  stop                 Stop zapret

Notes:
  - Most commands require sudo; this script will re-run itself under sudo automatically.
TXT
}

# Allow non-interactive help without sudo.
cmd_peek="${1:-menu}"
case "$cmd_peek" in
  ""|-h|--help|help)
    print_help
    exit 0
    ;;
  self-test)
    # Allow running self-test without sudo.
    ;;
  selftest)
    ;;
esac

# Flowseal-like UX: run without thinking about sudo.
if [ "$cmd_peek" != "self-test" ] && [ "$cmd_peek" != "selftest" ] && [ "$(id -u)" -ne 0 ]; then
  exec sudo "$0" "$@"
fi

ZME_LIB_DIR="${ZME_LIB_DIR:-$REPO_DIR/bin}"

. "$ZME_LIB_DIR/common.sh"
. "$ZME_LIB_DIR/paths.sh"

zme_init_paths "$REPO_DIR"

. "$ZME_LIB_DIR/auto.sh"
. "$ZME_LIB_DIR/diagnostics.sh"
. "$ZME_LIB_DIR/discord.sh"
. "$ZME_LIB_DIR/hosts.sh"
. "$ZME_LIB_DIR/launchd.sh"
. "$ZME_LIB_DIR/state.sh"
. "$ZME_LIB_DIR/tests.sh"
. "$ZME_LIB_DIR/update.sh"
. "$ZME_LIB_DIR/zapretctl.sh"

cmd="${1:-menu}"
shift || true

case "$cmd" in
  ""|-h|--help|help)
    print_help
    exit 0
    ;;
  menu)
    . "$ZME_LIB_DIR/menu_service.sh"
    zme_service_main
    ;;
  diag)
    zme_run_diagnostics
    ;;
  test)
    g="${1:-all}"
    zme_run_tests "$g"
    ;;
  auto)
    zme_auto_run
    ;;
  check-updates)
    zme_check_and_maybe_apply_updates "$@"
    ;;
  self-test|selftest)
    # Run in-process self-test without sudo and without network dependency.
    exec "$ZME_LIB_DIR/selftest.sh"
    ;;
  toggle-auto-update)
    zme_state_ensure
    . "$ZME_LIB_DIR/menu_service.sh"
    zme_service_auto_update_toggle
    ;;
  update-discord-hosts)
    zme_discord_update_zapret_hostlist
    ;;
  update-hosts-file)
    zme_hosts_update_discord "$@"
    ;;
  service-install)
    zme_launchd_install
    ;;
  service-remove)
    zme_launchd_remove
    ;;
  service-status)
    zme_launchd_status
    ;;
  launchd-start)
    # Entry used by launchd job.
    ensure_pf_conf
    zapret_start
    ;;
  update-ipset-list)
    . "$ZME_LIB_DIR/lists.sh"
    . "$ZME_LIB_DIR/pf.sh"
    require_macos
    require_root
    require_upstream
    profile="$(zme_pick_list_profile)"
    install_lists_from_profile "$profile"
    ensure_pf_conf
    zapret_restart_fw || true
    ;;
  discord-hostlist)
    zme_discord_domains_print
    ;;
  discord-hosts)
    zme_discord_hosts_block_print "0.0.0.0"
    ;;
  discord-clear-cache)
    zme_discord_clear_cache
    ;;
  discord-kill)
    zme_discord_kill
    ;;
  status)
    print_status
    ;;
  restart)
    zapret_restart
    ;;
  stop)
    zapret_stop
    ;;
  *)
    echo "Unknown command: $cmd" >&2
    print_help >&2
    exit 2
    ;;
esac

