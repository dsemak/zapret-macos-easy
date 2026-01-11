#!/bin/sh
#
# Update checks (wrapper repo + upstream).
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"

zme_git_is_repo() {
  # $1 - directory
  [ -d "$1/.git" ]
}

zme_git_is_dirty() {
  # $1 - directory
  # Returns 0 if dirty (including untracked), 1 if clean or not a repo.
  local dir="$1"
  zme_git_is_repo "$dir" || return 1
  # Any output => dirty
  [ -n "$(git -C "$dir" status --porcelain 2>/dev/null || true)" ]
}

zme_git_upstream_ref() {
  # $1 - directory
  git -C "$1" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true
}

zme_git_fetch_quiet() {
  # $1 - directory
  # Best-effort: do not fail the whole script if fetch fails (e.g. no network).
  git -C "$1" fetch --quiet 2>/dev/null || return 1
  return 0
}

zme_git_behind_ahead() {
  # $1 - directory
  # Prints: "<behind> <ahead>" or empty on failure.
  local upstream
  upstream="$(zme_git_upstream_ref "$1")"
  [ -n "$upstream" ] || return 1
  git -C "$1" rev-list --left-right --count "HEAD...$upstream" 2>/dev/null || return 1
}

zme_git_pull_ff_only() {
  # $1 - directory
  git -C "$1" pull --ff-only
}

zme_run_git_as_real_user() {
  # Runs git as SUDO_USER when available to avoid root-owned repo changes.
  # $1 - directory, $2.. - git args
  local dir="$1"
  shift
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && have_cmd sudo; then
    sudo -u "$SUDO_USER" -H git -C "$dir" "$@"
  else
    git -C "$dir" "$@"
  fi
}

zme_print_update_status() {
  # $1 - label, $2 - dir
  local label="$1"
  local dir="$2"

  if ! zme_git_is_repo "$dir"; then
    printf "  - %-12s %s\n" "$label:" "not a git repo ($dir)"
    return 0
  fi

  local upstream
  upstream="$(zme_git_upstream_ref "$dir")"
  if [ -z "$upstream" ]; then
    printf "  - %-12s %s\n" "$label:" "git repo, no upstream configured ($dir)"
    return 0
  fi

  local fetched="no"
  if zme_git_fetch_quiet "$dir"; then
    fetched="yes"
  fi

  local ba
  ba="$(zme_git_behind_ahead "$dir" || true)"
  if [ -z "$ba" ]; then
    printf "  - %-12s %s\n" "$label:" "unable to compare (fetched=$fetched, upstream=$upstream)"
    return 0
  fi

  local behind ahead
  behind="$(printf "%s" "$ba" | awk '{print $1}')"
  ahead="$(printf "%s" "$ba" | awk '{print $2}')"

  printf "  - %-12s behind=%s ahead=%s (fetched=%s, upstream=%s)\n" "$label:" "$behind" "$ahead" "$fetched" "$upstream"
}

zme_check_for_updates() {
  # Best-effort update check; does not change files.
  echo
  echo "Update check"
  echo
  require_cmd git

  zme_print_update_status "wrapper" "$REPO_DIR"

  if [ -d "$ZAPRET_BASE" ]; then
    zme_print_update_status "upstream" "$ZAPRET_BASE"
  else
    printf "  - %-12s %s\n" "upstream:" "not installed ($ZAPRET_BASE)"
  fi
  echo
}

zme_apply_updates() {
  # Apply updates (wrapper + upstream) best-effort.
  # Flags:
  #   --yes   do not prompt
  #   --force allow dirty repos (not recommended)
  require_root
  require_cmd git

  local yes=0
  local force=0
  while [ -n "${1:-}" ]; do
    case "$1" in
      --yes) yes=1 ;;
      --force) force=1 ;;
      *) die "unknown flag: $1" ;;
    esac
    shift
  done

  # Refresh remote info (best effort).
  zme_run_git_as_real_user "$REPO_DIR" fetch --quiet 2>/dev/null || true
  if [ -d "$ZAPRET_BASE" ] && zme_git_is_repo "$ZAPRET_BASE"; then
    git -C "$ZAPRET_BASE" fetch --quiet 2>/dev/null || true
  fi

  local w_ba u_ba
  w_ba="$(zme_git_behind_ahead "$REPO_DIR" || true)"
  u_ba=""
  if [ -d "$ZAPRET_BASE" ] && zme_git_is_repo "$ZAPRET_BASE"; then
    u_ba="$(zme_git_behind_ahead "$ZAPRET_BASE" || true)"
  fi

  local w_behind=0 u_behind=0
  if [ -n "$w_ba" ]; then
    w_behind="$(printf "%s" "$w_ba" | awk '{print $1}')"
  fi
  if [ -n "$u_ba" ]; then
    u_behind="$(printf "%s" "$u_ba" | awk '{print $1}')"
  fi

  if [ "${w_behind:-0}" -eq 0 ] && [ "${u_behind:-0}" -eq 0 ]; then
    echo "No updates available."
    return 0
  fi

  if [ "$yes" -ne 1 ]; then
    if ! prompt_yes_no "Updates found. Apply now?" "y"; then
      echo "Update cancelled."
      return 0
    fi
  fi

  # Update wrapper first so we can restart into new scripts.
  if [ "${w_behind:-0}" -gt 0 ] && zme_git_is_repo "$REPO_DIR"; then
    if zme_git_is_dirty "$REPO_DIR" && [ "$force" -ne 1 ]; then
      die "wrapper repo has uncommitted changes; commit/stash or rerun with --force"
    fi
    echo "Updating wrapper repo..."
    zme_run_git_as_real_user "$REPO_DIR" pull --ff-only
    echo "Wrapper updated. Restarting service.sh..."
    exec "$REPO_DIR/service.sh" menu
  fi

  # Update upstream if possible.
  if [ "${u_behind:-0}" -gt 0 ] && [ -d "$ZAPRET_BASE" ] && zme_git_is_repo "$ZAPRET_BASE"; then
    if zme_git_is_dirty "$ZAPRET_BASE" && [ "$force" -ne 1 ]; then
      die "upstream repo has uncommitted changes; commit/stash or rerun with --force"
    fi
    echo "Updating upstream repo..."
    zme_git_pull_ff_only "$ZAPRET_BASE"
    ensure_upstream_layout
    if [ ! -x "$TPWS_BIN" ]; then
      echo "tpws is missing after update, attempting to build..."
      build_tpws || true
    fi
    echo "Upstream updated."
  elif [ "${u_behind:-0}" -gt 0 ] && [ -d "$ZAPRET_BASE" ] && ! zme_git_is_repo "$ZAPRET_BASE"; then
    warn "upstream exists but is not a git repo; cannot auto-update it via git"
    warn "use Install/Update upstream option to reinstall"
  fi
}

zme_check_and_maybe_apply_updates() {
  # Flowseal-like UX: check, then optionally apply.
  zme_check_for_updates
  zme_apply_updates
}
