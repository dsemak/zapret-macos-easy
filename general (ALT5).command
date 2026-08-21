#!/bin/zsh
# Double-click in Finder — same idea as Flowseal general*.bat
emulate -L zsh
ZAPRET_ROOT="${0:A:h}"
exec /bin/zsh "$ZAPRET_ROOT/utils/run-strategy.sh" "${0:t:r}"
