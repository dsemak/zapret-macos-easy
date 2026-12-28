#!/bin/zsh
# TCP 16-20 KB test: the connection opens, then freezes after the first kilobytes.
# Compares direct access with the current strategy.
# "test-dpi.sh count" checks only direct access and prints "opened/total".
# Host list: https://github.com/hyperion-cs/dpi-checkers (Apache-2.0)
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_language
COUNT_ONLY=0
[[ "${1:-}" != count ]] || COUNT_ONLY=1
(( COUNT_ONLY )) || ensure_tpws

SUITE_URL="https://hyperion-cs.github.io/dpi-checkers/ru/tcp-16-20/suite.v2.json"
SUITE_MIRROR="https://raw.githubusercontent.com/hyperion-cs/dpi-checkers/main/ru/tcp-16-20/suite.v2.json"
PARALLEL=12

WORK="$(mktemp -d)"
trap 'stop_test_tpws; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

if (( ! COUNT_ONLY )); then
  print
  title "$(_ dpi_title)"
  print "$(_ dpi_note)"
  print "$(_ strategy_label "$CURRENT_STRATEGY")"
  print
fi

if ! curl -q -fsS --connect-timeout 5 --max-time 10 "$SUITE_URL" -o "$WORK/suite.json" 2>/dev/null \
  && ! curl -q -fsS --connect-timeout 5 --max-time 10 "$SUITE_MIRROR" -o "$WORK/suite.json" 2>/dev/null; then
  err "$(_ dpi_suite_fail)"
  exit 1
fi
# "provider|host" lines; the list comes from the network, so let only plain host names through
python3 - "$WORK/suite.json" > "$WORK/hosts" <<'PY'
import json, re, sys
for item in json.load(open(sys.argv[1], encoding="utf-8")):
    host = str(item.get("host", ""))
    if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.-]*", host):
        print(re.sub(r"[^\w .-]", "", str(item.get("provider", ""))) + "|" + host)
PY
hosts=("${(@f)$(<"$WORK/hosts")}")
[[ -n "${hosts[1]}" ]] || { err "$(_ dpi_suite_fail)"; exit 1; }
head -c 65536 /dev/urandom > "$WORK/payload"

# Prints OK, FREEZE (data went out, nothing came back until the timeout) or FAIL.
probe() {
  local host="$1" out code=0
  shift
  out="$(curl -q -s -o /dev/null --connect-timeout 3 --max-time 5 -X POST --data-binary "@$WORK/payload" \
    -w '%{size_upload} %{size_download}' "$@" "https://$host" 2>/dev/null)" || code=$?
  if (( code == 0 )); then
    print OK
  elif (( code == 28 && ${out%% *} > 0 && ${out#* } == 0 )); then
    print FREEZE
  else
    print FAIL
  fi
}

# Args: result prefix, curl proxy options.
run_all() {
  local prefix="$1" i
  local -a pids
  shift
  for (( i = 1; i <= ${#hosts}; i++ )); do
    probe "${hosts[$i]#*|}" "$@" > "$WORK/$prefix.$i" &
    pids+=($!)
    if (( ${#pids} == PARALLEL )); then
      wait "${pids[@]}" || true
      pids=()
    fi
  done
  (( ${#pids} == 0 )) || wait "${pids[@]}" || true
}

run_all direct --noproxy '*'
if (( COUNT_ONLY )); then
  print "$(cat "$WORK"/direct.* | grep -c '^OK$' || true)/${#hosts}"
  exit 0
fi
start_test_tpws "$CURRENT_STRATEGY" || { err "$(_ find_start_fail)"; exit 1; }
run_all bypass --noproxy '' --socks5-hostname "127.0.0.1:$TEST_PORT"
stop_test_tpws

printf "  %-8s %-8s\n" direct bypass
ok_direct=0
ok_bypass=0
for (( i = 1; i <= ${#hosts}; i++ )); do
  direct="$(<"$WORK/direct.$i")"
  bypass="$(<"$WORK/bypass.$i")"
  [[ "$direct" != OK ]] || ok_direct=$((ok_direct + 1))
  [[ "$bypass" != OK ]] || ok_bypass=$((ok_bypass + 1))
  printf '  %-8s %-8s %-14s %s\n' "$direct" "$bypass" "${hosts[$i]%%|*}" "${hosts[$i]#*|}"
done
print
print "$(_ dpi_summary "$ok_direct" "$ok_bypass" "${#hosts}")"
print
