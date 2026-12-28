#!/bin/zsh
# Compare no bypass, tpws and utunws strategies on the same checks.
# Usage: compare-engines.sh [all | utunws strategy...]
# By default only one strategy of each kind, about a minute; "all" takes about three.
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_language
ensure_tpws

UTUNWS="$UTILS_DIR/utunws.sh"
NET_PROBE="$BIN_DIR/utunws/net-probe"
QUIC_HOSTS=(www.youtube.com i.ytimg.com redirector.googlevideo.com www.google.com discord.com www.cloudflare.com)
# Browsers send a TLS hello of two packets, curl a short one, and engines may handle only the latter
PAGES=(https://discord.com/app https://www.youtube.com/ https://www.cloudflare.com/ https://i.ytimg.com/)
STUN_HOST=(stun.l.google.com 19302)  # the port is inside the range the strategies handle

names=(general general-alt general-alt2 general-alt11 general-fake-tls-auto general-simple-fake)
case "${1:-}" in
  "") "$UTUNWS" list >/dev/null ;;  # builds the engine if needed
  all) names=("${(@f)$("$UTUNWS" list)}") ;;
  *) names=("$@"); "$UTUNWS" list >/dev/null ;;
esac
load_https_targets || exit 1
need_sudo

WORK="$(mktemp -d)"
started=0
utunws_running && was_running=1 || was_running=0
finish() {
  stop_test_tpws
  (( started == 0 )) || "$UTUNWS" stop >/dev/null || true
  rm -rf "$WORK"
  # As it was before, with the saved strategy
  (( was_running == 0 )) || "$UTUNWS" restart || true
}
trap finish EXIT
trap 'exit 130' INT TERM

# A running utunws would be measured as "no bypass"
"$UTUNWS" stop >/dev/null

probe_net() {
  local host page i
  local -a pids
  rm -f "$WORK"/udp.*(N) "$WORK"/page.*(N)
  for page in "${PAGES[@]}"; do
    for i in {1..$TRIES}; do
      { ! "$NET_PROBE" page "$page" 2>/dev/null || : > "$WORK/page.${#pids}" } &
      pids+=($!)
    done
  done
  for host in "${QUIC_HOSTS[@]}"; do
    { ! "$NET_PROBE" quic "$host" 2>/dev/null || : > "$WORK/udp.quic.$host" } &
    pids+=($!)
  done
  { ! "$NET_PROBE" stun "${STUN_HOST[@]}" 2>/dev/null || : > "$WORK/udp.stun" } &
  pids+=($!)
  wait "${pids[@]}" || true
}

# Sets $quic (hosts that answered), $pages (loaded) and $stun (+ or -).
read_net() {
  local -a answered=("$WORK"/udp.quic.*(N)) loaded=("$WORK"/page.*(N))
  pages="${#loaded}"
  quic="${#answered}"
  [[ -e "$WORK/udp.stun" ]] && stun="+" || stun="-"
}

# The checks do not depend on each other, so they run together.
probe_all() {
  probe_net > /dev/null &
  local net_pid=$!
  probe_targets "$WORK" -4 --noproxy '*'
  wait "$net_pid" || true
  read_net
}

row() {
  print -r -- "  ${(r:36:)1} ${(l:5:)2}  ${(l:7:)3}  ${(l:5:)4}  ${(l:4:)5}  $6"
}

print
title "$(_ cmp_title)"
print "$(_ cmp_note)"
print
pages_total=$(( ${#PAGES} * TRIES ))
row "" "TCP" "BROWSER" "QUIC" "STUN" ""

# -4 everywhere: utunws takes only IPv4
probe_all
row "$(_ find_direct)" "$passed/$total" "$pages/$pages_total" "$quic/${#QUIC_HOSTS}" "$stun" "$failed"
direct_score=$(( (passed + pages) * 100 + quic ))

# tpws takes no UDP, so it has no QUIC and STUN results of its own
tpws_names=(general)
[[ "$CURRENT_STRATEGY" == general ]] || tpws_names+=("$CURRENT_STRATEGY")
for name in "${tpws_names[@]}"; do
  start_test_tpws "$name" || continue
  probe_targets "$WORK" --noproxy '' --socks5-hostname "127.0.0.1:$TEST_PORT"
  stop_test_tpws
  row "tpws: $name" "$passed/$total" "" "" "" "$failed"
done
dpi_direct="$("$UTILS_DIR/test-dpi.sh" count || true)"

best=""
best_score="$direct_score"
for name in "${names[@]}"; do
  started=1
  # "any": tpws is tested without lists, so take every address here as well
  if ! "$UTUNWS" start "$name" any "" "" >/dev/null 2>"$WORK/err"; then
    row "utunws: $name" "" "" "" "" "$(tail -n 1 "$WORK/err")"
    continue
  fi
  probe_all
  row "utunws: $name" "$passed/$total" "$pages/$pages_total" "$quic/${#QUIC_HOSTS}" "$stun" "$failed"
  score=$(( (passed + pages) * 100 + quic ))
  if (( score > best_score )); then
    best="$name"
    best_score="$score"
  fi
done

print
[[ -n "$best" ]] || { err "$(_ cmp_none)"; exit 1; }
"$UTUNWS" start "$best" any "" "" >/dev/null
info "$(_ cmp_best "$best")"
print "$(_ cmp_dpi "${dpi_direct:-?}" "$("$UTILS_DIR/test-dpi.sh" count || print '?')")"
print
