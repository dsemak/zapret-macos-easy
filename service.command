#!/bin/zsh
# Analog of Flowseal service.bat for macOS.
emulate -L zsh
setopt errexit pipefail

ZAPRET_ROOT="${0:A:h}"
SCRIPT="$0"
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_dirs
ensure_user_lists
ensure_language

cycle_ipset() {
  case "$IPSET_MODE" in
    none)   IPSET_MODE=loaded ;;
    loaded) IPSET_MODE=any ;;
    *)      IPSET_MODE=none ;;
  esac
  save_state
  info "$(_ ipset_filter "$IPSET_MODE")"
  if engine_running; then
    [[ "$ENGINE" == utunws ]] || warn "$(_ restarting_tpws)"
    do_start
  fi
}

only_tpws() {
  [[ "$ENGINE" == tpws ]] || { warn "$(_ only_tpws)"; return 1; }
}

cycle_proxy() {
  only_tpws || return 0
  case "$PROXY_MODE" in
    pac)   PROXY_MODE=socks ;;
    socks) PROXY_MODE=off ;;
    *)     PROXY_MODE=pac ;;
  esac
  save_state
  if is_running; then
    apply_proxy "$PROXY_MODE"
  else
    info "$(_ proxy_mode_deferred "$PROXY_MODE")"
  fi
}

toggle_quic() {
  only_tpws || return 0
  if [[ "$BLOCK_QUIC" = "1" ]]; then
    BLOCK_QUIC=0
    save_state
    quic_disable
    info "$(_ quic_off)"
  else
    BLOCK_QUIC=1
    save_state
    if is_running; then
      quic_enable
    fi
    info "$(_ quic_on)"
  fi
}

toggle_autoupdate() {
  if [[ "$AUTO_UPDATE" = "1" ]]; then
    AUTO_UPDATE=0
  else
    AUTO_UPDATE=1
  fi
  save_state
  info "Auto-Update Check: $AUTO_UPDATE"
}

choose_strategy() {
  local i=1 names name current="$(engine_strategy)"
  print
  if [[ "$ENGINE" == utunws ]]; then
    names=("${(@f)$("$UTILS_DIR/utunws.sh" list)}")
    title "$(_ strategies_title_utunws)"
  else
    names=("${(@f)$(list_strategy_names)}")
    title "$(_ strategies_title)"
    print "$(_ strategies_note)"
  fi
  print
  for name in "${names[@]}"; do
    local mark=" "
    [[ "$name" == "$current" ]] && mark="*"
    printf " %s %2d. %-22s %s\n" "$mark" "$i" "$name" "$(strategy_desc "$name")"
    i=$((i + 1))
  done
  print
  print -n "$(_ strategy_prompt)"
  local choice
  read -r choice
  [[ -z "$choice" ]] && return 0
  if [[ "$choice" != <-> ]] || (( choice < 1 || choice > ${#names} )); then
    err "$(_ invalid_number)"
    return 1
  fi
  local selected="${names[$choice]}"
  if engine_running || engine_installed; then
    do_start "$selected"
  else
    set_engine_strategy "$selected"
    info "$(_ strategy_selected "$selected")"
  fi
}

find_strategy() {
  if [[ "$ENGINE" == utunws ]]; then
    "$UTILS_DIR/compare-engines.sh"
    return
  fi
  local out best ans
  out="$(mktemp)"
  "$UTILS_DIR/find-strategy.sh" "$out" || true
  best="$(<"$out")"
  rm -f "$out"
  [[ -n "$best" && -t 0 ]] || return 0
  print -n "$(_ find_apply)"
  read -r ans
  [[ "$ans" == [yY] ]] || return 0
  CURRENT_STRATEGY="$best"
  save_state
  if is_running || service_loaded; then
    do_start "$best"
  else
    info "$(_ strategy_selected "$best")"
  fi
}

install_menu() {
  print
  title "$(_ install_autostart_title)"
  print "$(_ current_strategy "$(engine_strategy)")"
  print -n "$(_ change_strategy_q)"
  local ans
  read -r ans
  if [[ "$ans" == [yY] ]]; then
    choose_strategy || true
  fi
  install_service
}

rebuild_engine() {
  if [[ "$ENGINE" == utunws ]]; then
    "$UTILS_DIR/utunws.sh" build
  else
    stop_tpws
    build_tpws
  fi
  info "$(_ rebuild_hint)"
}

# utunws works with a copy of the lists made at start
reload_utunws() {
  [[ "$ENGINE" != utunws ]] || ! utunws_running || do_start
}

update_all_hostlists() {
  update_hostlists || return 1
  if [[ "$ENGINE" == utunws ]]; then
    reload_utunws
  else
    generate_pac
    info "$(_ pac_updated)"
  fi
}

find_youtube() {
  [[ "$ENGINE" == utunws ]] || { warn "$(_ only_utunws)"; return 0; }
  UTUNWS_QUIET_PROXY=1 "$UTILS_DIR/utunws.sh" youtube
}

freeze_test() {
  if [[ "$ENGINE" == utunws ]]; then
    print "$(_ utunws_dpi "$("$UTILS_DIR/test-dpi.sh" count)")"
  else
    "$UTILS_DIR/test-dpi.sh"
  fi
}

show_menu() {
  load_config
  local proxy="$PROXY_MODE" quic="$BLOCK_QUIC" utunws=""
  if [[ "$ENGINE" == utunws ]]; then
    proxy="-"
    quic="-"
    utunws="_utunws"
  fi
  clear 2>/dev/null || true
  print
  print "=============================================="
  print "$(_ menu_header "$LOCAL_VERSION")"
  print "=============================================="
  print "$(_ menu_strategy "$(engine_strategy) ($ENGINE)")"
  if [[ "$ENGINE" == utunws ]] && utunws_running; then
    print "$(_ menu_status_on "${fg[green]}" "${reset_color}" "$(cat "$UTUNWS_RUN/engine.pid" 2>/dev/null)")"
  elif [[ "$ENGINE" == tpws ]] && is_running; then
    print "$(_ menu_status_on "${fg[green]}" "${reset_color}" "$(tpws_pid)")"
  else
    print "$(_ menu_status_off "${fg[red]}" "${reset_color}")"
  fi
  print "----------------------------------------------"
  print
  print "$(_ menu_service)"
  print "$(_ menu_install)"
  print "$(_ menu_remove)"
  print "$(_ menu_status)"
  print "$(_ menu_start)"
  print "$(_ menu_stop)"
  print
  print "$(_ menu_settings)"
  print "$(_ menu_switch)"
  print "$(_ menu_proxy "$proxy")"
  print "$(_ menu_quic "$quic")"
  print "$(_ menu_ipset "$IPSET_MODE")"
  print "$(_ menu_autoupdate "$AUTO_UPDATE")"
  print "$(_ menu_language "$(language_display)")"
  print
  print "$(_ menu_updates)"
  print "$(_ menu_upd_ipset)"
  print "$(_ menu_upd_hosts)"
  print "$(_ menu_upd_lists)"
  print "$(_ menu_rebuild$utunws)"
  print
  print "$(_ menu_tools)"
  print "$(_ menu_diag)"
  print "$(_ menu_tests)"
  print "$(_ menu_find$utunws)"
  print "$(_ menu_dpi)"
  print
  print "$(_ menu_engine_title)"
  print "$(_ menu_engine "$ENGINE")"
  print "$(_ menu_youtube)"
  print
  print "----------------------------------------------"
  print "$(_ menu_exit)"
  print
  print -n "$(_ menu_select)"
}

dispatch() {
  local choice="$1"
  case "$choice" in
    1) install_menu ;;
    2) remove_service ;;
    3) print_status ;;
    4) do_start ;;
    5) do_stop ;;
    6) choose_strategy ;;
    7) cycle_proxy ;;
    8) toggle_quic ;;
    9) cycle_ipset ;;
    10) toggle_autoupdate ;;
    11) choose_language_menu ;;
    12) update_ipset && reload_utunws ;;
    13) update_hosts ;;
    14) update_all_hostlists ;;
    15) rebuild_engine ;;
    16) "$UTILS_DIR/diagnostics.sh" ;;
    17) "$UTILS_DIR/tests.sh" ;;
    18) find_strategy ;;
    19) freeze_test ;;
    20) if [[ "$ENGINE" == utunws ]]; then switch_engine tpws; else switch_engine utunws; fi ;;
    21) find_youtube ;;
    0) exit 0 ;;
    *) warn "$(_ invalid_choice)" ;;
  esac
}

cli() {
  local cmd="${1:-menu}"
  shift || true
  case "$cmd" in
    menu)
      while true; do
        show_menu
        local choice=""
        read -r choice
        dispatch "$choice" || true
        [[ "$choice" == 0 ]] && exit 0
        pause
      done
      ;;
    start) do_start "${1:-}" ;;
    stop) do_stop ;;
    status) print_status ;;
    install) install_service "${1:-}" ;;
    engine)
      if [[ -n "${1:-}" ]]; then switch_engine "$1"; else info "$(_ engine_now "$ENGINE")"; fi
      ;;
    youtube) find_youtube ;;
    remove|uninstall) remove_service ;;
    strategy)
      if [[ -n "${1:-}" ]]; then
        do_start "$1"
      else
        choose_strategy
      fi
      ;;
    build) if [[ "$ENGINE" == utunws ]]; then "$UTILS_DIR/utunws.sh" build; else build_tpws; fi ;;
    hosts) update_hosts ;;
    ipset) update_ipset && reload_utunws ;;
    lists) update_hostlists && reload_utunws ;;
    diag|diagnostics) "$UTILS_DIR/diagnostics.sh" ;;
    test|tests) "$UTILS_DIR/tests.sh" ;;
    find) find_strategy ;;
    dpi) freeze_test ;;
    language|lang) choose_language_menu ;;
    run)
      do_start "${1:-}"
      ;;
    *)
      print "$(_ usage "$SCRIPT")"
      exit 1
      ;;
  esac
}

if [[ "${1:-}" == "run" && -n "${2:-}" ]]; then
  cli "$@"
  exit 0
fi

if [[ -t 0 && $# -eq 0 ]]; then
  cli menu
else
  cli "$@"
fi
