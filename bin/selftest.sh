#!/bin/sh
#
# Self-test for scripts and menu actions (no sudo required).
#
set -eu

REPO_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
ZME_LIB_DIR="${ZME_LIB_DIR:-$REPO_DIR/bin}"

export REPO_DIR ZME_LIB_DIR
export ZME_TEST_MODE=1
export ZME_TEST_SKIP_NETWORK=1

. "$ZME_LIB_DIR/common.sh"
. "$ZME_LIB_DIR/paths.sh"
zme_init_paths "$REPO_DIR"

. "$ZME_LIB_DIR/state.sh"
. "$ZME_LIB_DIR/hosts.sh"
. "$ZME_LIB_DIR/launchd.sh"
. "$ZME_LIB_DIR/zapretctl.sh"
. "$ZME_LIB_DIR/menu_service.sh"
. "$ZME_LIB_DIR/update.sh"
. "$ZME_LIB_DIR/tests.sh"

tmp_root="$(mktemp -d "${TMPDIR:-/tmp}/zme-selftest.XXXXXX")"
trap 'rm -rf "$tmp_root" 2>/dev/null || true' INT TERM EXIT

stub_bin="$tmp_root/bin"
mkdir -p "$stub_bin"
export PATH="$stub_bin:$PATH"

# Stub pfctl for menu status checks and ensure_pf_conf validation.
cat >"$stub_bin/pfctl" <<'SH'
#!/bin/sh
set -eu

cmd="${1:-}"
shift || true

case "$cmd" in
  -s)
    sub="${1:-}"
    case "$sub" in
      info)
        echo "Status: Enabled"
        exit 0
        ;;
      Anchors)
        # No Amnezia anchors in self-test.
        exit 0
        ;;
    esac
    ;;
  -a)
    anchor="${1:-}"
    shift || true
    if [ "${1:-}" = "-s" ] && [ "${2:-}" = "rules" ] && [ "$anchor" = "zapret" ]; then
      if [ -f "${ZME_PF_ANCHOR_ON:-/nonexistent}" ]; then
        echo "rdr on lo0 inet proto tcp from any to any port 443 -> 127.0.0.1 port 12345"
      fi
      exit 0
    fi
    ;;
  -nf|-f|-e)
    # Accept config load/enable.
    exit 0
    ;;
  -qa)
    # Accept anchor load/flush operations.
    exit 0
    ;;
esac
exit 0
SH
chmod +x "$stub_bin/pfctl"

# Stub launchctl for launchd functions.
cat >"$stub_bin/launchctl" <<'SH'
#!/bin/sh
set -eu
exit 0
SH
chmod +x "$stub_bin/launchctl"

# Mock upstream layout so zapretctl/upstream checks pass.
mock_up="$tmp_root/opt/zapret"
mkdir -p "$mock_up/init.d/macos" "$mock_up/ipset" "$mock_up/tpws"
echo "MODE_FILTER=none" >"$mock_up/config"
touch "$mock_up/tpws/tpws"
chmod +x "$mock_up/tpws/tpws"

anchor_on="$tmp_root/pf-anchor-on"
export ZME_PF_ANCHOR_ON="$anchor_on"

cat >"$mock_up/init.d/macos/zapret" <<'SH'
#!/bin/sh
set -eu

cmd="${1:-}"
case "$cmd" in
  start)
    # simulate enabling fw + daemons
    : >"${ZME_PF_ANCHOR_ON:?}"
    ;;
  stop)
    rm -f "${ZME_PF_ANCHOR_ON:?}" 2>/dev/null || true
    ;;
  start-fw)
    : >"${ZME_PF_ANCHOR_ON:?}"
    ;;
  stop-fw)
    rm -f "${ZME_PF_ANCHOR_ON:?}" 2>/dev/null || true
    ;;
  restart-fw)
    : >"${ZME_PF_ANCHOR_ON:?}"
    ;;
  reload-fw-tables)
    exit 0
    ;;
  restart)
    : >"${ZME_PF_ANCHOR_ON:?}"
    ;;
  *)
    exit 0
    ;;
esac
SH
chmod +x "$mock_up/init.d/macos/zapret"

export ZAPRET_BASE="$mock_up"
export ZAPRET_CONFIG="$mock_up/config"
export ZAPRET_INIT="$mock_up/init.d/macos/zapret"
export ZAPRET_IPSET_DIR="$mock_up/ipset"
export TPWS_BIN="$mock_up/tpws/tpws"

# Use temp files for state and hosts updates.
export ZME_STATE_DIR="$tmp_root/state"
export ZME_HOSTS_FILE="$tmp_root/hosts"
# Avoid touching real /etc/pf.conf during self-test.
export PF_CONF="$tmp_root/pf.conf"
: >"$ZME_HOSTS_FILE"
zme_state_ensure

echo "==> selftest: sh -n"
sh -n "$REPO_DIR/service.sh" "$REPO_DIR/bin/"*.sh

echo "==> selftest: menu render"
zme_service_menu >/dev/null

echo "==> selftest: Update Hosts File (/etc/hosts markers)"
zme_hosts_update_discord --dry-run >/dev/null
zme_hosts_update_discord
grep -q 'zapret-macos-easy discord' "$ZME_HOSTS_FILE"
zme_hosts_update_discord --remove
! grep -q 'zapret-macos-easy discord' "$ZME_HOSTS_FILE"

echo "==> selftest: Game Filter toggle"
zme_service_game_filter_toggle >/dev/null
zme_service_game_filter_toggle >/dev/null

echo "==> selftest: IPSet Filter cycle"
# Create dummy ipset output files.
echo "1.2.3.4" >"$ZAPRET_IPSET_DIR/zapret-ip.txt"
echo "5.6.7.8" >"$ZAPRET_IPSET_DIR/zapret-ip-user.txt"
zme_service_ipset_filter_cycle >/dev/null
zme_service_ipset_filter_cycle >/dev/null
zme_service_ipset_filter_cycle >/dev/null

echo "==> selftest: Run Tests (standard + dpi, network skipped)"
zme_run_tests standard >/dev/null
zme_run_tests dpi >/dev/null

echo "==> selftest: Check for Updates (check-only path)"
zme_check_for_updates >/dev/null || true

echo "SELF-TEST: OK"

