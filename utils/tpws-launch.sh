#!/bin/zsh
# Foreground tpws launcher for LaunchAgent (KeepAlive).
emulate -L zsh
setopt errexit pipefail

ZAPRET_ROOT="${0:A:h:h}"
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_user_lists
ensure_tpws
ensure_dirs

flags="$(strategy_flags "$CURRENT_STRATEGY")" || flags="$(strategy_flags general)"

if [[ "$PROXY_MODE" == "pac" ]]; then
  start_pac_server
fi

argv=(
  "$BIN_DIR/tpws"
  --bind-addr=127.0.0.1
  --port="$SOCKS_PORT"
  --socks
  --maxconn="$MAXCONN"
  --pidfile="$PID_FILE"
  --filter-tcp=80,443,2053,2083,2087,2096,8443
  --hostlist="$LISTS_DIR/list-google.txt"
  --hostlist="$LISTS_DIR/list-google-mac.txt"
  --hostlist="$LISTS_DIR/list-general.txt"
  --hostlist="$LISTS_DIR/list-general-user.txt"
  --hostlist-exclude="$LISTS_DIR/list-exclude.txt"
  --hostlist-exclude="$LISTS_DIR/list-exclude-user.txt"
  --ipset-exclude="$LISTS_DIR/ipset-exclude.txt"
  --ipset-exclude="$LISTS_DIR/ipset-exclude-user.txt"
)
case "$IPSET_MODE" in
  loaded) argv+=(--ipset="$LISTS_DIR/ipset-all.txt") ;;
  any)    argv+=(--ipset-ip=0.0.0.0/0,::/0) ;;
esac
argv+=(${=flags})

exec "${argv[@]}"
