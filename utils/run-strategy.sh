#!/bin/zsh
# Start a named strategy (used by general*.command).
emulate -L zsh
setopt errexit pipefail

ZAPRET_ROOT="${0:A:h:h}"
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_user_lists
ensure_language

strategy="${1:-}"
if [[ -z "$strategy" ]]; then
  err "$(_ run_usage "$0")"
  exit 1
fi

print
title "zapret-macos-easy  v$LOCAL_VERSION"
print "$(_ strategy_label "$strategy")"
print

if is_running; then
  warn "$(_ run_stopping_prev)"
fi

# "general (ALT)" is called general-alt in utunws
[[ "$ENGINE" != utunws ]] || strategy="${${${strategy:l}//[()]/}// /-}"
do_start "$strategy"

print
info "$(_ run_started)"
info "$(_ run_stop_hint)"
print
if [[ -t 0 ]]; then
  pause
fi
