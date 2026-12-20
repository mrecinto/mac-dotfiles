#!/bin/sh
set -eu
[ "${SENDER:-}" = mouse.clicked ] || exit 0
workspace="$HOME/.config/aerospace/scripts/workspace.sh"
sid=${NAME#*.}
if [ "$BUTTON" = middle ]; then
  if [ "$NAME" = special ]; then
    sid=$(aerospace list-workspaces --focused)
    case "$sid" in W|A|S|D|I|O) ;; *) exit 0 ;; esac
  fi
  exec "$workspace" close "$sid"
fi
[ "$BUTTON" = left ] || exit 0
case "$NAME" in
  special) exec pkill -USR1 -x sb-menu-bridge ;;
  special.*) exec "$workspace" special "$sid" ;;
  space.*) exec "$workspace" numbered "$sid" ;;
esac
