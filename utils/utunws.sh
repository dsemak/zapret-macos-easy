#!/bin/zsh
# Prototype: zapret2 engine for macOS (pf -> utun -> utunws -> BPF) instead of tpws.
# Handles UDP and fake packets, needs no proxy. Runs until "stop" or a reboot.
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_language

# Engine and strategies: https://github.com/bropines/zapret-mac-discord-youtube (MIT).
# The commit is pinned because the engine is started by root.
UTUNWS_GIT="https://github.com/bropines/zapret-mac-discord-youtube.git"
UTUNWS_COMMIT="d2d1f9ca524848edfc624e7994199cc27f827d36"
UTUNWS_SRC="$ZAPRET_ROOT/src/utunws"
UTUNWS_DIR="$BIN_DIR/utunws"
UTUNWS_RUN="/var/run/zapret-macos-easy-utunws"
UTUNWS_IF="utun77"
YOUTUBE_FILE="$DATA_DIR/utunws-youtube"  # technique found by "youtube"

root_part() { sudo /bin/sh "$UTILS_DIR/utunws-root.sh" "$@"; }

build() {
  ensure_dirs
  ensure_xcode
  have_cmd git || { err "$(_ need_git)"; return 1; }
  if [[ "$(git -C "$UTUNWS_SRC" rev-parse HEAD 2>/dev/null)" != "$UTUNWS_COMMIT" ]]; then
    info "$(_ utunws_cloning)"
    rm -rf "$UTUNWS_SRC"
    git init -q "$UTUNWS_SRC"
    git -C "$UTUNWS_SRC" fetch -q --depth 1 "$UTUNWS_GIT" "$UTUNWS_COMMIT"
    git -C "$UTUNWS_SRC" -c advice.detachedHead=false checkout -q FETCH_HEAD
  fi

  info "$(_ utunws_building)"
  local log="$UTUNWS_SRC/build.log" payload="$UTUNWS_SRC/macos/Payload" new="$UTUNWS_DIR.new"
  if ! make -C "$UTUNWS_SRC/nfq2" clean mac CC="$(xcrun -f clang)" \
    SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" > "$log" 2>&1; then
    tail -n 15 "$log" >&2
    err "$(_ utunws_build_fail "$log")"
    return 1
  fi
  rm -rf "$new"
  mkdir -p "$new/bin"
  cp "$UTUNWS_SRC/nfq2/utunws" "$payload"/bin/*.bin "$new/bin/"
  cp -R "$payload/lua" "$payload/strategies" "$payload/ipset-none.txt" "$payload/ipset-any.txt" \
    "$UTUNWS_SRC/LICENSE" "$UTUNWS_SRC/THIRD-PARTY-NOTICES.md" "$new/"
  xcrun swiftc -O "$UTILS_DIR/net-probe.swift" -o "$new/net-probe"
  print -r -- "$UTUNWS_COMMIT" > "$new/COMMIT"
  rm -rf "$UTUNWS_DIR"
  mv "$new" "$UTUNWS_DIR"
  info "utunws: $("$UTUNWS_DIR/bin/utunws" --version 2>&1 | head -n 1)"
}

ensure_built() {
  [[ "$(cat "$UTUNWS_DIR/COMMIT" 2>/dev/null)" == "$UTUNWS_COMMIT" ]] || build
  [[ "$UTUNWS_DIR/net-probe" -nt "$UTILS_DIR/net-probe.swift" ]] \
    || xcrun swiftc -O "$UTILS_DIR/net-probe.swift" -o "$UTUNWS_DIR/net-probe"
}

list() {
  local file
  for file in "$UTUNWS_DIR"/strategies/*.conf.in(n); do
    print -r -- "${${file:t}%.conf.in}"
  done
}

sent_bytes() {
  netstat -bn -I "$UTUNWS_IF" 2>/dev/null | awk '/<Link/{print $(NF-1); exit}'
}

# The network works and the TLS handshake really goes through the engine, not only SYN:
# which pf state mode does that depends on the macOS version.
check_intercept() {
  local before after
  before="$(sent_bytes)"
  curl -q -4 -s -o /dev/null --noproxy '*' --connect-timeout 4 --max-time 8 https://www.apple.com || return 1
  after="$(sent_bytes)"
  (( ${after:-0} - ${before:-0} > 400 ))
}

proxy_is_on() {
  scutil --proxy | grep -Eq "127\.0\.0\.1:$PAC_HTTP_PORT|SOCKSEnable : 1"
}

start() {
  local strategy="${1:-general}" mode="${2:-$IPSET_MODE}" state
  local youtube="${3-$(cat "$YOUTUBE_FILE" 2>/dev/null)}"
  ensure_built
  if [[ ! -f "$UTUNWS_DIR/strategies/$strategy.conf.in" ]]; then
    err "$(_ utunws_unknown "$strategy")"
    list >&2
    return 1
  fi
  ensure_user_lists
  need_sudo
  for state in keep no; do
    root_part start "$UTUNWS_DIR" "$LISTS_DIR" "$strategy" "$mode" "$state" "$youtube" || return 1
    if check_intercept; then
      info "$(_ utunws_started "$strategy" "$mode")"
      ! proxy_is_on || warn "$(_ utunws_proxy_on)"
      return 0
    fi
  done
  root_part stop
  err "$(_ utunws_no_traffic)"
  return 1
}

# Techniques of all strategies without repeats, then the extra ones.
youtube_names() {
  local name actions
  local -A seen
  for name in $(list) $(awk -F'|' '!/^#/ && NF == 2 {print $1}' "$UTILS_DIR/utunws-youtube.txt"); do
    actions="$(/bin/sh "$UTILS_DIR/utunws-root.sh" youtube-actions "$UTUNWS_DIR/strategies" "$UTILS_DIR/utunws-youtube.txt" "$name")"
    [[ -n "$actions" && -z "${seen[$actions]:-}" ]] || continue
    seen[$actions]=1
    print -r -- "$name"
  done
}

# YouTube over TCP with a browser-sized TLS hello. Prints how many of 4 checks passed.
check_youtube() {
  local url work
  work="$(mktemp -d)"
  for url in https://www.youtube.com/ https://redirector.googlevideo.com/; do
    { ! "$UTUNWS_DIR/net-probe" page "$url" 2>/dev/null || : > "$work/1.${#url}" } &
    { ! "$UTUNWS_DIR/net-probe" page "$url" 2>/dev/null || : > "$work/2.${#url}" } &
  done
  wait
  local -a passed=("$work"/*(N))
  rm -rf "$work"
  print -r -- "${#passed}"
}

# Look for a YouTube technique, everything else stays with the given strategy.
# Stops at the first one that passes twice in a row.
youtube() {
  local strategy="${1:-general}" mode="${2:-$IPSET_MODE}" name ok best="" best_ok=0
  ensure_built
  start "$strategy" "$mode" ""
  title "$(_ utunws_yt_title)"
  for name in $(youtube_names); do
    if ! root_part start "$UTUNWS_DIR" "$LISTS_DIR" "$strategy" "$mode" "$(awk '{print $3}' "$UTUNWS_RUN/info")" "$name"; then
      continue
    fi
    ok="$(check_youtube)"
    printf '  %s/4  %s\n' "$ok" "$name"
    if (( ok > best_ok )); then
      best="$name"
      best_ok="$ok"
    fi
    if (( ok == 4 )) && (( $(check_youtube) == 4 )); then
      best="$name"
      break
    fi
  done
  if [[ -z "$best" ]]; then
    start "$strategy" "$mode" ""
    err "$(_ utunws_yt_none)"
    return 1
  fi
  [[ "$name" == "$best" ]] || start "$strategy" "$mode" "$best"
  print -r -- "$best" > "$YOUTUBE_FILE"
  info "$(_ utunws_yt_found "$best" "$best_ok")"
}

stop() {
  need_sudo
  root_part stop
  info "$(_ stopped)"
}

state() {
  if [[ -e "$UTUNWS_RUN/ready" ]]; then
    info "$(_ utunws_running "$(<"$UTUNWS_RUN/info")")"
  else
    print "$(_ utunws_not_running)"
  fi
  [[ ! -f "$UTUNWS_RUN/log" ]] || tail -n 5 "$UTUNWS_RUN/log"
}

case "${1:-}" in
  build) build ;;
  list) ensure_built; list ;;
  start) start "${@:2}" ;;
  youtube) youtube "${2:-}" "${3:-}" ;;
  stop) stop ;;
  status) state ;;
  *) print "$(_ utunws_usage "$0")"; exit 1 ;;
esac
