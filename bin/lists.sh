#!/bin/sh
#
# List profile selection and list installation.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"
. "${ZME_LIB_DIR:-$REPO_DIR/bin}/upstream.sh"

zme_list_profiles() {
  # Prints "id<TAB>path" lines.
  # Special profile "repo-root" points to $LISTS_REPO_DIR.
  echo "repo-root	$LISTS_REPO_DIR"
  if [ -d "$LISTS_PROFILES_DIR" ]; then
    # Only top-level directories.
    find "$LISTS_PROFILES_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | while IFS= read -r d; do
      # id = directory name
      local id
      id="$(basename "$d")"
      echo "$id	$d"
    done
  fi
}

zme_pick_list_profile() {
  # Prints selected profile id to stdout.
  # Use a subshell so traps are local and never clobber caller traps.
  (
    set -eu
    local ids=""
    local n=0
    zme_ui_echo ""
    zme_ui_echo "Choose list profile:"

    zme_list_profiles | while IFS="$(printf '\t')" read -r id path; do
      n=$((n + 1))
      zme_ui_echo "  $n) $id ($path)"
      ids="${ids}${n}:${id}\n"
      # shellcheck disable=SC2034
      : # keep loop body non-empty for POSIX sh
    done

    # Re-run to build a stable mapping (POSIX sh: subshell issues with while+pipe).
    local map_file
    map_file="$(mktemp "${TMPDIR:-/tmp}/zme-profiles.XXXXXX")" || die "mktemp failed"
    # shellcheck disable=SC2064
    trap 'rm -f "${map_file:-}" 2>/dev/null || true' INT TERM EXIT
    zme_list_profiles | nl -w1 -s':' >"$map_file"

    zme_ui_printf "> "
    local choice=""
    zme_readline choice || choice=""
    [ -n "$choice" ] || die "no selection"
    local sel
    sel="$(grep -E "^${choice}:" "$map_file" | head -n 1 | cut -d':' -f2- | awk '{print $1}')"
    [ -n "$sel" ] || die "invalid choice"
    printf "%s" "$sel"
  )
}

zme_profile_dir() {
  # $1 - profile id
  if [ "$1" = "repo-root" ]; then
    echo "$LISTS_REPO_DIR"
    return 0
  fi
  echo "$LISTS_PROFILES_DIR/$1"
}

install_lists_from_profile() {
  # $1 - profile id
  require_root
  require_upstream

  local profile="$1"
  local src_dir
  src_dir="$(zme_profile_dir "$profile")"

  [ -d "$src_dir" ] || die "list profile directory not found: $src_dir"

  mkdir -p "$ZAPRET_IPSET_DIR"

  # Copy only list files (txt and txt.*), not scripts.
  # Only top-level files to avoid surprises.
  local copied=0
  find "$src_dir" -maxdepth 1 -type f \( -name '*.txt' -o -name '*.txt.*' \) -print 2>/dev/null | sort | while IFS= read -r f; do
    local base
    base="$(basename "$f")"
    backup_file "$ZAPRET_IPSET_DIR/$base"
    cp -p "$f" "$ZAPRET_IPSET_DIR/$base"
    copied=$((copied + 1))
  done

  # `copied` is in a subshell; we only provide a best-effort message here.
  echo "Lists copied into $ZAPRET_IPSET_DIR (profile: $profile)."
}


