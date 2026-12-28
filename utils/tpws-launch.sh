#!/bin/zsh
# Foreground tpws launcher for LaunchAgent (KeepAlive).
emulate -L zsh
setopt errexit pipefail

# Allow an ASCII-path LaunchAgent wrapper to inject ZAPRET_ROOT (Cyrillic project paths).
if [[ -z "${ZAPRET_ROOT:-}" ]]; then
  ZAPRET_ROOT="${0:A:h:h}"
fi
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
)
tpws_filter_args "$flags"
argv+=("${reply[@]}")

exec "${argv[@]}"
