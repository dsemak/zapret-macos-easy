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
TARGETS="$UTILS_DIR/targets.txt"
[[ -f "$TARGETS" ]] || { err "$(_ tests_no_targets "$TARGETS")"; exit 1; }

targets=("${(@f)$(sed -n 's/^\([A-Za-z0-9_]*\) *= *"\(https:[^"]*\)".*/\1 \2/p' "$TARGETS")}")

TRIES=2  # per target, to notice strategies that work only sometimes
total=$(( ${#targets} * TRIES ))

WORK="$(mktemp -d)"
trap 'stop_test_tpws; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

# Any HTTP code counts: the certificate is checked, so it came from the real site.
# The page has to load fully, a freeze halfway is a failure too.
# Args: name, url, curl options. Prints the name on failure.
probe() {
  local name="$1" url="$2"
  shift 2
  curl -q -s -o /dev/null --connect-timeout 3 --max-time 4 "$@" "$url" >/dev/null 2>&1 || print -r -- "$name"
}

# Sets $passed and $failed (names). Args: curl proxy options.
run_all() {
  local target i
  local -a pids
  rm -f "$WORK"/probe.*(N)
  for target in "${targets[@]}"; do
    for (( i = 0; i < TRIES; i++ )); do
      probe "${target%% *}" "${target#* }" "$@" > "$WORK/probe.${#pids}" &
      pids+=($!)
    done
  done
  wait "${pids[@]}" || true
  passed=$(( total - $(cat "$WORK"/probe.* | wc -l) ))
  failed="$(sort -u "$WORK"/probe.* | tr '\n' ' ')"
}

print_result() {
  printf '  %2d/%d  %-22s %s\n' "$passed" "$total" "$1" "${failed:+- $failed}"
}

print
title "$(_ find_title)"
print "$(_ find_note)"
print

run_all --noproxy '*'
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
  run_all --noproxy '' --socks5-hostname "127.0.0.1:$TEST_PORT"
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
