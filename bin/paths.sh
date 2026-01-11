#!/bin/sh
#
# Path and environment defaults.
#
set -eu

zme_init_paths() {
  # $1 - repo dir (absolute)
  REPO_DIR="$1"

  ZAPRET_BASE="${ZAPRET_BASE:-/opt/zapret}"
  ZAPRET_CONFIG="${ZAPRET_CONFIG:-$ZAPRET_BASE/config}"
  ZAPRET_INIT="${ZAPRET_INIT:-$ZAPRET_BASE/init.d/macos/zapret}"
  ZAPRET_IPSET_DIR="${ZAPRET_IPSET_DIR:-$ZAPRET_BASE/ipset}"
  TPWS_BIN="${TPWS_BIN:-$ZAPRET_BASE/tpws/tpws}"
  PF_CONF="${PF_CONF:-/etc/pf.conf}"

  CUSTOM_D_DIR="${CUSTOM_D_DIR:-$ZAPRET_BASE/init.d/macos/custom.d}"
  CUSTOM_QUIC_FILE="${CUSTOM_QUIC_FILE:-$CUSTOM_D_DIR/10-block-quic}"

  # Lists in this wrapper repo.
  LISTS_REPO_DIR="${LISTS_REPO_DIR:-$REPO_DIR/lists}"
  LISTS_PROFILES_DIR="${LISTS_PROFILES_DIR:-$LISTS_REPO_DIR/profiles}"

  # Strategies in this wrapper repo.
  STRATEGIES_DIR="${STRATEGIES_DIR:-$REPO_DIR/bin/strategies}"

  export REPO_DIR ZAPRET_BASE ZAPRET_CONFIG ZAPRET_INIT ZAPRET_IPSET_DIR TPWS_BIN PF_CONF
  export CUSTOM_D_DIR CUSTOM_QUIC_FILE LISTS_REPO_DIR LISTS_PROFILES_DIR STRATEGIES_DIR
}


