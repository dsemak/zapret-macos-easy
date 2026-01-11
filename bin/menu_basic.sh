#!/bin/sh
#
# Basic menu with Auto mode + quick diagnostics/tests.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/auto.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/diagnostics.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/menu_advanced.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/tests.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/zapretctl.sh"

zme_basic_run_tests_interactive() {
  local g
  g="$(zme_pick_test_group)"
  zme_run_tests "$g"
}

zme_basic_menu() {
  echo
  echo "zapret-macos-easy"
  echo
  echo "1) Auto (find working strategy by tests) [RECOMMENDED]"
  echo "2) Diagnostics"
  echo "3) Run tests (all)"
  echo "4) Advanced..."
  echo "5) Status"
  echo "0) Exit"
  printf "> "
}

zme_main() {
  require_macos
  require_root
  require_cmd python3

  while true; do
    zme_basic_menu
    local choice=""
    zme_readline choice || exit 0
    case "$choice" in
      1) run_action "Auto mode" zme_auto_run ;;
      2) run_action "Diagnostics" zme_run_diagnostics ;;
      3) run_action "Run tests" zme_run_tests all ;;
      4) zme_advanced_main ;;
      5) run_action "Status" print_status ;;
      0) exit 0 ;;
      *) echo "Unknown option." ;;
    esac
  done
}


