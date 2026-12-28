#!/bin/zsh
emulate -L zsh
setopt errexit pipefail

: ${ZAPRET_ROOT:="${0:A:h:h}"}
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_dirs
ensure_language

ok()   { print -r -- "  ${fg[green]}OK${reset_color}    $*"; }
bad()  { print -r -- "  ${fg[red]}FAIL${reset_color}  $*"; }
hint() { print -r -- "  ${fg[yellow]}HINT${reset_color}  $*"; }

print
title "$(_ diag_title)"
print

print "macOS $(macos_version)  arch $(uname -m)  zsh $ZSH_VERSION"
if xcode-select -p >/dev/null 2>&1; then
  ok "Xcode Command Line Tools: $(xcode-select -p)"
else
  bad "$(_ diag_xcode_missing)"
fi

if [[ "$ENGINE" == utunws ]]; then
  if utunws_running; then
    ok "$(_ utunws_running "$(<"$UTUNWS_RUN/info")")"
  else
    bad "$(_ utunws_not_running)"
    [[ ! -s "$UTUNWS_RUN/log" ]] || tail -n 3 "$UTUNWS_RUN/log"
  fi
  if utunws_installed; then ok "$(_ status_daemon_on)"; else hint "$(_ status_daemon_off)"; fi
  ! proxy_is_on || hint "$(_ utunws_proxy_on)"
else
  if [[ -x "$BIN_DIR/tpws" ]]; then
    ok "tpws: $("$BIN_DIR/tpws" --version 2>/dev/null | head -n 1 || echo present)"
  else
    bad "$(_ diag_tpws_missing)"
  fi

  if is_running; then
    ok "$(_ diag_tpws_proc "$(tpws_pid)")"
  else
    bad "$(_ diag_tpws_not_running)"
  fi

  if lsof -nP -iTCP:"$SOCKS_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    ok "$(_ diag_port_ok "$SOCKS_PORT")"
  else
    bad "$(_ diag_port_fail "$SOCKS_PORT")"
  fi

  if service_loaded; then
    ok "$(_ diag_agent_ok "$LAUNCH_LABEL")"
  else
    hint "$(_ diag_agent_hint)"
  fi
fi

print
title "$(_ diag_net_title)"
svc=""
socks_state=""
pac_state=""
while IFS= read -r svc; do
  [[ -z "$svc" ]] && continue
  socks_state="$(networksetup -getsocksfirewallproxy "$svc" 2>/dev/null | awk -F': ' '/Enabled/{print $2; exit}')"
  pac_state="$(networksetup -getautoproxyurl "$svc" 2>/dev/null | awk -F': ' '/Enabled/{print $2; exit}')"
  print "  $svc  SOCKS=${socks_state:-?}  PAC=${pac_state:-?}"
done < <(network_services)

print
title "DNS"
if scutil --dns 2>/dev/null | grep -q "encrypted"; then
  ok "$(_ diag_dns_ok)"
else
  hint "$(_ diag_dns_hint)"
fi

print
title "$(_ diag_lists_title)"
for f in list-google.txt list-google-mac.txt list-general.txt list-exclude.txt list-general-user.txt list-exclude-user.txt ipset-all.txt; do
  if [[ -f "$LISTS_DIR/$f" ]]; then
    ok "$(_ diag_lines "$f" "$(wc -l < "$LISTS_DIR/$f" | tr -d ' ')")"
  else
    bad "$(_ diag_missing "$f")"
  fi
done

if grep -q "$HOSTS_MARK_BEGIN" /etc/hosts 2>/dev/null; then
  ok "$(_ diag_hosts_ok)"
else
  hint "$(_ diag_hosts_hint)"
fi
if grep -qiE '^[^#]*(youtube\.com|youtu\.be|googlevideo\.com)' /etc/hosts 2>/dev/null; then
  hint "$(_ diag_hosts_youtube)"
fi

print
title "$(_ diag_direct_title)"
url=""
code=""
for url in https://www.youtube.com https://discord.com https://www.google.com; do
  if code="$(http_check "$url" --noproxy '*')"; then
    ok "$url → HTTP $code"
  else
    bad "$url → HTTP $code"
  fi
done

if [[ "$ENGINE" == tpws ]] && is_running; then
  print
  title "$(_ diag_socks_title "$SOCKS_PORT")"
  for url in https://www.youtube.com https://discord.com https://i.ytimg.com; do
    if code="$(http_check "$url" --noproxy '' --socks5-hostname "127.0.0.1:${SOCKS_PORT}")"; then
      ok "$url → HTTP $code"
    else
      bad "$url → HTTP $code"
    fi
  done
fi

print
title "Discord cache"
discord_dir="$HOME/Library/Application Support/discord"
if [[ -d "$discord_dir" ]]; then
  hint "$(_ diag_discord_cache "$discord_dir")"
  print -n "$(_ diag_clear_cache)"
  ans=""
  read -r ans
  if [[ "$ans" == [yY] ]]; then
    rm -rf "$discord_dir/Cache" "$discord_dir/Code Cache" "$discord_dir/GPUCache" "$discord_dir/CachedData"
    info "$(_ diag_cache_cleared)"
  fi
else
  hint "$(_ diag_discord_missing)"
fi

print
if [[ "$ENGINE" == tpws ]]; then
  hint "$(_ diag_voice_hint)"
  hint "$(_ diag_quic_hint)"
fi
print
