#!/bin/zsh
# zapret2 engine for macOS (pf -> utun -> utunws -> BPF) instead of tpws.
# Handles UDP and fake packets, needs no proxy. "start" lasts until "stop" or a reboot,
# "install" also starts it at boot.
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
UTUNWS_IF="utun77"
# Found by "youtube": technique for the site, "where=technique" for video servers
YOUTUBE_FILE="$DATA_DIR/utunws-youtube"
VIDEO_FILE="$DATA_DIR/utunws-video"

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
  local strategy="${1:-$UTUNWS_STRATEGY}" mode="${2:-$IPSET_MODE}" state
  local youtube="${3-$(cat "$YOUTUBE_FILE" 2>/dev/null)}" video="${4-$(cat "$VIDEO_FILE" 2>/dev/null)}"
  ensure_built
  if [[ ! -f "$UTUNWS_DIR/strategies/$strategy.conf.in" ]]; then
    err "$(_ utunws_unknown "$strategy")"
    list >&2
    return 1
  fi
  ensure_user_lists
  need_sudo
  for state in keep no; do
    root_part start "$UTUNWS_DIR" "$LISTS_DIR" "$strategy" "$mode" "$state" "$youtube" "$video" || return 1
    if check_intercept; then
      info "$(_ utunws_started "$strategy" "$mode")"
      pf_state="$state"
      ! proxy_is_on || [[ -n "${UTUNWS_QUIET_PROXY:-}" ]] || warn "$(_ utunws_proxy_on)"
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

# Start without the checks that "start" does: for trying many techniques in a row.
# Args: strategy, ipset mode, YouTube technique, video servers.
restart() {
  root_part start "$UTUNWS_DIR" "$LISTS_DIR" "$1" "$2" "$pf_state" "$3" "$4"
}

# Video comes from servers inside the provider network, a different one for everybody.
# Prints "address host" of those that are alive (answer over QUIC).
video_servers() {
  local node host i work
  work="$(mktemp -d)"
  curl -q -4 -sL --noproxy '*' --max-time 10 -A 'Mozilla/5.0' 'https://www.youtube.com/watch?v=jNQXAC9IVRw' -o "$work/page" || true
  for node in $(grep -oE 'rr?[0-9]+---sn-[a-z0-9-]+\.googlevideo\.com' "$work/page" | sed 's/^[^-]*---//' | sort -u | head -n 4); do
    for i in {1..8}; do
      host="rr$i---$node"
      {
        local ip="$(dig +short +time=2 +tries=1 "$host" A | tail -n 1)"
        if [[ "$ip" == <->.<->.<->.<-> ]] && "$UTUNWS_DIR/net-probe" quic "$host" 2>/dev/null; then
          print -r -- "$ip $host" > "$work/ok.$i.$node"
        fi
      } &
    done
  done
  wait
  cat "$work"/ok.*(N) /dev/null | sort -u -k1,1
  rm -rf "$work"
}

# Prints the hosts that answer over TCP with a browser-sized TLS hello.
video_alive() {
  local host
  for host in "$@"; do
    { ! "$UTUNWS_DIR/net-probe" page "https://$host/generate_204" 2>/dev/null || print -r -- "$host" } &
  done
  wait
}

# Number of hosts that answer three times in a row: some techniques work only at first.
video_score() {
  local i
  local -a left=("$@")
  for i in {1..3}; do
    left=(${(f)"$(video_alive "${left[@]}")"})
    (( ${#left} > 0 )) || break
  done
  print -r -- "${#left}"
}

is_ws() { [[ "$1" == ws-* ]]; }

find_page() {
  local strategy="$1" mode="$2" name ok best="" best_ok=0
  title "$(_ utunws_yt_title)"
  for name in $(youtube_names); do
    ! is_ws "$name" || continue
    restart "$strategy" "$mode" "$name" "" || continue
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
  [[ -n "$best" ]] || { err "$(_ utunws_yt_none)"; return 1; }
  print -r -- "$best" > "$YOUTUBE_FILE"
  info "$(_ utunws_yt_found "$best" "$best_ok")"
}

# Every server has its own address, so each start tries as many techniques as there are
# servers. Those that worked are then checked on all servers.
find_video() {
  local strategy="$1" mode="$2" page="$3" line name host spec ok best="" best_ok=0 all_ws
  local -a servers hosts names winners batch
  local -A by_host
  local -a alive
  title "$(_ utunws_video_title)"
  restart "$strategy" "$mode" "$page" ""
  servers=("${(@f)$(video_servers)}")
  if [[ -z "${servers[1]}" ]]; then
    err "$(_ utunws_video_servers)"
    return 1
  fi
  hosts=("${servers[@]#* }")
  alive=("${(@f)$(video_alive "${hosts[@]}")}")
  if [[ -n "${alive[1]}" ]] && (( ${#alive} == ${#hosts} )); then
    rm -f "$VIDEO_FILE"
    info "$(_ utunws_video_fine "${#hosts}")"
    return 0
  fi

  # Networks for "ws", which has to act before the host name is known
  all_ws="$(print -l -- "${servers[@]}" | sed -E 's/\.[0-9]+ .*/.0\/24/' | sort -u | paste -sd+ -)"
  names=("${(@f)$(youtube_names)}")
  names=("${(@M)names:#ws-*}" "${(@)names:#ws-*}")
  while (( ${#names} > 0 )); do
    batch=()
    by_host=()
    for line in "${servers[@]}"; do
      (( ${#names} > 0 )) || break
      name="${names[1]}"
      shift names
      host="${line#* }"
      by_host[$host]="$name"
      is_ws "$name" && batch+=("${line%% *}=$name") || batch+=("$host=$name")
    done
    restart "$strategy" "$mode" "$page" "${(j:,:)batch}" || continue
    for host in $(video_alive "${(@k)by_host}"); do
      winners+=("${by_host[$host]}")
    done
  done

  for name in "${winners[@]}"; do
    is_ws "$name" && spec="$all_ws=$name" || spec="googlevideo.com=$name"
    restart "$strategy" "$mode" "$page" "$spec" || continue
    ok="$(video_score "${hosts[@]}")"
    printf '  %s/%s  %s\n' "$ok" "${#hosts}" "$name"
    if (( ok > best_ok )); then
      best="$spec"
      best_ok="$ok"
    fi
    (( ok < ${#hosts} )) || break
  done
  # Video goes over QUIC anyway, so a technique that helps few servers is not worth it
  if (( best_ok * 2 < ${#hosts} )); then
    rm -f "$VIDEO_FILE"
    warn "$(_ utunws_video_none)"
    return 0
  fi
  print -r -- "$best" > "$VIDEO_FILE"
  info "$(_ utunws_video_found "${best#*=}" "$best_ok" "${#hosts}")"
}

# Look for techniques for YouTube pages and video, the rest stays with the given strategy.
youtube() {
  local strategy="${1:-$UTUNWS_STRATEGY}" mode="${2:-$IPSET_MODE}" pf_state failed=0
  ensure_built
  start "$strategy" "$mode"
  (( $(check_youtube) == 4 )) || find_page "$strategy" "$mode" || failed=1
  (( failed )) || find_video "$strategy" "$mode" "$(cat "$YOUTUBE_FILE" 2>/dev/null)" || failed=1
  restart_same "$strategy" "$mode"
  return $failed
}

# First a usual start, which checks that traffic really goes through the engine.
install() {
  local strategy="${1:-$UTUNWS_STRATEGY}" mode="${2:-$IPSET_MODE}" pf_state
  start "$strategy" "$mode" || return 1
  root_part install "$UTUNWS_DIR" "$LISTS_DIR" "$strategy" "$mode" "$pf_state" \
    "$(cat "$YOUTUBE_FILE" 2>/dev/null)" "$(cat "$VIDEO_FILE" 2>/dev/null)" || return 1
  info "$(_ utunws_installed)"
}

uninstall() {
  need_sudo
  root_part uninstall
  info "$(_ utunws_removed)"
}

# An installed service keeps its own copy of the settings, so it has to be installed again.
restart_same() {
  if utunws_installed; then install "$@"; else start "$@"; fi
}

stop() {
  need_sudo
  root_part stop
  info "$(_ stopped)"
}

state() {
  if utunws_running; then
    info "$(_ utunws_running "$(<"$UTUNWS_RUN/info")")"
  else
    print "$(_ utunws_not_running)"
  fi
  [[ ! -f "$UTUNWS_RUN/log" ]] || tail -n 5 "$UTUNWS_RUN/log"
}

case "${1:-}" in
  build) build ;;
  list) ensure_built >&2; list ;;
  start) start "${@:2}" ;;
  restart) restart_same "${@:2:2}" ;;
  youtube) youtube "${2:-}" "${3:-}" ;;
  stop) stop ;;
  install) install "${@:2:2}" ;;
  uninstall) uninstall ;;
  status) state ;;
  *) print "$(_ utunws_usage "$0")"; exit 1 ;;
esac
