#!/bin/sh
# Root part of utunws. Called by utunws.sh through sudo, and by launchd when installed.
#   start ENGINE_DIR LISTS_DIR STRATEGY IPSET_MODE PF_STATE [YOUTUBE] [VIDEO]
# VIDEO: "where=technique,..." for video servers, where is a host name or networks joined by +
# YOUTUBE: take the YouTube technique from another strategy or from utunws-youtube.txt
#   install (same arguments)   the same after every reboot, through a LaunchDaemon
#   uninstall
#   stop                       an installed service starts again after a reboot
#   boot                       what the LaunchDaemon runs
# Everything root runs or reads later is first copied to $RUN or $SERVICE, which belong to root.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 022
set -u

RUN=/var/run/zapret-macos-easy-utunws
SERVICE="/Library/Application Support/zapret-macos-easy-utunws"
LABEL=com.zapret-macos-easy.utunws
PLIST=/Library/LaunchDaemons/$LABEL.plist
BOOT_LOG=/var/log/zapret-macos-easy-utunws.log
ANCHOR=com.apple/zapret-macos-easy-utunws
UTUN=utun77
ENGINE_PID=
TOKEN=

fail() { echo "utunws: $*" >&2; exit 1; }

# youtube_actions STRATEGIES_DIR EXTRA_FILE NAME: engine options of a YouTube technique.
youtube_actions() {
  if [ -f "$1/$3.conf.in" ]; then
    awk '/^--name=Youtube$/{p=1; next} /^--new/{p=0} p && /^--(payload|lua-desync)=/' "$1/$3.conf.in"
  else
    awk -F'|' -v name="$3" '$1 == name {
      n = split($2, a, " ")
      first = 1
      if (a[1] == "ws") {
        print "--payload=all"
        print "--lua-desync=wssize_compensate"
        print "--lua-desync=wssize_known_scaling"
        print "--lua-desync=wssize:wsize=1:scale=1"
        first = 2
      }
      print "--payload=tls_client_hello"
      for (i = first; i <= n; i++) print "--lua-desync=" a[i]
    }' "$2"
  fi
}
if [ "${1:-}" = youtube-actions ]; then
  shift
  youtube_actions "$@"
  exit
fi

# replace_youtube FILE: config from stdin with the YouTube actions taken from FILE.
replace_youtube() {
  awk -v file="$1" '
    /^--name=Youtube$/ { p = 1 }
    /^--new/ { if (p) while ((getline line < file) > 0) print line; p = 0 }
    !(p && /^--(payload|lua-desync)=/)'
}

# add_video STRATEGIES_DIR EXTRA_FILE LUA_DIR VIDEO TMP_FILE: config from stdin with
# profiles for video servers before all others. Fails on an unknown technique.
add_video() {
  : > "$5"
  for item in $(echo "$4" | tr ',' ' '); do
    actions=$(youtube_actions "$1" "$2" "${item#*=}")
    [ -n "$actions" ] || { echo "no such technique: ${item#*=}" >&2; return 1; }
    echo "--name=Video"
    echo "--filter-tcp=443"
    case "${item%%=*}" in
      *[!0-9./+]*) echo "--hostlist-domains=${item%%=*}" ;;
      *) echo "--ipset-ip=$(echo "${item%%=*}" | tr '+' ',')" ;;
    esac
    printf '%s\n--new\n' "$actions"
  done > "$5" || return 1
  awk -v file="$5" -v lua="$3" '
    /^--template/ && !init {
      init = 1
      print "--lua-init=@\"" lua "/wssize-compensate.lua\""
      print "--lua-init=@\"" lua "/utunws-window.lua\""
    }
    /^--name=/ && !done { done = 1; while ((getline line < file) > 0) print line }
    1'
}

# render TEMPLATE LUA_DIR LISTS_DIR IPSET_FILE: engine config on stdout, needs no root.
# YouTube WS is left out: it needs incoming packets, which do not come through utun.
render() {
  sed -e '/^@YTWS_/d' \
    -e 's|^--hostlist="@LISTS@/list-google.txt"$|& --hostlist="@LISTS@/list-google-mac.txt"|' \
    -e "s|@LUA@|$2|g" -e "s|@LISTS@|$3|g" -e "s|@IPSET@|$4|g" "$1"
}
if [ "${1:-}" = render ]; then
  shift
  render "$@"
  exit
fi

[ "$(id -u)" = 0 ] || fail "root is required"

# With TSO the kernel hands pf one packet larger than MTU and leaves cutting to the network
# card. Such a packet does not survive the way through utun: a browser-sized TLS hello
# passes unprocessed. So TSO is off while the engine works.
TSO_FILE=/var/run/zapret-macos-easy-tso
tso_off() {
  [ -e "$TSO_FILE" ] || sysctl -n net.inet.tcp.tso > "$TSO_FILE"
  sysctl -w net.inet.tcp.tso=0 >/dev/null
}
tso_restore() {
  [ -e "$TSO_FILE" ] || return 0
  case "$(cat "$TSO_FILE")" in
    0) ;;
    *) sysctl -w net.inet.tcp.tso=1 >/dev/null ;;
  esac
  rm -f "$TSO_FILE"
}

clear_rules() { pfctl -a "$ANCHOR" -F all >/dev/null 2>&1; }

stop_engine() {
  [ -n "$ENGINE_PID" ] || return 0
  kill "$ENGINE_PID" 2>/dev/null
  i=0
  while kill -0 "$ENGINE_PID" 2>/dev/null && [ "$i" -lt 20 ]; do
    i=$((i + 1))
    sleep 0.1
  done
  kill -9 "$ENGINE_PID" 2>/dev/null
  wait "$ENGINE_PID" 2>/dev/null
  ENGINE_PID=
}

default_route() {
  route -n get default 2>/dev/null | awk '/interface:/{i=$2} /gateway:/{g=$2} END{if (i && g) print i, g}'
}

# --- supervisor ---

# First the rules, then the engine: without the engine redirected packets are lost.
cleanup() {
  trap - EXIT INT TERM HUP
  clear_rules
  stop_engine
  tso_restore
  [ -z "$TOKEN" ] || pfctl -X "$TOKEN" >/dev/null 2>&1
  rm -f "$RUN/ready" "$RUN/engine.pid" "$RUN/supervisor.pid" "$RUN/pf.token"
}

# Returns 0 when the network changed, 1 on failure.
run_once() {
  route=$(default_route)
  [ -n "$route" ] || { echo "no default route, waiting"; sleep 3; return 0; }
  iface=${route%% *}
  gateway=${route#* }
  case "$iface" in
    en*) ;;
    *) echo "default route goes through $iface (VPN?), waiting"; sleep 3; return 0 ;;
  esac
  ping -c 1 -t 1 "$gateway" >/dev/null 2>&1
  mac=$(arp -n "$gateway" 2>/dev/null | awk '/ at /{print $4; exit}')
  case "$mac" in
    *:*:*:*:*:*) ;;
    *) echo "no MAC address for gateway $gateway, waiting"; sleep 3; return 0 ;;
  esac
  ifconfig "$UTUN" >/dev/null 2>&1 && { echo "$UTUN is already in use"; return 1; }

  # The engine gives up root by itself once utun and BPF are open
  ZAPRET_IFACE="$iface" ZAPRET_GATEWAY_MAC="$mac" ZAPRET_GATEWAY6_MAC='' \
    ZAPRET_UTUN_UNIT=$((${UTUN#utun} + 1)) "$RUN/bin/utunws" "@$RUN/engine.conf" &
  ENGINE_PID=$!
  echo "$ENGINE_PID" > "$RUN/engine.pid"
  i=0
  while ! ifconfig "$UTUN" >/dev/null 2>&1; do
    i=$((i + 1))
    if ! kill -0 "$ENGINE_PID" 2>/dev/null || [ "$i" -gt 50 ]; then
      echo "the engine did not create $UTUN"
      return 1
    fi
    sleep 0.1
  done
  ifconfig "$UTUN" 10.77.9.1 10.77.9.2 netmask 255.255.255.255 up || return 1
  sleep 0.3  # utun appears before the engine has loaded lists and Lua
  kill -0 "$ENGINE_PID" 2>/dev/null || { echo "the engine exited"; return 1; }

  # "on $iface": traffic that goes into a VPN interface is left alone.
  # The engine sends frames through BPF, past pf, so they do not come back here.
  {
    echo 'table <local> const { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 }'
    echo "pass out quick on $iface route-to ($UTUN 10.77.9.2) inet proto tcp from any to ! <local> port {80,443,2053,2083,2087,2096,8443} user { >root } flags any $PF_STATE state"
    echo "pass out quick on $iface route-to ($UTUN 10.77.9.2) inet proto udp from any to ! <local> port {443,19294:19344,50000:50100} user { >root } no state"
  } > "$RUN/pf.rules"
  pfctl -a "$ANCHOR" -f "$RUN/pf.rules" 2>"$RUN/pf.err" || { cat "$RUN/pf.err"; return 1; }
  echo "ready: $iface, gateway $gateway"
  : > "$RUN/ready"

  while [ "$(default_route)" = "$route" ]; do
    kill -0 "$ENGINE_PID" 2>/dev/null || { echo "the engine exited"; return 1; }
    sleep 1
  done
  echo "network changed, restarting"
  return 0
}

supervise() {
  PF_STATE=$1
  trap cleanup EXIT
  trap 'exit 0' INT TERM HUP
  echo $$ > "$RUN/supervisor.pid"
  TOKEN=$(pfctl -E 2>&1 | awk '/Token :/{print $3}')
  [ -n "$TOKEN" ] || fail "could not enable pf"
  echo "$TOKEN" > "$RUN/pf.token"
  tso_off || fail "could not turn TSO off"
  while run_once; do
    clear_rules
    stop_engine
  done
  exit 1
}

# --- commands ---

do_stop() {
  pid=$(cat "$RUN/supervisor.pid" 2>/dev/null)
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null
    i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 80 ]; do
      i=$((i + 1))
      sleep 0.1
    done
    kill -9 "$pid" 2>/dev/null
  fi
  # Normally the supervisor has cleaned up; the rest is for when it was killed
  clear_rules
  tso_restore
  pid=$(cat "$RUN/engine.pid" 2>/dev/null)
  [ -z "$pid" ] || kill -9 "$pid" 2>/dev/null
  token=$(cat "$RUN/pf.token" 2>/dev/null)
  [ -z "$token" ] || pfctl -X "$token" >/dev/null 2>&1
  rm -rf "$RUN"
}

# Fills $RUN. Same arguments as start.
prepare() {
  [ "$#" -eq 5 ] || [ "$#" -eq 7 ] || fail "usage: start ENGINE_DIR LISTS_DIR STRATEGY IPSET_MODE PF_STATE [YOUTUBE VIDEO]"
  engine=$1 lists=$2 strategy=$3 mode=$4 state=$5 youtube=${6:-} video=${7:-}
  extra="$(dirname "$0")/utunws-youtube.txt"
  case "$strategy" in *[!a-z0-9-]*|'') fail "bad strategy name" ;; esac
  case "$youtube" in *[!a-z0-9-]*) fail "bad YouTube technique name" ;; esac
  case "$video" in *[!A-Za-z0-9.,=/+-]*) fail "bad list of video servers" ;; esac
  case "$state" in keep|no) ;; *) fail "bad pf state" ;; esac
  template="$engine/strategies/$strategy.conf.in"
  [ -f "$template" ] || fail "no such strategy: $strategy"
  case "$mode" in
    none|any) ipset="$RUN/ipset-$mode.txt" ;;
    loaded) ipset="$RUN/lists/ipset-all.txt" ;;
    *) fail "bad ipset mode" ;;
  esac
  pfctl -sr 2>/dev/null | grep -Fq 'anchor "com.apple/*"' || fail "pf has no com.apple/* anchor (custom /etc/pf.conf?)"

  unload_service
  do_stop
  mkdir "$RUN" "$RUN/lists" || fail "could not create $RUN"
  cp -R "$engine/bin" "$engine/lua" "$RUN/" &&
    cp "$engine/ipset-none.txt" "$engine/ipset-any.txt" "$RUN/" &&
    cp "$lists"/*.txt "$RUN/lists/" &&
    cp "$0" "$RUN/root.sh" || fail "could not copy files"
  chown -R root:wheel "$RUN"
  chmod -R u=rwX,go=rX "$RUN"
  render "$template" "$RUN/lua" "$RUN/lists" "$ipset" > "$RUN/engine.conf" || fail "could not write the config"
  if [ -n "$youtube" ]; then
    youtube_actions "$engine/strategies" "$extra" "$youtube" > "$RUN/youtube.conf"
    [ -s "$RUN/youtube.conf" ] || { rm -rf "$RUN"; fail "no such YouTube technique: $youtube"; }
    mv "$RUN/engine.conf" "$RUN/engine.base"
    replace_youtube "$RUN/youtube.conf" < "$RUN/engine.base" > "$RUN/engine.conf"
  fi
  if [ -n "$video" ]; then
    cp "$(dirname "$0")/utunws-window.lua" "$RUN/lua/"
    chmod 644 "$RUN/lua/utunws-window.lua"
    mv "$RUN/engine.conf" "$RUN/engine.base"
    if ! add_video "$engine/strategies" "$extra" "$RUN/lua" "$video" "$RUN/video.conf" < "$RUN/engine.base" > "$RUN/engine.conf"; then
      rm -rf "$RUN"
      exit 1
    fi
  fi
  echo "$strategy $mode $state${youtube:+ youtube=$youtube}${video:+ video=$video}" > "$RUN/info"
}

wait_ready() {
  i=0
  while [ ! -e "$RUN/ready" ]; do
    i=$((i + 1))
    [ "$i" -le 120 ] || return 1
    [ -z "${1:-}" ] || kill -0 "$1" 2>/dev/null || return 1
    sleep 0.1
  done
}

do_start() {
  prepare "$@"
  nohup sh "$RUN/root.sh" supervise "$state" </dev/null >"$RUN/log" 2>&1 &
  if ! wait_ready $!; then
    tail -n 5 "$RUN/log" >&2
    do_stop
    fail "did not start"
  fi
}

# --- service ---

# launchd would start the engine again right after it is stopped
unload_service() {
  [ -z "${BOOT:-}" ] || return 0
  launchctl bootout "system/$LABEL" >/dev/null 2>&1
  return 0
}

do_uninstall() {
  unload_service
  do_stop
  rm -f "$PLIST" "$BOOT_LOG"
  rm -rf "$SERVICE"
}

do_install() {
  prepare "$@"  # checks the arguments
  do_stop
  rm -rf "$SERVICE"
  mkdir -p "$SERVICE/engine" "$SERVICE/lists" &&
    cp -R "$1/bin" "$1/lua" "$1/strategies" "$1/ipset-none.txt" "$1/ipset-any.txt" "$SERVICE/engine/" &&
    cp "$2"/*.txt "$SERVICE/lists/" &&
    cp "$0" "$SERVICE/utunws-root.sh" &&
    cp "$(dirname "$0")/utunws-youtube.txt" "$(dirname "$0")/utunws-window.lua" "$SERVICE/" &&
    printf '%s\n' "$3" "$4" "$5" "${6:-}" "${7:-}" > "$SERVICE/args" &&
    cat > "$PLIST" <<PLIST_END || { do_uninstall; fail "could not install the service"; }
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string>
    <string>$SERVICE/utunws-root.sh</string>
    <string>boot</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
</dict>
</plist>
PLIST_END
  chown -R root:wheel "$SERVICE" "$PLIST"
  chmod -R u=rwX,go=rX "$SERVICE"
  chmod 644 "$PLIST"
  launchctl enable "system/$LABEL"
  # Right after bootout launchd may refuse for a moment
  i=0
  until launchctl bootstrap system "$PLIST" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -lt 10 ] || { do_uninstall; fail "launchd did not accept the service"; }
    sleep 0.5
  done
  if ! wait_ready; then
    cat "$BOOT_LOG" "$RUN/log" 2>/dev/null | tail -n 5 >&2
    do_uninstall
    fail "the service did not start"
  fi
}

do_boot() {
  BOOT=1
  exec 2>"$BOOT_LOG"
  {
    read -r strategy
    read -r mode
    read -r state
    read -r youtube
    read -r video
  } < "$SERVICE/args" || fail "no saved arguments"
  prepare "$SERVICE/engine" "$SERVICE/lists" "$strategy" "$mode" "$state" "$youtube" "$video"
  exec sh "$RUN/root.sh" supervise "$state" </dev/null >"$RUN/log" 2>&1
}

command=${1:-}
[ "$#" -eq 0 ] || shift
case "$command" in
  start) do_start "$@" ;;
  stop) unload_service; do_stop ;;
  install) do_install "$@" ;;
  uninstall) do_uninstall ;;
  boot) do_boot ;;
  supervise) supervise "$@" ;;
  *) fail "usage: start|stop|install|uninstall" ;;
esac
