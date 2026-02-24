#!/bin/sh
#
# Auto mode: tries strategies and picks the first passing the selected tests.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/diagnostics.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/lists.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/pf.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/strategy.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/tests.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/zapretctl.sh"

zme_auto_pick_purpose() {
  # Prints: youtube|discord|all
  if [ -n "${ZME_AUTO_PURPOSE:-}" ]; then
    case "$ZME_AUTO_PURPOSE" in
      youtube|discord|all) echo "$ZME_AUTO_PURPOSE"; return 0 ;;
      *) die "invalid ZME_AUTO_PURPOSE: $ZME_AUTO_PURPOSE (expected youtube|discord|all)" ;;
    esac
  fi

  zme_has_tty || die "auto mode requires interactive input (set ZME_AUTO_PURPOSE/ZME_AUTO_PROFILE/ZME_AUTO_QUIC to run non-interactively)"

  zme_ui_echo ""
  zme_ui_echo "What are you trying to unblock?"
  zme_ui_echo "  1) YouTube"
  zme_ui_echo "  2) Discord"
  zme_ui_echo "  3) Both / generic"
  zme_ui_printf "> "
  local c=""
  zme_readline c || c=""
  case "$c" in
    1) echo "youtube" ;;
    2) echo "discord" ;;
    3) echo "all" ;;
    *) die "invalid choice" ;;
  esac
}

zme_strategy_ids_all() {
  [ -d "$STRATEGIES_DIR" ] || return 0
  find "$STRATEGIES_DIR" -maxdepth 1 -type f -name '*.json' -print 2>/dev/null | sort | while IFS= read -r f; do
    basename "$f" .json
  done
}

zme_strategy_ids_for_purpose() {
  # $1 - purpose: youtube|discord|all
  local purpose="$1"
  case "$purpose" in
    youtube)
      zme_strategy_ids_all | awk '$0=="youtube_tlsrec" {print}'
      zme_strategy_ids_all | awk '$0=="youtube_sniext" {print}'
      zme_strategy_ids_all | awk '/^youtube/ && $0!="youtube_tlsrec" && $0!="youtube_sniext" {print}'
      zme_strategy_ids_all | awk '/^generic/ {print}'
      ;;
    discord)
      zme_strategy_ids_all | awk '/^discord/ {print}'
      zme_strategy_ids_all | awk '/^generic/ {print}'
      ;;
    all|*)
      # In "both/generic" mode, try service-specific presets first.
      zme_strategy_ids_all | awk '!/^generic/'
      zme_strategy_ids_all | awk '/^generic/'
      ;;
  esac | awk 'NF' | awk '!seen[$0]++'
}

zme_auto_test_rounds() {
  # Number of consecutive successful rounds required per strategy.
  # Default 2 reduces false positives from transient network jitter.
  echo "${ZME_AUTO_TEST_ROUNDS:-2}"
}

zme_auto_run_group_rounds() {
  # $1 - test group (youtube|discord|all|...)
  local g="$1"
  local rounds
  rounds="$(zme_auto_test_rounds)"
  case "$rounds" in
    ''|*[!0-9]*) die "invalid ZME_AUTO_TEST_ROUNDS: $rounds (expected positive integer)" ;;
    0) die "invalid ZME_AUTO_TEST_ROUNDS: 0 (expected positive integer)" ;;
  esac

  local i=1
  while [ "$i" -le "$rounds" ]; do
    echo "    tests[$g] round $i/$rounds" >&2
    zme_run_tests "$g" >&2 || return 1
    i=$((i + 1))
  done
  return 0
}

zme_auto_find_strategy() {
  # $1 - purpose
  # $2 - quic: 0|1
  local purpose="$1"
  local quic="${2:-0}"

  echo >&2
  if [ "$purpose" = "all" ]; then
    echo "Auto strategy search (purpose: $purpose, tests: youtube+discord+all, rounds=$(zme_auto_test_rounds))" >&2
  else
    echo "Auto strategy search (purpose: $purpose, tests: $purpose, rounds=$(zme_auto_test_rounds))" >&2
  fi
  echo >&2

  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/zme-auto-strategies.XXXXXX")" || die "mktemp failed"
  # shellcheck disable=SC2064
  trap 'rm -f "$tmp" 2>/dev/null || true' INT TERM EXIT
  zme_strategy_ids_for_purpose "$purpose" >"$tmp"

  ZME_AUTO_WINNER=""
  local id
  while IFS= read -r id; do
    [ -n "$id" ] || continue

    echo >&2
    echo "==> Trying strategy: $id" >&2

    apply_strategy_by_id "$id"

    if [ "$quic" -eq 1 ]; then
      set_quic_block 1
    fi

    ensure_pf_conf
    zapret_restart

    # Give tpws a moment to start.
    sleep 2

    if [ "$purpose" = "all" ]; then
      # "Both / generic" must validate both key services, not only generic HTTPS.
      if zme_auto_run_group_rounds youtube && zme_auto_run_group_rounds discord && zme_auto_run_group_rounds all; then
        echo >&2
        echo "SUCCESS: strategy '$id' passed tests." >&2
        rm -f "$tmp" 2>/dev/null || true
        trap - INT TERM EXIT
        ZME_AUTO_WINNER="$id"
        return 0
      fi
    elif zme_auto_run_group_rounds "$purpose"; then
      echo >&2
      echo "SUCCESS: strategy '$id' passed tests." >&2
      rm -f "$tmp" 2>/dev/null || true
      trap - INT TERM EXIT
      ZME_AUTO_WINNER="$id"
      return 0
    fi
  done <"$tmp"

  rm -f "$tmp" 2>/dev/null || true
  trap - INT TERM EXIT
  return 1
}

zme_auto_run() {
  require_macos
  require_root
  require_cmd python3

  zme_ui_echo ""
  zme_ui_echo "Auto mode: starting..."
  zme_log "auto: entered (stdin_tty=$( [ -t 0 ] && echo 1 || echo 0 ), tty_w=$( [ -w /dev/tty ] && echo 1 || echo 0 ), tty_r=$( [ -r /dev/tty ] && echo 1 || echo 0 ))"

  local purpose
  purpose="$(zme_auto_pick_purpose)"
  zme_log "auto: purpose=$purpose"

  local profile
  if [ -n "${ZME_AUTO_PROFILE:-}" ]; then
    profile="$ZME_AUTO_PROFILE"
  else
    zme_has_tty || die "auto mode requires interactive input (set ZME_AUTO_PROFILE to run non-interactively)"
    profile="$(zme_pick_list_profile)"
  fi
  zme_log "auto: profile=$profile"

  local quic=1
  if [ -n "${ZME_AUTO_QUIC:-}" ]; then
    case "$ZME_AUTO_QUIC" in
      1|y|Y|yes|YES) quic=1 ;;
      0|n|N|no|NO) quic=0 ;;
      *) die "invalid ZME_AUTO_QUIC: $ZME_AUTO_QUIC (expected 1/0 or yes/no)" ;;
    esac
  else
    zme_has_tty || die "auto mode requires interactive input (set ZME_AUTO_QUIC to run non-interactively)"
    if prompt_yes_no "Enable QUIC block (UDP/443) during auto search?" "y"; then
      quic=1
    else
      quic=0
    fi
  fi

  zme_ui_echo ""
  zme_ui_echo "Preparing..."
  zme_log "auto: preparing"

  if [ ! -d "$ZAPRET_BASE" ]; then
    install_or_update_upstream
  fi

  install_lists_from_profile "$profile"
  ensure_upstream_layout

  if [ ! -x "$TPWS_BIN" ]; then
    zme_tty_echo ""
    zme_tty_echo "tpws is missing: $TPWS_BIN"
    if prompt_yes_no "Build tpws now?" "y"; then
      build_tpws
    else
      die "tpws is required for auto mode"
    fi
  fi

  zme_ui_echo ""
  zme_ui_echo "Running diagnostics before auto search..."
  zme_log "auto: running diagnostics"
  zme_run_diagnostics || true

  if zme_auto_find_strategy "$purpose" "$quic"; then
    zme_ui_echo ""
    zme_ui_echo "Auto mode selected strategy: $ZME_AUTO_WINNER"
    zme_log "auto: winner=$ZME_AUTO_WINNER"
    return 0
  fi

  zme_tty_echo ""
  zme_tty_echo "Auto mode could not find a passing strategy."
  zme_tty_echo "Try enabling QUIC block, updating lists, or adding more strategies."
  return 1
}


