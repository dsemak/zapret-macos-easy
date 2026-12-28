#!/bin/zsh
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_language

TARGETS="$UTILS_DIR/targets.txt"
[[ -f "$TARGETS" ]] || { err "$(_ tests_no_targets "$TARGETS")"; exit 1; }

print
title "$(_ tests_title)"
if [[ "$ENGINE" == tpws ]] && is_running; then
  info "$(_ tests_via_socks "$SOCKS_PORT")"
  CURL_PROXY=(--noproxy '' --socks5-hostname "127.0.0.1:${SOCKS_PORT}")
elif utunws_running; then
  info "$(_ tests_via_utunws)"
  CURL_PROXY=(-4 --noproxy '*')
else
  warn "$(_ tests_direct)"
  CURL_PROXY=(--noproxy '*')
fi
print

pass=0
fail=0

run_http() {
  local name="$1" url="$2"
  local code
  if code="$(http_check "$url" "${CURL_PROXY[@]}")"; then
    print -r -- "  ${fg[green]}PASS${reset_color}  $name  $url  HTTP $code"
    pass=$((pass + 1))
  else
    print -r -- "  ${fg[red]}FAIL${reset_color}  $name  $url  HTTP $code"
    fail=$((fail + 1))
  fi
}

run_ping() {
  local name="$1" ip="$2"
  if ping -c 1 -W 2000 "$ip" >/dev/null 2>&1; then
    print -r -- "  ${fg[green]}PASS${reset_color}  $name  ping $ip"
    pass=$((pass + 1))
  else
    print -r -- "  ${fg[red]}FAIL${reset_color}  $name  ping $ip"
    fail=$((fail + 1))
  fi
}

line=""
name=""
rest=""
url=""
ip=""
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" == \#* || -z "${line// /}" ]] && continue
  [[ "$line" != *=* ]] && continue
  name="${line%%=*}"
  name="${name// /}"
  rest="${line#*=}"
  rest="${rest# }"
  rest="${rest#\"}"
  rest="${rest%\"}"
  if [[ "$rest" == PING:* ]]; then
    ip="${rest#PING:}"
    run_ping "$name" "$ip"
  else
    run_http "$name" "$rest"
  fi
done < "$TARGETS"

print
print "$(_ tests_summary "${fg[green]}" "$pass" "${reset_color}" "${fg[red]}" "$fail" "${reset_color}")"
print
