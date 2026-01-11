#!/bin/sh
#
# Connectivity tests for strategy auto-selection and diagnostics.
#
set -eu

. "${ZME_LIB_DIR:-$REPO_DIR/bin}/common.sh"

zme_targets_file_default() {
  echo "${ZME_TARGETS_FILE:-$REPO_DIR/utils/targets.txt}"
}

zme_curl_connect_timeout() {
  # Seconds.
  echo "${ZME_TEST_CONNECT_TIMEOUT:-3}"
}

zme_curl_max_time() {
  # Seconds (includes DNS).
  echo "${ZME_TEST_MAX_TIME:-8}"
}

zme_list_target_groups() {
  # Prints unique groups (including "all" if present in file).
  zme_load_targets | cut -f1 | awk 'NF' | sort | awk '!seen[$0]++'
}

zme_pick_test_group() {
  # Prints selected group to stdout.
  # Use a subshell so traps are local and never clobber caller traps.
  (
    set -eu
    local map_file
    map_file="$(mktemp "${TMPDIR:-/tmp}/zme-groups.XXXXXX")" || die "mktemp failed"
    # shellcheck disable=SC2064
    trap 'rm -f "${map_file:-}" 2>/dev/null || true' INT TERM EXIT

    ( echo "all" ; zme_list_target_groups ) | awk 'NF' | awk '!seen[$0]++' | nl -w1 -s':' >"$map_file"

    zme_ui_echo ""
    zme_ui_echo "Choose tests group:"
    while IFS= read -r line; do
      local n g
      n="$(printf "%s" "$line" | cut -d':' -f1)"
      g="$(printf "%s" "$line" | cut -d':' -f2- | awk '{print $1}')"
      [ -n "$g" ] || continue
      zme_ui_echo "  $n) $g"
    done <"$map_file"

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

zme_test_url() {
  # $1 - URL
  # Returns 0 on success.
  local url="$1"
  [ -n "$url" ] || return 1

  # Self-test mode: avoid network dependency.
  if [ "${ZME_TEST_SKIP_NETWORK:-0}" = "1" ]; then
    return 0
  fi

  # Use HTTP/1.1 to reduce QUIC/HTTP3 ambiguity.
  # Keep it short and deterministic.
  local ct mt
  ct="$(zme_curl_connect_timeout)"
  mt="$(zme_curl_max_time)"

  if curl -fsSIL --http1.1 --max-time "$mt" --connect-timeout "$ct" "$url" >/dev/null 2>&1; then
    return 0
  fi

  # Some environments (including CI/sandboxes) can miss CA bundle and fail with curl(77).
  # For connectivity tests only, retry with --insecure to avoid false negatives.
  # NOTE: This is intentionally limited to tests; it must not be used for downloads/install.
  local rc=$?
  if [ "$rc" -eq 77 ]; then
    curl -fsSIL -k --http1.1 --max-time "$mt" --connect-timeout "$ct" "$url" >/dev/null 2>&1
    return $?
  fi
  return "$rc"
}

zme_load_targets() {
  # Prints "group<TAB>url" lines.
  # File format:
  #   group<TAB>url
  #   group url   (space is also accepted)
  # Empty lines and comments (#...) are ignored.
  local f
  f="$(zme_targets_file_default)"
  [ -f "$f" ] || die "targets file not found: $f"

  while IFS= read -r line; do
    # Strip comments.
    line="$(printf "%s" "$line" | sed 's/#.*$//')"
    # Trim.
    line="$(printf "%s" "$line" | awk '{$1=$1; print}')"
    [ -n "$line" ] || continue

    local group url
    group="$(printf "%s" "$line" | awk '{print $1}')"
    url="$(printf "%s" "$line" | awk '{print $2}')"
    [ -n "$group" ] || continue
    [ -n "$url" ] || continue
    printf "%s\t%s\n" "$group" "$url"
  done <"$f"
}

zme_run_tests() {
  # $1 - group filter: "all" or exact group name
  # Returns 0 if all selected targets pass.
  # Use a subshell so traps are local and never clobber caller traps.
  (
    set -eu
    local group_filter="${1:-all}"

    require_cmd curl

    local tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/zme-targets.XXXXXX")" || die "mktemp failed"
    # shellcheck disable=SC2064
    trap 'rm -f "${tmp:-}" 2>/dev/null || true' INT TERM EXIT

    # Pre-select targets to avoid subshell/counter issues in POSIX sh.
    zme_load_targets | while IFS="$(printf '\t')" read -r group url; do
      if [ "$group_filter" != "all" ] && [ "$group" != "$group_filter" ]; then
        continue
      fi
      printf "%s\t%s\n" "$group" "$url" >>"$tmp"
    done

    zme_ui_echo ""
    zme_ui_echo "Running tests"
    zme_ui_echo "Group: $group_filter"
    zme_ui_echo "Timeouts: connect=$(zme_curl_connect_timeout)s, total=$(zme_curl_max_time)s per URL"
    local n
    n="$(wc -l <"$tmp" | awk '{print $1}')"
    [ -n "$n" ] || n="0"
    zme_ui_echo "Targets: $n (worst-case ~ $((n * $(zme_curl_max_time)))s)"

    if [ ! -s "$tmp" ]; then
      die "no targets selected (group=$group_filter). Check targets file."
    fi

    local failed=0
    local ok_count=0
    local fail_count=0
    while IFS="$(printf '\t')" read -r group url; do
      # Print a full line before the request so it is visible immediately (avoids "looks stuck").
      zme_ui_echo "  - $group: $url"
      if zme_test_url "$url"; then
        ok_count=$((ok_count + 1))
        zme_ui_echo "    OK"
      else
        failed=1
        fail_count=$((fail_count + 1))
        zme_ui_echo "    FAIL"
      fi
    done <"$tmp"

    zme_ui_echo ""
    zme_ui_echo "Summary: ok=$ok_count fail=$fail_count"

    [ "$failed" -eq 0 ]
  ) 
}


