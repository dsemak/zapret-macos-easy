# Shared library for zapret-macos-easy. Source from zsh entry scripts after setting ZAPRET_ROOT.
emulate -L zsh
setopt errexit pipefail

if [[ -z "${ZAPRET_ROOT:-}" ]]; then
  print -u2 "ZAPRET_ROOT is not set"
  return 1
fi

ZAPRET_ROOT="${ZAPRET_ROOT:A}"
UTILS_DIR="$ZAPRET_ROOT/utils"
LISTS_DIR="$ZAPRET_ROOT/lists"
BIN_DIR="$ZAPRET_ROOT/bin"
SRC_DIR="$ZAPRET_ROOT/src/zapret"
CONFIG_FILE="$ZAPRET_ROOT/config.conf"
STRATEGIES_FILE="$UTILS_DIR/strategies.conf"
VERSION_FILE="$ZAPRET_ROOT/VERSION"

DATA_DIR="${HOME}/Library/Application Support/zapret-macos-easy"
STATE_FILE="$DATA_DIR/state.conf"
PAC_FILE="$DATA_DIR/zapret.pac"
PAC_PID_FILE="$DATA_DIR/pac-server.pid"
PAC_HTTP_PORT=9877
PID_FILE="$DATA_DIR/tpws.pid"
LOG_FILE="$DATA_DIR/tpws.log"
IP_CACHE="$DATA_DIR/quic-ips.txt"
SERVICE_LAUNCHER="$DATA_DIR/tpws-launch.sh"
SERVICE_ROOT_FILE="$DATA_DIR/zapret-root"
SERVICE_BUNDLE="$DATA_DIR/bundle"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/com.zapret-macos-easy.service.plist"
LAUNCH_LABEL="com.zapret-macos-easy.service"
UTUNWS_RUN="/var/run/zapret-macos-easy-utunws"
UTUNWS_PLIST="/Library/LaunchDaemons/com.zapret-macos-easy.utunws.plist"
HOSTS_MARK_BEGIN="# >>> zapret-macos-easy"
HOSTS_MARK_END="# <<< zapret-macos-easy"
# /etc/pf.conf evaluates only com.apple/* anchors, rules in any other are never used
PF_ANCHOR="com.apple/zapret-macos-easy"

FLOWSEAL_RAW="https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main"
ZAPRET_GIT="https://github.com/bol-van/zapret.git"

autoload -Uz colors && colors

info()  { print -r -- "${fg[green]}[+]${reset_color} $*"; }
warn()  { print -r -- "${fg[yellow]}[!]${reset_color} $*"; }
err()   { print -r -- "${fg[red]}[x]${reset_color} $*" >&2; }
title() { print -r -- "${fg[cyan]}$*${reset_color}"; }

source "$UTILS_DIR/i18n.sh"

ensure_dirs() {
  mkdir -p "$BIN_DIR" "$DATA_DIR" "$LISTS_DIR" "$ZAPRET_ROOT/src"
}

load_defaults() {
  SOCKS_PORT=9876
  PAC_HTTP_PORT=9877
  PROXY_MODE=pac
  BLOCK_QUIC=1
  AUTO_UPDATE=1
  ENGINE=tpws
  CURRENT_STRATEGY="general"
  UTUNWS_STRATEGY="general"
  IPSET_MODE=none
  MAXCONN=4096
  LANGUAGE=""
}

load_file_kv() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == \#* || -z "${line// /}" ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    key="${key// /}"
    case "$key" in
      SOCKS_PORT|PAC_HTTP_PORT|PROXY_MODE|BLOCK_QUIC|AUTO_UPDATE|ENGINE|CURRENT_STRATEGY|UTUNWS_STRATEGY|IPSET_MODE|MAXCONN|LANGUAGE)
        typeset -g "$key=$val"
        ;;
    esac
  done < "$file"
}

load_config() {
  load_defaults
  load_file_kv "$CONFIG_FILE"
  load_file_kv "$STATE_FILE"
  [[ -n "${LANGUAGE:-}" ]] && normalize_language
  [[ -f "$VERSION_FILE" ]] && LOCAL_VERSION="$(<"$VERSION_FILE")" || LOCAL_VERSION="0.0.0"
  LOCAL_VERSION="${LOCAL_VERSION%%$'\n'}"
}

save_state() {
  ensure_dirs
  cat > "$STATE_FILE" <<EOF
ENGINE=$ENGINE
CURRENT_STRATEGY=$CURRENT_STRATEGY
UTUNWS_STRATEGY=$UTUNWS_STRATEGY
PROXY_MODE=$PROXY_MODE
BLOCK_QUIC=$BLOCK_QUIC
AUTO_UPDATE=$AUTO_UPDATE
IPSET_MODE=$IPSET_MODE
SOCKS_PORT=$SOCKS_PORT
LANGUAGE=${LANGUAGE:-}
EOF
}

ensure_user_lists() {
  [[ -f "$LISTS_DIR/list-general-user.txt" ]] || cat > "$LISTS_DIR/list-general-user.txt" <<'EOF'
# User domains for DPI bypass (one per line). Subdomains are included automatically.
# domain.example.abc
EOF
  [[ -f "$LISTS_DIR/list-exclude-user.txt" ]] || cat > "$LISTS_DIR/list-exclude-user.txt" <<'EOF'
# Domains to never tamper (one per line).
# domain.example.abc
EOF
  [[ -f "$LISTS_DIR/ipset-exclude-user.txt" ]] || print -r -- "203.0.113.113/32" > "$LISTS_DIR/ipset-exclude-user.txt"
  [[ -f "$LISTS_DIR/ipset-all.txt" ]] || print -r -- "203.0.113.113/32" > "$LISTS_DIR/ipset-all.txt"
}

need_sudo() {
  if [[ $EUID -eq 0 ]]; then
    return 0
  fi
  if sudo -n true 2>/dev/null; then
    return 0
  fi
  print -r -- "$(_ need_admin)"
  sudo -v || return 1
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

macos_version() {
  sw_vers -productVersion
}

network_services() {
  networksetup -listallnetworkservices 2>/dev/null | awk 'NR>1 && $0 !~ /^\*/ {print}'
}

# --- strategies ---

strategy_line() {
  local name="$1"
  awk -F'|' -v n="$name" '$1==n {print; exit}' "$STRATEGIES_FILE"
}

strategy_flags() {
  local flags
  flags="$(awk -F'|' -v n="$1" '$1==n {print $2; exit}' "$STRATEGIES_FILE")"
  [[ -n "$flags" ]] || return 1
  printf '%s\n' "$flags"
}

strategy_desc() {
  local field=3
  [[ "${LANGUAGE:-en}" == "ru" ]] && field=4
  awk -F'|' -v n="$1" -v f="$field" '
    $1==n {
      if (f==4 && NF>=4 && $4!="") print $4
      else print $3
      exit
    }
  ' "$STRATEGIES_FILE"
}

list_strategy_names() {
  awk -F'|' '/^[^#]/ && NF>=3 {print $1}' "$STRATEGIES_FILE"
}

# --- build ---

ensure_xcode() {
  if xcode-select -p >/dev/null 2>&1; then
    return 0
  fi
  warn "$(_ xcode_missing)"
  xcode-select --install 2>/dev/null || true
  err "$(_ xcode_retry)"
  return 1
}

build_tpws() {
  ensure_dirs
  ensure_xcode
  have_cmd git || { err "$(_ need_git)"; return 1; }
  have_cmd make || { err "$(_ need_make)"; return 1; }

  if [[ ! -d "$SRC_DIR/.git" ]]; then
    info "$(_ cloning_zapret)"
    rm -rf "$SRC_DIR"
    git clone --depth 1 "$ZAPRET_GIT" "$SRC_DIR"
  else
    info "$(_ updating_zapret)"
    git -C "$SRC_DIR" fetch --depth 1 origin master
    git -C "$SRC_DIR" reset --hard origin/master
  fi

  info "$(_ building_tpws)"
  make -C "$SRC_DIR" mac

  local built=""
  if [[ -x "$SRC_DIR/binaries/my/tpws" ]]; then
    built="$SRC_DIR/binaries/my/tpws"
  elif [[ -x "$SRC_DIR/tpws/tpws" ]]; then
    built="$SRC_DIR/tpws/tpws"
  else
    err "$(_ tpws_build_fail)"
    return 1
  fi
  cp -f "$built" "$BIN_DIR/tpws"
  chmod +x "$BIN_DIR/tpws"
  info "tpws: $("$BIN_DIR/tpws" --version 2>/dev/null | head -n 1 || echo "$BIN_DIR/tpws")"
}

ensure_tpws() {
  ensure_dirs
  if [[ -x "$BIN_DIR/tpws" ]]; then
    return 0
  fi
  info "$(_ tpws_missing_build)"
  build_tpws
}

# --- process ---

tpws_pid() {
  if [[ -f "$PID_FILE" ]]; then
    local pid
    pid="$(<"$PID_FILE")"
    pid="${pid//$'\n'/}"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      print -r -- "$pid"
      return 0
    fi
  fi
  local pid
  pid="$(pgrep -f "$BIN_DIR/tpws" 2>/dev/null | head -n 1 || true)"
  if [[ -n "$pid" ]]; then
    print -r -- "$pid"
    return 0
  fi
  pid="$(pgrep -f "$SERVICE_BUNDLE/bin/tpws" 2>/dev/null | head -n 1 || true)"
  if [[ -n "$pid" ]]; then
    print -r -- "$pid"
    return 0
  fi
  pgrep -f '/zapret-macos-easy/.*/tpws' 2>/dev/null | head -n 1
}

is_running() {
  local pid
  pid="$(tpws_pid || true)"
  [[ -n "$pid" ]]
}

utunws_running() { [[ -e "$UTUNWS_RUN/ready" ]]; }

utunws_installed() { [[ -f "$UTUNWS_PLIST" ]]; }

stop_pac_server() {
  local pid
  if [[ -f "$PAC_PID_FILE" ]]; then
    pid="$(<"$PAC_PID_FILE")"
    pid="${pid//$'\n'/}"
    if [[ -n "$pid" ]]; then
      kill "$pid" 2>/dev/null || true
      kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$PAC_PID_FILE"
  fi
  pkill -f "$UTILS_DIR/pac-server.py" 2>/dev/null || true
}

start_pac_server() {
  stop_pac_server
  generate_pac
  # &! = background + disown (otherwise pac dies with the shell)
  nohup python3 "$UTILS_DIR/pac-server.py" --pac "$PAC_FILE" --port "$PAC_HTTP_PORT" \
    >/dev/null 2>&1 &!
  print -r -- $! > "$PAC_PID_FILE"
  sleep 0.3
  if ! lsof -nP -iTCP:"$PAC_HTTP_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    warn "$(_ pac_server_fail "$PAC_HTTP_PORT")"
  else
    info "PAC: http://127.0.0.1:${PAC_HTTP_PORT}/zapret.pac"
  fi
}

port_listener() {
  # "command pid" holding SOCKS_PORT, or empty.
  lsof -nP -iTCP:"$SOCKS_PORT" -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $1, $2; exit}'
}

stop_legacy_zapret() {
  # Older sibling project "zapret-macos" uses the same default SOCKS/PAC ports.
  local touched=0
  if pgrep -f '/zapret-macos/bin/tpws' >/dev/null 2>&1 \
    || pgrep -f '/zapret-macos/utils/pac-server.py' >/dev/null 2>&1; then
    info "$(_ stopping_legacy_zapret)"
    pkill -TERM -f '/zapret-macos/bin/tpws' 2>/dev/null || true
    pkill -TERM -f '/zapret-macos/utils/pac-server.py' 2>/dev/null || true
    sleep 0.2
    pkill -9 -f '/zapret-macos/bin/tpws' 2>/dev/null || true
    pkill -9 -f '/zapret-macos/utils/pac-server.py' 2>/dev/null || true
    rm -f "${HOME}/Library/Application Support/zapret-macos/tpws.pid" \
          "${HOME}/Library/Application Support/zapret-macos/pac-server.pid" 2>/dev/null || true
    touched=1
  fi

  local legacy_label="com.zapret-macos.service"
  if launchctl print "gui/$(id -u)/$legacy_label" >/dev/null 2>&1; then
    info "$(_ unloading_legacy_agent "$legacy_label")"
    launchctl bootout "gui/$(id -u)/$legacy_label" >/dev/null 2>&1 || true
    rm -f "$HOME/Library/LaunchAgents/${legacy_label}.plist" 2>/dev/null || true
    touched=1
  fi

  [[ "$touched" -eq 1 ]]
}

free_socks_port() {
  # Stop our process, legacy zapret-macos, then any leftover tpws on SOCKS_PORT.
  stop_legacy_zapret || true

  local pid cmd
  local -a pids
  pids=("${(@f)$(lsof -nP -iTCP:"$SOCKS_PORT" -sTCP:LISTEN -t 2>/dev/null || true)}")
  for pid in "${pids[@]}"; do
    [[ -n "$pid" ]] || continue
    cmd="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
    cmd="${cmd##*/}"
    if [[ "$cmd" == "tpws" ]]; then
      info "$(_ stopping_port_tpws "$SOCKS_PORT" "$pid")"
      kill "$pid" 2>/dev/null || true
      sleep 0.1
      kill -9 "$pid" 2>/dev/null || true
    fi
  done

  local i
  for i in {1..30}; do
    if ! lsof -nP -iTCP:"$SOCKS_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.1
  done

  local holder
  holder="$(port_listener || true)"
  if [[ -n "$holder" ]]; then
    err "$(_ port_in_use "$SOCKS_PORT" "$holder")"
    return 1
  fi
}

stop_tpws() {
  local pid
  pid="$(tpws_pid || true)"
  if [[ -n "$pid" ]]; then
    info "$(_ stopping_tpws "$pid")"
    kill "$pid" 2>/dev/null || true
    local i
    for i in {1..30}; do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
    done
    kill -9 "$pid" 2>/dev/null || true
  fi
  pkill -9 -f "$BIN_DIR/tpws" 2>/dev/null || true
  pkill -9 -f "$SERVICE_BUNDLE/bin/tpws" 2>/dev/null || true
  pkill -9 -f '/zapret-macos-easy/bin/tpws' 2>/dev/null || true
  pkill -9 -f '/zapret-macos-easy/bundle/bin/tpws' 2>/dev/null || true
  rm -f "$PID_FILE"
  free_socks_port || true
}

# Fills $reply with tpws profiles for the given strategy flags.
# A single profile needs both the hostlist and the ipset to match, so IPSet goes
# to its own profile: it catches hosts that are not in the domain lists.
tpws_filter_args() {
  local flags="$1"
  local ports=80,443,2053,2083,2087,2096,8443
  local -a exclude
  exclude=(
    --hostlist-exclude="$LISTS_DIR/list-exclude.txt"
    --hostlist-exclude="$LISTS_DIR/list-exclude-user.txt"
    --ipset-exclude="$LISTS_DIR/ipset-exclude.txt"
    --ipset-exclude="$LISTS_DIR/ipset-exclude-user.txt"
  )
  reply=(
    --filter-tcp="$ports"
    --hostlist="$LISTS_DIR/list-google.txt"
    --hostlist="$LISTS_DIR/list-google-mac.txt"
    --hostlist="$LISTS_DIR/list-general.txt"
    --hostlist="$LISTS_DIR/list-general-user.txt"
    "${exclude[@]}"
    ${=flags}
  )
  case "$IPSET_MODE" in
    loaded) reply+=(--new --filter-tcp="$ports" --ipset="$LISTS_DIR/ipset-all.txt" "${exclude[@]}" ${=flags}) ;;
    any)    reply+=(--new --filter-tcp="$ports" "${exclude[@]}" ${=flags}) ;;
  esac
}

start_tpws() {
  local strategy="${1:-$CURRENT_STRATEGY}"
  ensure_user_lists
  ensure_tpws
  stop_tpws
  free_socks_port || return 1

  local flags
  flags="$(strategy_flags "$strategy")" || return 1
  CURRENT_STRATEGY="$strategy"
  save_state

  mkdir -p "$DATA_DIR"
  : > "$LOG_FILE"

  info "$(_ strategy_label "$strategy")"
  info "$(_ tpws_flags "$flags")"
  info "$(_ socks_listen "$SOCKS_PORT")"

  local -a argv
  argv=(
    "$BIN_DIR/tpws"
    --daemon
    --bind-addr=127.0.0.1
    --port="$SOCKS_PORT"
    --socks
    --maxconn="$MAXCONN"
    --pidfile="$PID_FILE"
  )
  tpws_filter_args "$flags"
  argv+=("${reply[@]}")

  if ! "${argv[@]}" >>"$LOG_FILE" 2>&1; then
    err "$(_ tpws_start_fail "$LOG_FILE")"
    tail -n 30 "$LOG_FILE" || true
    return 1
  fi

  sleep 0.3
  if ! is_running; then
    err "$(_ tpws_not_started "$LOG_FILE")"
    tail -n 30 "$LOG_FILE" || true
    return 1
  fi
  info "$(_ tpws_started "$(tpws_pid)")"
}

# --- checks ---

# Load a page, ignoring ~/.curlrc and proxy variables. Args: url, curl options.
# Prints the HTTP code; fails if the page did not load fully (a 200 may still freeze halfway).
http_check() {
  local url="$1" code rc=0
  shift
  code="$(curl -q -s -o /dev/null -w '%{http_code}' --connect-timeout 8 --max-time 15 \
    -A 'Mozilla/5.0' "$@" "$url" 2>/dev/null)" || rc=$?
  code="${code:-000}"
  (( rc == 0 )) || [[ "$code" == 000 ]] || code+=" $(_ check_partial)"
  print -r -- "$code"
  return $rc
}

# --- test instance ---

# Separate tpws on a spare port: does not touch the running bypass, needs no sudo.
# Tampers everything it gets, so lists do not affect the result.
# Usage: start_test_tpws "strategy"; sets TEST_PORT and TEST_PID.
start_test_tpws() {
  local flags i
  flags="$(strategy_flags "$1")" || return 1
  TEST_PORT=$((SOCKS_PORT + 100))
  while lsof -nP -iTCP:"$TEST_PORT" -sTCP:LISTEN >/dev/null 2>&1; do
    TEST_PORT=$((TEST_PORT + 1))
  done
  "$BIN_DIR/tpws" --bind-addr=127.0.0.1 --port="$TEST_PORT" --socks --maxconn=512 \
    ${=flags} >/dev/null 2>&1 &
  TEST_PID=$!
  for i in {1..30}; do
    kill -0 "$TEST_PID" 2>/dev/null || return 1
    lsof -nP -a -p "$TEST_PID" -iTCP:"$TEST_PORT" -sTCP:LISTEN >/dev/null 2>&1 && return 0
    sleep 0.1
  done
  stop_test_tpws
  return 1
}

stop_test_tpws() {
  [[ -n "${TEST_PID:-}" ]] || return 0
  kill "$TEST_PID" 2>/dev/null || true
  wait "$TEST_PID" 2>/dev/null || true
  TEST_PID=""
}

# --- PAC / proxy ---

collect_domains() {
  local f domain
  for f in "$LISTS_DIR/list-google.txt" "$LISTS_DIR/list-google-mac.txt" "$LISTS_DIR/list-general.txt" "$LISTS_DIR/list-general-user.txt"; do
    [[ -f "$f" ]] || continue
    while IFS= read -r domain || [[ -n "$domain" ]]; do
      domain="${domain%%#*}"
      domain="${domain// /}"
      [[ -z "$domain" ]] && continue
      print -r -- "$domain"
    done < "$f"
  done | awk 'NF && !seen[$0]++'
}

collect_exclude_domains() {
  local f domain
  for f in "$LISTS_DIR/list-exclude.txt" "$LISTS_DIR/list-exclude-user.txt"; do
    [[ -f "$f" ]] || continue
    while IFS= read -r domain || [[ -n "$domain" ]]; do
      domain="${domain%%#*}"
      domain="${domain// /}"
      [[ -z "$domain" ]] && continue
      print -r -- "$domain"
    done < "$f"
  done | awk 'NF && !seen[$0]++'
}

js_string_array() {
  awk 'BEGIN{printf "["} {gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); printf "%s\"%s\"", (NR>1?", ":""), $0} END{printf "]"}'
}

generate_pac() {
  ensure_dirs
  local include exclude
  include="$(collect_domains | js_string_array)"
  exclude="$(collect_exclude_domains | js_string_array)"
  cat > "$PAC_FILE" <<EOF
function hostMatches(host, domain) {
  host = host.toLowerCase();
  domain = domain.toLowerCase();
  // "^domain" in lists means exact match, without subdomains
  if (domain.charAt(0) === "^") return host === domain.substring(1);
  if (host === domain) return true;
  if (host.length > domain.length && host.substring(host.length - domain.length - 1) === "." + domain) return true;
  return false;
}
function FindProxyForURL(url, host) {
  var socks = "SOCKS5 127.0.0.1:${SOCKS_PORT}; SOCKS 127.0.0.1:${SOCKS_PORT}; DIRECT";
  var exclude = ${exclude};
  var include = ${include};
  var i;
  for (i = 0; i < exclude.length; i++) {
    if (hostMatches(host, exclude[i])) return "DIRECT";
  }
  for (i = 0; i < include.length; i++) {
    if (hostMatches(host, include[i])) return socks;
  }
  return "DIRECT";
}
EOF
}

clear_proxy_on_service() {
  local svc="$1"
  networksetup -setautoproxystate "$svc" off >/dev/null 2>&1 || true
  networksetup -setsocksfirewallproxystate "$svc" off >/dev/null 2>&1 || true
}

apply_proxy() {
  local mode="${1:-$PROXY_MODE}"
  local svc
  need_sudo
  generate_pac
  case "$mode" in
    pac) start_pac_server ;;
    *)   stop_pac_server ;;
  esac
  while IFS= read -r svc; do
    [[ -z "$svc" ]] && continue
    clear_proxy_on_service "$svc"
    case "$mode" in
      pac)
        # Chrome ignores file:// PAC — serve over localhost HTTP
        local pac_url="http://127.0.0.1:${PAC_HTTP_PORT}/zapret.pac"
        sudo networksetup -setautoproxyurl "$svc" "$pac_url" >/dev/null 2>&1 || \
          networksetup -setautoproxyurl "$svc" "$pac_url" >/dev/null 2>&1 || true
        sudo networksetup -setautoproxystate "$svc" on >/dev/null 2>&1 || \
          networksetup -setautoproxystate "$svc" on >/dev/null 2>&1 || true
        ;;
      socks)
        sudo networksetup -setsocksfirewallproxy "$svc" 127.0.0.1 "$SOCKS_PORT" >/dev/null 2>&1 || \
          networksetup -setsocksfirewallproxy "$svc" 127.0.0.1 "$SOCKS_PORT" >/dev/null 2>&1 || true
        sudo networksetup -setsocksfirewallproxystate "$svc" on >/dev/null 2>&1 || \
          networksetup -setsocksfirewallproxystate "$svc" on >/dev/null 2>&1 || true
        ;;
      off)
        ;;
    esac
  done < <(network_services)
  PROXY_MODE="$mode"
  save_state
  case "$mode" in
    pac)   info "$(_ proxy_pac "$PAC_HTTP_PORT" "$SOCKS_PORT")" ;;
    socks) warn "$(_ proxy_socks "$SOCKS_PORT")" ;;
    off)   info "$(_ proxy_off "$SOCKS_PORT")" ;;
  esac
}

# Turn the proxy off but remember the chosen mode for the next start.
proxy_off() {
  local mode="$PROXY_MODE"
  apply_proxy off
  PROXY_MODE="$mode"
  save_state
}

# --- QUIC via PF ---

resolve_quic_ips() {
  python3 - "$LISTS_DIR/list-google.txt" "$LISTS_DIR/list-google-mac.txt" "$LISTS_DIR/list-general.txt" "$IP_CACHE" <<'PY'
import socket, sys, os
paths, out = sys.argv[1:-1], sys.argv[-1]
wanted_suffixes = (
    "youtube.com", "googlevideo.com", "ytimg.com", "ggpht.com",
    "youtu.be", "discord.com", "discordapp.com", "discord.gg",
    "discord.media", "discordapp.net",
)
hosts=set()
for path in paths:
    if not os.path.isfile(path):
        continue
    with open(path, encoding="utf-8", errors="ignore") as f:
        for line in f:
            h=line.split("#",1)[0].strip().lower()
            if not h:
                continue
            if any(h==s or h.endswith("."+s) for s in wanted_suffixes):
                hosts.add(h)
ips=set()
for h in sorted(hosts):
    try:
        for fam, _, _, _, sa in socket.getaddrinfo(h, 443, type=socket.SOCK_DGRAM):
            ip=sa[0]
            if ip:
                ips.add(ip)
    except Exception:
        pass
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as f:
    for ip in sorted(ips):
        f.write(ip+"\n")
print(len(ips))
PY
}

quic_disable() {
  sudo pfctl -a "$PF_ANCHOR" -F all >/dev/null 2>&1 || true
}

quic_enable() {
  [[ "$BLOCK_QUIC" = "1" ]] || return 0
  need_sudo
  info "$(_ quic_resolving)"
  local n
  n="$(resolve_quic_ips)"
  if [[ ! -s "$IP_CACHE" ]]; then
    warn "$(_ quic_resolve_fail)"
    return 0
  fi
  info "$(_ quic_addrs "$n")"
  local ipfile="/tmp/zapret-macos-easy-quic.txt"
  cp "$IP_CACHE" "$ipfile"
  local rules
  rules="$(mktemp)"
  cat > "$rules" <<EOF
table <zapret_quic> persist file "$ipfile"
block drop out quick proto udp to <zapret_quic> port 443
EOF
  sudo pfctl -e >/dev/null 2>&1 || true
  if ! sudo pfctl -a "$PF_ANCHOR" -f "$rules" >/dev/null 2>&1; then
    warn "$(_ pf_load_fail)"
  else
    info "$(_ pf_quic_ok)"
  fi
  rm -f "$rules"
}

# --- hosts ---

update_hosts() {
  need_sudo
  local tmp
  tmp="$(mktemp)"
  info "$(_ hosts_downloading)"
  if ! curl -fsSL "$FLOWSEAL_RAW/.service/hosts" -o "$tmp"; then
    err "$(_ hosts_download_fail)"
    rm -f "$tmp"
    return 1
  fi
  local out
  out="$(mktemp)"
  python3 - "$tmp" "$out" "$HOSTS_MARK_BEGIN" "$HOSTS_MARK_END" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
begin, end = sys.argv[3], sys.argv[4]
block = src.read_text(encoding="utf-8", errors="ignore").strip()
text = pathlib.Path("/etc/hosts").read_text(encoding="utf-8", errors="ignore")
chunk = f"{begin}\n{block}\n{end}\n"
if begin in text and end in text:
    pre, rest = text.split(begin, 1)
    _, post = rest.split(end, 1)
    text = pre.rstrip() + "\n\n" + chunk + post.lstrip("\n")
else:
    text = text.rstrip() + "\n\n" + chunk
if not text.endswith("\n"):
    text += "\n"
dst.write_text(text, encoding="utf-8")
PY
  sudo cp "$out" /etc/hosts
  rm -f "$tmp" "$out"
  dscacheutil -flushcache >/dev/null 2>&1 || true
  sudo killall -HUP mDNSResponder >/dev/null 2>&1 || true
  info "$(_ hosts_updated)"
}

# Download Flowseal files into lists/. Args: remote=local pairs. Nothing is replaced unless all succeed.
fetch_lists() {
  local tmp pair
  tmp="$(mktemp -d)"
  for pair in "$@"; do
    if ! curl -fsSL --connect-timeout 10 --max-time 60 "$FLOWSEAL_RAW/${pair%%=*}" -o "$tmp/${pair#*=}" \
      || [[ ! -s "$tmp/${pair#*=}" ]]; then
      rm -rf "$tmp"
      return 1
    fi
  done
  for pair in "$@"; do
    # cp keeps permissions of the existing file
    cp "$tmp/${pair#*=}" "$LISTS_DIR/${pair#*=}"
  done
  rm -rf "$tmp"
}

update_ipset() {
  info "$(_ ipset_downloading)"
  if fetch_lists .service/ipset-service.txt=ipset-all.txt; then
    info "$(_ ipset_updated)"
  else
    err "$(_ ipset_download_fail)"
    return 1
  fi
}

update_hostlists() {
  info "$(_ hostlists_updating)"
  if ! fetch_lists lists/list-general.txt=list-general.txt lists/list-google.txt=list-google.txt \
    lists/list-exclude.txt=list-exclude.txt lists/ipset-exclude.txt=ipset-exclude.txt; then
    err "$(_ hostlists_download_fail)"
    return 1
  fi
  info "$(_ hostlists_updated)"
}

# HTTPS targets from targets.txt into $targets ("name url"), number of checks into $total.
TRIES=2  # per target, to notice strategies that work only sometimes
load_https_targets() {
  local file="$UTILS_DIR/targets.txt"
  [[ -f "$file" ]] || { err "$(_ tests_no_targets "$file")"; return 1; }
  targets=("${(@f)$(sed -n 's/^\([A-Za-z0-9_]*\) *= *"\(https:[^"]*\)".*/\1 \2/p' "$file")}")
  total=$(( ${#targets} * TRIES ))
}

# Any HTTP code counts: the certificate is checked, so it came from the real site.
# The page has to load fully, a freeze halfway is a failure too.
# Args: name, url, curl options. Prints the name on failure.
probe_target() {
  local name="$1" url="$2"
  shift 2
  curl -q -s -o /dev/null --connect-timeout 3 --max-time 4 "$@" "$url" >/dev/null 2>&1 || print -r -- "$name"
}

# Sets $passed and $failed (names). Args: work directory, curl options.
probe_targets() {
  local work="$1" target i
  local -a pids
  shift
  rm -f "$work"/probe.*(N)
  for target in "${targets[@]}"; do
    for (( i = 0; i < TRIES; i++ )); do
      probe_target "${target%% *}" "${target#* }" "$@" > "$work/probe.${#pids}" &
      pids+=($!)
    done
  done
  wait "${pids[@]}" || true
  passed=$(( total - $(cat "$work"/probe.* | wc -l) ))
  failed="$(sort -u "$work"/probe.* | tr '\n' ' ')"
}

# --- launchd ---

sync_service_bundle() {
  ensure_dirs
  ensure_user_lists
  ensure_tpws
  mkdir -p "$SERVICE_BUNDLE/bin" "$SERVICE_BUNDLE/utils" "$SERVICE_BUNDLE/lists"
  cp -f "$BIN_DIR/tpws" "$SERVICE_BUNDLE/bin/tpws"
  chmod +x "$SERVICE_BUNDLE/bin/tpws"
  cp -f "$UTILS_DIR/lib.sh" "$UTILS_DIR/i18n.sh" "$UTILS_DIR/strategies.conf" \
        "$UTILS_DIR/tpws-launch.sh" "$UTILS_DIR/pac-server.py" \
        "$SERVICE_BUNDLE/utils/"
  cp -f "$LISTS_DIR"/*.txt "$SERVICE_BUNDLE/lists/" 2>/dev/null || true
  [[ -f "$CONFIG_FILE" ]] && cp -f "$CONFIG_FILE" "$SERVICE_BUNDLE/config.conf"
  [[ -f "$VERSION_FILE" ]] && cp -f "$VERSION_FILE" "$SERVICE_BUNDLE/VERSION"
  print -r -- "$SERVICE_BUNDLE" > "$SERVICE_ROOT_FILE"
}

write_service_launcher() {
  # LaunchAgent argv + sourced files must stay under Application Support (ASCII, TCC-safe).
  ensure_dirs
  sync_service_bundle
  cat > "$SERVICE_LAUNCHER" <<'EOF'
#!/bin/zsh
# ASCII-path LaunchAgent entry; runs the Application Support bundle (not ~/Documents).
emulate -L zsh
setopt errexit pipefail
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"
ROOT_FILE="${0:A:h}/zapret-root"
[[ -f "$ROOT_FILE" ]] || { print -u2 "zapret-root missing: $ROOT_FILE"; exit 1; }
export ZAPRET_ROOT="$(<"$ROOT_FILE")"
ZAPRET_ROOT="${ZAPRET_ROOT%%$'\n'}"
[[ -n "$ZAPRET_ROOT" && -d "$ZAPRET_ROOT" ]] || { print -u2 "invalid ZAPRET_ROOT: $ZAPRET_ROOT"; exit 1; }
source "$ZAPRET_ROOT/utils/tpws-launch.sh"
EOF
  chmod +x "$SERVICE_LAUNCHER"
}

write_launch_agent() {
  ensure_dirs
  write_service_launcher
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$LAUNCH_AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LAUNCH_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/zsh</string>
    <string>${SERVICE_LAUNCHER}</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>LANG</key>
    <string>en_US.UTF-8</string>
    <key>LC_ALL</key>
    <string>en_US.UTF-8</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>WorkingDirectory</key>
  <string>${DATA_DIR}</string>
  <key>StandardOutPath</key>
  <string>${LOG_FILE}</string>
  <key>StandardErrorPath</key>
  <string>${LOG_FILE}</string>
</dict>
</plist>
EOF
}

install_service() {
  if [[ "$ENGINE" == utunws ]]; then
    start_utunws install "${1:-}"
    return
  fi
  drop_utunws
  local strategy="${1:-$CURRENT_STRATEGY}"
  CURRENT_STRATEGY="$strategy"
  save_state
  ensure_tpws
  stop_tpws
  free_socks_port || return 1
  write_launch_agent
  launchctl bootout "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$LAUNCH_AGENT"
  launchctl enable "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
  launchctl kickstart -k "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
  sleep 0.4
  if ! is_running; then
    err "$(_ service_tpws_fail "$LOG_FILE")"
    return 1
  fi
  apply_proxy "$PROXY_MODE"
  [[ "$BLOCK_QUIC" = "1" ]] && quic_enable || true
  info "$(_ service_installed "$LAUNCH_LABEL" "$strategy")"
}

# Remove the tpws service, stop tpws and turn off everything that sends traffic to it.
drop_tpws() {
  launchctl bootout "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
  rm -f "$LAUNCH_AGENT" "$SERVICE_LAUNCHER" "$SERVICE_ROOT_FILE"
  rm -rf "$SERVICE_BUNDLE"
  stop_tpws
  stop_pac_server
  proxy_off
  quic_disable
}

tpws_in_use() {
  is_running || service_loaded || [[ -f "$LAUNCH_AGENT" ]] || proxy_is_on
}

proxy_is_on() {
  local settings
  settings="$(scutil --proxy)"
  [[ "$settings" == *"127.0.0.1:$PAC_HTTP_PORT/"* ]] ||
    [[ "$settings" == *"SOCKSEnable : 1"* && "$settings" == *"SOCKSPort : $SOCKS_PORT"* ]]
}

drop_utunws() {
  if utunws_installed; then
    "$UTILS_DIR/utunws.sh" uninstall
  elif utunws_running; then
    "$UTILS_DIR/utunws.sh" stop
  fi
}

# tpws goes away only after utunws has started, so a failure leaves everything as it was.
# Args: start, restart or install; strategy.
start_utunws() {
  local strategy="${2:-$UTUNWS_STRATEGY}"
  UTUNWS_QUIET_PROXY=1 "$UTILS_DIR/utunws.sh" "$1" "$strategy" "$IPSET_MODE" || return 1
  UTUNWS_STRATEGY="$strategy"
  save_state
  if tpws_in_use; then
    drop_tpws >/dev/null
    info "$(_ engine_tpws_off)"
  fi
}

remove_service() {
  drop_utunws
  if [[ "$ENGINE" == tpws ]] || tpws_in_use; then
    drop_tpws
  fi
  info "$(_ service_removed)"
}

service_loaded() {
  launchctl print "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1
}

# --- start/stop combo ---

engine_strategy() {
  if [[ "$ENGINE" == utunws ]]; then print -r -- "$UTUNWS_STRATEGY"; else print -r -- "$CURRENT_STRATEGY"; fi
}

set_engine_strategy() {
  if [[ "$ENGINE" == utunws ]]; then UTUNWS_STRATEGY="$1"; else CURRENT_STRATEGY="$1"; fi
  save_state
}

engine_running() {
  if [[ "$ENGINE" == utunws ]]; then utunws_running; else is_running; fi
}

engine_installed() {
  if [[ "$ENGINE" == utunws ]]; then utunws_installed; else service_loaded; fi
}

# Whatever the old engine was doing (nothing, running, starting by itself) the new one does.
switch_engine() {
  local new="$1" old="$ENGINE" action=""
  [[ "$new" == tpws || "$new" == utunws ]] || { err "$(_ engine_unknown "$new")"; return 1; }
  if [[ "$new" == "$old" ]]; then
    info "$(_ engine_now "$new")"
    return 0
  fi
  if engine_installed; then
    action=install_service
  elif engine_running; then
    action=do_start
  fi
  ENGINE="$new"
  save_state
  if [[ -n "$action" ]] && ! "$action"; then
    ENGINE="$old"
    save_state
    err "$(_ engine_failed "$new" "$old")"
    # utunws is stopped before tpws starts, the other way round nothing has been touched
    [[ "$old" == tpws ]] || "$action" || true
    return 1
  fi
  info "$(_ engine_now "$new")"
  if [[ "$new" == utunws ]]; then
    info "$(_ engine_youtube_hint)"
  elif [[ "$PROXY_MODE" == off ]]; then
    warn "$(_ engine_proxy_hint)"
  fi
}

do_start() {
  if [[ "$ENGINE" == utunws ]]; then
    start_utunws restart "${1:-}"
    return
  fi
  drop_utunws
  local strategy="${1:-$CURRENT_STRATEGY}"
  CURRENT_STRATEGY="$strategy"
  save_state
  if service_loaded; then
    info "$(_ launchagent_restart "$strategy")"
    stop_tpws
    free_socks_port || return 1
    write_launch_agent
    launchctl bootout "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$(id -u)" "$LAUNCH_AGENT" >/dev/null 2>&1 || true
    launchctl kickstart -k "gui/$(id -u)/$LAUNCH_LABEL" >/dev/null 2>&1 || true
    sleep 0.4
    if ! is_running; then
      err "$(_ service_tpws_fail "$LOG_FILE")"
      return 1
    fi
    info "$(_ tpws_started "$(tpws_pid)")"
  else
    start_tpws "$strategy"
  fi
  apply_proxy "$PROXY_MODE"
  [[ "$BLOCK_QUIC" = "1" ]] && quic_enable || true
}

do_stop() {
  if utunws_running || utunws_installed; then
    "$UTILS_DIR/utunws.sh" stop
    ! utunws_installed || warn "$(_ utunws_until_reboot)"
    [[ "$ENGINE" == tpws ]] || tpws_in_use || return 0
  fi
  if service_loaded; then
    warn "$(_ launchagent_still)"
  fi
  stop_tpws
  stop_pac_server
  proxy_off
  quic_disable
  info "$(_ stopped)"
}

print_status() {
  load_config
  print
  title "zapret-macos-easy  v$LOCAL_VERSION"
  print "macOS:         $(macos_version) ($(uname -m))"
  print "$(_ status_engine "$ENGINE")"
  print "$(_ status_strategy "$(engine_strategy)")"
  if [[ "$ENGINE" == utunws ]]; then
    print "IPSet:         $IPSET_MODE"
    if utunws_running; then
      print "$(_ status_utunws_on "${fg[green]}" "${reset_color}" "$(<"$UTUNWS_RUN/info")")"
    else
      print "$(_ status_utunws_off "${fg[red]}" "${reset_color}")"
    fi
    if utunws_installed; then
      print "$(_ status_daemon_on)"
    else
      print "$(_ status_daemon_off)"
    fi
    ! proxy_is_on || warn "$(_ utunws_proxy_on)"
    print
    return 0
  fi
  print "$(_ status_proxy "$PROXY_MODE")"
  print "QUIC block:    $BLOCK_QUIC"
  print "IPSet:         $IPSET_MODE"
  print "$(_ status_socks "$SOCKS_PORT")"
  if is_running; then
    print "$(_ status_tpws_on "${fg[green]}" "${reset_color}" "$(tpws_pid)")"
  else
    print "$(_ status_tpws_off "${fg[red]}" "${reset_color}")"
  fi
  if service_loaded; then
    print "$(_ status_agent_on)"
  else
    print "$(_ status_agent_off)"
  fi
  if [[ -x "$BIN_DIR/tpws" ]]; then
    print "$(_ status_bin_on "$BIN_DIR/tpws")"
  else
    print "$(_ status_bin_off)"
  fi
  print
}

pause() {
  print
  read -r "?$(_ press_enter)"
}
