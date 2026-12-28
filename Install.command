#!/bin/zsh
emulate -L zsh
setopt errexit pipefail
ZAPRET_ROOT="${0:A:h}"
source "$ZAPRET_ROOT/utils/lib.sh"
load_config
ensure_user_lists
ensure_language
print
title "$(_ install_title)"
print "$(_ install_note)"
print
install_service
print
info "$(_ install_done)"
pause
