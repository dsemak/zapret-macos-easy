#!/bin/sh
#
# launchd service management.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/paths.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/pf.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/auto.sh"

zme_launchd_label() {
  echo "com.zapret-macos-easy.service"
}

zme_launchd_plist_path() {
  echo "/Library/LaunchDaemons/$(zme_launchd_label).plist"
}

zme_launchd_repo_plist_path() {
  echo "$REPO_DIR/.service/$(zme_launchd_label).plist"
}

zme_launchd_template_path() {
  echo "$REPO_DIR/.service/$(zme_launchd_label).plist.template"
}

zme_launchd_runner_path() {
  echo "/Library/Application Support/zapret-macos-easy/runner.sh"
}

zme_launchd_app_dir() {
  echo "/Library/Application Support/zapret-macos-easy/app"
}

zme_launchd_wait_loaded() {
  # $1 - label, $2 - attempts, $3 - delay seconds
  local label="$1"
  local attempts="${2:-5}"
  local delay="${3:-1}"
  local i=1
  while [ "$i" -le "$attempts" ]; do
    if launchctl print "system/$label" >/dev/null 2>&1; then
      return 0
    fi
    sleep "$delay"
    i=$((i + 1))
  done
  return 1
}

zme_launchd_install_app_copy() {
  # Copies the wrapper into a TCC-safe location for LaunchDaemons.
  # Root (launchd) may be blocked from reading/executing from user Documents/Desktop.
  require_root
  require_cmd tar

  local dst
  dst="$(zme_launchd_app_dir)"
  rm -rf "$dst" 2>/dev/null || true
  mkdir -p "$dst"

  # Copy a minimal-but-complete set of files required by service.sh.
  # Avoid .git and other dev artifacts.
  ( cd "$REPO_DIR" && tar -cf - service.sh bin .service utils lists README.md 2>/dev/null ) \
    | ( cd "$dst" && tar -xf - )

  chown -R root:wheel "$dst" 2>/dev/null || true
  chmod 0755 "$dst/service.sh" 2>/dev/null || true
  find "$dst/bin" -type f -name '*.sh' -maxdepth 1 -print 2>/dev/null | while IFS= read -r f; do
    chmod 0644 "$f" 2>/dev/null || true
  done
}

zme_launchd_install_runner() {
  require_root
  local runner dir
  runner="$(zme_launchd_runner_path)"
  dir="$(dirname "$runner")"
  mkdir -p "$dir"
  local app
  app="$(zme_launchd_app_dir)"
  cat >"$runner" <<SH
#!/bin/sh
set -eu

cmd="\${1:-launchd-start}"
shift || true

# Start once, then keep the job alive.
"$app/service.sh" "\$cmd" "\$@" || true
while true; do sleep 3600; done
SH
  chmod 0755 "$runner"
  chown root:wheel "$runner" 2>/dev/null || true
}

zme_launchd_render_template() {
  # $1 - template path, $2 - output path
  require_cmd python3
  local tpl="$1"
  local out="$2"
  local label repo service runner
  label="$(zme_launchd_label)"
  # Use deployed app dir for LaunchDaemon environment to avoid TCC issues.
  repo="$(zme_launchd_app_dir)"
  service="$REPO_DIR/service.sh"
  runner="$(zme_launchd_runner_path)"

  python3 - "$tpl" "$out" "$label" "$repo" "$service" "$runner" <<'PY'
import sys
from pathlib import Path

tpl = Path(sys.argv[1])
out = Path(sys.argv[2])
label = sys.argv[3]
repo = sys.argv[4]
service = sys.argv[5]
runner = sys.argv[6]

text = tpl.read_text(encoding="utf-8", errors="replace")
text = text.replace("@LABEL@", label)
text = text.replace("@REPO_DIR@", repo)
text = text.replace("@SERVICE_SH@", service)
text = text.replace("@RUNNER_SH@", runner)

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(text, encoding="utf-8")
PY
}

zme_launchd_generate_plist() {
  # Prints plist content to stdout.
  local label repo service
  label="$(zme_launchd_label)"
  repo="$REPO_DIR"
  service="$REPO_DIR/service.sh"
  local runner
  runner="$(zme_launchd_runner_path)"

  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>${label}</string>

    <key>ProgramArguments</key>
    <array>
      <string>${runner}</string>
      <string>launchd-start</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>StandardOutPath</key>
    <string>/var/log/zapret-macos-easy.out.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/zapret-macos-easy.err.log</string>

    <key>EnvironmentVariables</key>
    <dict>
      <key>REPO_DIR</key>
      <string>${repo}</string>
    </dict>
  </dict>
</plist>
PLIST
}

zme_launchd_install() {
  require_macos
  require_root
  require_cmd python3

  # Service install prepares a working configuration.
  if zme_has_tty; then
    if prompt_yes_no "Run Auto before installing the service?" "y"; then
      zme_auto_run
    fi
  else
    # Non-interactive: user must provide ZME_AUTO_* env vars if they want auto behavior.
    if [ -n "${ZME_AUTO_PURPOSE:-}" ] || [ -n "${ZME_AUTO_PROFILE:-}" ] || [ -n "${ZME_AUTO_QUIC:-}" ]; then
      zme_auto_run
    fi
  fi

  require_upstream
  # Service must be able to start tpws.
  if [ ! -x "$TPWS_BIN" ]; then
    echo "tpws is missing: $TPWS_BIN"
    if zme_has_tty && prompt_yes_no "Build tpws now?" "y"; then
      build_tpws
    else
      die "tpws is required to install the service"
    fi
  fi

  local plist
  plist="$(zme_launchd_plist_path)"
  local repo_plist
  repo_plist="$(zme_launchd_repo_plist_path)"
  local tpl
  tpl="$(zme_launchd_template_path)"

  # Ensure PF root anchors exist before enabling service.
  ensure_pf_conf
  zme_launchd_install_app_copy
  zme_launchd_install_runner

  mkdir -p "/Library/LaunchDaemons"
  backup_file "$plist"
  if [ -f "$tpl" ]; then
    zme_launchd_render_template "$tpl" "$repo_plist"
    cp -p "$repo_plist" "$plist"
  else
    zme_launchd_generate_plist >"$plist"
  fi
  chmod 0644 "$plist"
  chown root:wheel "$plist" 2>/dev/null || true

  # (Re)load the daemon.
  if have_cmd launchctl; then
    local label
    label="$(zme_launchd_label)"
    local bootstrap_out bootstrap_rc
    bootstrap_out=""
    bootstrap_rc=0

    launchctl bootout system "$plist" 2>/dev/null || true
    if have_cmd plutil; then
      plutil -lint "$plist" >/dev/null
    fi
    bootstrap_out="$(launchctl bootstrap system "$plist" 2>&1)" || bootstrap_rc=$?
    launchctl enable "system/$label" 2>/dev/null || true
    launchctl kickstart -k "system/$label" 2>/dev/null || true

    # Verify it's actually loaded.
    if ! zme_launchd_wait_loaded "$label" 5 1; then
      echo "ERROR: launchd service failed to load (label: $label)" >&2
      if [ "$bootstrap_rc" -ne 0 ]; then
        echo "launchctl bootstrap exit code: $bootstrap_rc" >&2
        if [ -n "$bootstrap_out" ]; then
          echo "launchctl bootstrap output:" >&2
          printf '%s\n' "$bootstrap_out" >&2
        fi
      fi
      echo "Hint: check logs: log show --last 2m --predicate 'process == \"launchd\"' --info" >&2
      return 1
    fi
  fi

  echo "launchd service installed: $plist"
}

zme_launchd_remove() {
  require_macos
  require_root
  local plist
  plist="$(zme_launchd_plist_path)"

  if [ -f "$plist" ] && have_cmd launchctl; then
    launchctl bootout system "$plist" 2>/dev/null || true
    launchctl disable "system/$(zme_launchd_label)" 2>/dev/null || true
  fi

  rm -f "$plist" 2>/dev/null || true
  echo "launchd service removed."
}

zme_launchd_status() {
  require_macos
  require_root
  if ! have_cmd launchctl; then
    die "launchctl not found"
  fi
  launchctl print "system/$(zme_launchd_label)" 2>/dev/null || {
    echo "launchd service is not loaded."
    return 1
  }
}

