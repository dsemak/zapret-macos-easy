#!/bin/sh
#
# Upstream install/update and tpws build helpers.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"

require_upstream() {
  [ -d "$ZAPRET_BASE" ] || die "upstream zapret not found at $ZAPRET_BASE"
  [ -x "$ZAPRET_INIT" ] || die "zapret init not found or not executable: $ZAPRET_INIT"
  [ -f "$ZAPRET_CONFIG" ] || die "zapret config not found: $ZAPRET_CONFIG"
  [ -d "$ZAPRET_IPSET_DIR" ] || die "zapret ipset dir not found: $ZAPRET_IPSET_DIR"
}

require_tpws() {
  [ -x "$TPWS_BIN" ] || die "tpws binary not found: $TPWS_BIN (build upstream tpws first)"
}

ensure_upstream_layout() {
  # Make sure the minimal directory layout exists after install.
  mkdir -p "$ZAPRET_IPSET_DIR"
  mkdir -p "$CUSTOM_D_DIR"
  if [ ! -f "$ZAPRET_CONFIG" ]; then
    # Create an empty config if upstream does not ship one (or install step did not create it yet).
    : >"$ZAPRET_CONFIG"
  fi
  if [ -f "$ZAPRET_INIT" ]; then
    chmod +x "$ZAPRET_INIT" 2>/dev/null || true
  fi
}

build_tpws() {
  require_root
  require_macos
  require_upstream

  if [ -x "$TPWS_BIN" ]; then
    echo "tpws: already built"
    return 0
  fi

  local tpws_dir="$ZAPRET_BASE/tpws"
  [ -d "$tpws_dir" ] || die "tpws source directory not found: $tpws_dir"
  [ -f "$tpws_dir/Makefile" ] || die "tpws Makefile not found: $tpws_dir/Makefile"

  if ! have_cmd make; then
    die "make not found. Install Xcode Command Line Tools (xcode-select --install) and try again."
  fi
  if ! have_cmd clang && ! have_cmd cc; then
    die "C compiler not found. Install Xcode Command Line Tools (xcode-select --install) and try again."
  fi

  echo "Building tpws (this may take a minute)..."
  # Upstream tpws requires a macOS-specific target to use epoll-shim and macOS headers.
  # Plain `make` will try Linux includes like <sys/epoll.h> and fail on macOS.
  if ! have_cmd lipo || ! have_cmd strip; then
    die "missing required build tools (lipo/strip). Install Xcode Command Line Tools (xcode-select --install) and try again."
  fi
  if ! make -C "$tpws_dir" mac; then
    echo >&2
    echo "tpws build failed." >&2
    echo "Try running manually: make -C \"$tpws_dir\" mac" >&2
    return 1
  fi

  [ -x "$TPWS_BIN" ] || die "tpws build finished but binary is still missing: $TPWS_BIN"
  echo "tpws: built successfully"
}

install_or_update_upstream() {
  # Install or update upstream zapret into $ZAPRET_BASE.
  #
  # Preferred method: git clone. Fallback: download tarball via curl.
  require_root
  require_macos
  require_cmd python3

  local tmp_dir
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/zapret-macos-easy.XXXXXXXX")" || die "mktemp failed"

  # Ensure cleanup even if the user hits Ctrl+C.
  trap 'rm -rf "$tmp_dir" 2>/dev/null || true' INT TERM EXIT

  local src_dir="$tmp_dir/src"
  local method=""

  if have_cmd git; then
    method="git"
    echo "Installing upstream zapret via git into a temporary directory..."
    git clone --depth 1 https://github.com/bol-van/zapret.git "$src_dir" || die "git clone failed (check network access and git setup)"
  else
    method="curl"
    require_cmd curl
    require_cmd tar
    echo "Installing upstream zapret via curl+tar into a temporary directory..."
    local archive="$tmp_dir/zapret.tgz"
    curl -fsSL -o "$archive" https://codeload.github.com/bol-van/zapret/tar.gz/refs/heads/master \
      || curl -fsSL -o "$archive" https://codeload.github.com/bol-van/zapret/tar.gz/refs/heads/main \
      || die "failed to download zapret source tarball"
    mkdir -p "$src_dir"
    tar -xzf "$archive" -C "$src_dir"
    # tarball extracts into a single top-level directory, e.g. zapret-master/
    src_dir="$(find "$src_dir" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -n "$src_dir" ] || die "failed to locate extracted zapret directory"
  fi

  local backup_path=""
  if [ -d "$ZAPRET_BASE" ]; then
    backup_path="$ZAPRET_BASE.bak.$(timestamp)"
    echo "Backing up existing $ZAPRET_BASE to $backup_path ..."
    mv "$ZAPRET_BASE" "$backup_path" || die "failed to backup existing $ZAPRET_BASE"
  fi

  echo "Installing to $ZAPRET_BASE ..."
  mkdir -p "$(dirname "$ZAPRET_BASE")"
  if ! mv "$src_dir" "$ZAPRET_BASE"; then
    # Rollback if we moved the old installation away.
    if [ -n "$backup_path" ] && [ -d "$backup_path" ]; then
      warn "install failed, restoring previous upstream from $backup_path ..."
      mv "$backup_path" "$ZAPRET_BASE" 2>/dev/null || true
    fi
    die "failed to move upstream directory into $ZAPRET_BASE"
  fi

  # Try to run upstream install/build scripts if present (best effort).
  if [ -f "$ZAPRET_BASE/install_bin.sh" ]; then
    echo "Running upstream install_bin.sh (best effort)..."
    sh "$ZAPRET_BASE/install_bin.sh" || warn "install_bin.sh failed; you may need to build/install upstream components manually."
  elif [ -f "$ZAPRET_BASE/install_easy.sh" ]; then
    echo "Running upstream install_easy.sh (best effort)..."
    sh "$ZAPRET_BASE/install_easy.sh" || warn "install_easy.sh failed; you may need to build/install upstream components manually."
  fi

  ensure_upstream_layout

  # Ensure tpws exists; upstream scripts are not guaranteed to build binaries on macOS.
  if [ ! -x "$TPWS_BIN" ]; then
    echo "tpws binary is missing, attempting to build it..."
    if ! build_tpws; then
      if [ -n "$backup_path" ] && [ -d "$backup_path" ]; then
        warn "tpws build failed, rolling back to previous upstream..."
        rm -rf "$ZAPRET_BASE" 2>/dev/null || true
        mv "$backup_path" "$ZAPRET_BASE" 2>/dev/null || true
      fi
      die "upstream install/update completed, but tpws is not available"
    fi
  fi

  # Remove trap and cleanup explicitly.
  trap - INT TERM EXIT
  rm -rf "$tmp_dir" 2>/dev/null || true

  echo "Upstream zapret installed/updated (method: $method)."
}


