#!/bin/zsh
# Try every strategy against targets.txt and print a ranking.
# Usage: find-strategy.sh [file] — the best strategy name is written to file.
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_language
ensure_tpws

RESULT_FILE="${1:-}"
load_https_targets || exit 1

WORK="$(mktemp -d)"
trap 'stop_test_tpws; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

print_result() {
  printf '  %2d/%d  %-22s %s\n' "$passed" "$total" "$1" "${failed:+- $failed}"
}

print
title "$(_ find_title)"
print "$(_ find_note)"
print

probe_targets "$WORK" --noproxy '*'
print_result "$(_ find_direct)"
direct="$passed"

best=""
best_passed=0
names=("${(@f)$(list_strategy_names)}")
for name in "${names[@]}"; do
  if ! start_test_tpws "$name"; then
    printf '   -     %s: %s\n' "$name" "$(_ find_start_fail)"
    continue
  fi
  probe_targets "$WORK" --noproxy '' --socks5-hostname "127.0.0.1:$TEST_PORT"
  stop_test_tpws
  print_result "$name"
  # On a tie the first one wins: strategies.conf goes from recommended to exotic
  if (( passed > best_passed )); then
    best="$name"
    best_passed="$passed"
  fi
done

print
if [[ -z "$best" ]] || (( best_passed <= direct && direct < total )); then
  warn "$(_ find_none)"
  exit 1
fi
info "$(_ find_best "$best" "$best_passed" "$total")"
[[ -z "$RESULT_FILE" ]] || print -r -- "$best" > "$RESULT_FILE"
