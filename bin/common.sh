#!/bin/sh
#
# Common helpers.
#
set -eu

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARN: $*" >&2; }

have_cmd() { command -v "$1" >/dev/null 2>&1; }

zme_can_write_tty() {
  # Some environments expose /dev/tty but do not allow opening it.
  # Return 0 only if opening /dev/tty for writing actually works.
  [ -w /dev/tty ] || return 1
  ( : >/dev/tty ) 2>/dev/null
}

zme_has_tty() {
  # Returns 0 if we can read from a TTY.
  [ -r /dev/tty ] || [ -t 0 ]
}

zme_readline() {
  # Reads a single line into variable name passed as $1.
  # Uses /dev/tty when available to avoid "silent hangs" under sudo/non-tty stdin.
  # $1 - variable name
  # Returns 0 on success, non-zero on EOF/error.
  local __var="$1"
  if [ -r /dev/tty ]; then
    # shellcheck disable=SC2162
    IFS= read -r "$__var" </dev/tty
  else
    # shellcheck disable=SC2162
    IFS= read -r "$__var"
  fi
}

zme_tty_printf() {
  # Print to controlling TTY when available, otherwise to stdout.
  # shellcheck disable=SC2059
  if zme_can_write_tty; then
    printf "$@" >/dev/tty
  else
    printf "$@"
  fi
}

zme_tty_echo() {
  # Echo to controlling TTY when available, otherwise to stdout.
  if zme_can_write_tty; then
    echo "$*" >/dev/tty
  else
    echo "$*"
  fi
}

zme_ui_printf() {
  # UI output should be visible even if stdout is redirected.
  # Prefer /dev/tty, fallback to stderr.
  # shellcheck disable=SC2059
  if zme_can_write_tty; then
    printf "$@" >/dev/tty
  else
    printf "$@" >&2
  fi
}

zme_ui_echo() {
  # UI output should be visible even if stdout is redirected.
  # Prefer /dev/tty, fallback to stderr.
  if zme_can_write_tty; then
    echo "$*" >/dev/tty
  else
    echo "$*" >&2
  fi
}

zme_log() {
  # Simple debug logger. Enable with ZME_DEBUG=1.
  # Writes to /tmp/zme-debug.log by default.
  [ "${ZME_DEBUG:-0}" = "1" ] || return 0
  local f="${ZME_DEBUG_LOG:-/tmp/zme-debug.log}"
  {
    printf "%s %s\n" "$(date +%Y-%m-%dT%H:%M:%S%z)" "$*"
  } >>"$f" 2>/dev/null || true
}

require_cmd() {
  # $1 - cmd name
  have_cmd "$1" || die "required command not found in PATH: $1"
}

require_root() {
  # Self-test mode can bypass root checks.
  [ "${ZME_TEST_MODE:-0}" = "1" ] && return 0
  [ "$(id -u)" -eq 0 ] || die "run with sudo"
}

require_macos() {
  [ "$(uname -s)" = "Darwin" ] || die "this script is for macOS (Darwin) only"
}

timestamp() { date +%Y%m%d-%H%M%S; }

backup_file() {
  # $1 - file path
  [ -f "$1" ] || return 0
  cp -p "$1" "$1.bak.$(timestamp)"
}

backup_dir() {
  # $1 - directory path
  [ -d "$1" ] || return 0
  mv "$1" "$1.bak.$(timestamp)"
}

pause() {
  # Non-fatal pause for better UX.
  zme_ui_printf "\nPress Enter to continue... "
  zme_readline _ || true
}

run_action() {
  # $1 - title, $2.. - command
  local title="$1"
  shift
  echo
  echo "==> $title"
  if ( set +e; "$@" ); then
    echo "OK."
  else
    echo "FAILED. See the error above."
  fi
  pause
}

prompt_choice() {
  # Prints the value to stdout.
  # $1 - prompt (single line), $2 - default (may be empty)
  local prompt="$1"
  local def="${2:-}"
  if [ -n "$def" ]; then
    zme_ui_printf "%s [%s]: " "$prompt" "$def"
  else
    zme_ui_printf "%s: " "$prompt"
  fi
  local v=""
  zme_readline v || v=""
  if [ -z "$v" ]; then
    printf "%s" "$def"
  else
    printf "%s" "$v"
  fi
}

prompt_yes_no() {
  # Returns 0 for yes, 1 for no.
  # $1 - prompt, $2 - default: y|n
  local prompt="$1"
  local def="${2:-n}"
  local suffix="[y/N]"
  [ "$def" = "y" ] && suffix="[Y/n]"
  zme_ui_printf "%s %s: " "$prompt" "$suffix"
  local v=""
  zme_readline v || v=""
  [ -z "$v" ] && v="$def"
  case "$v" in
    y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}


