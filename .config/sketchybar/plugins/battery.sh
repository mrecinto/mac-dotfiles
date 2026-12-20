#!/bin/sh

. "$CONFIG_DIR/theme/colors.sh"

status=$(pmset -g batt) || exit 0
case "$status" in
  *%*) ;;
  *) exec sketchybar --set "$NAME" drawing=off ;;
esac
charge=${status%%\%*}
PERCENTAGE=${charge##*[!0-9]}

case "${PERCENTAGE}" in
  9[0-9]|100) ICON=""
  ;;
  [6-8][0-9]) ICON=""
  ;;
  [3-5][0-9]) ICON=""
  ;;
  [1-2][0-9]) ICON=""
  ;;
  *) ICON=""
esac

COLOR="$ON_BACKGROUND"
if [ "${status#*AC Power}" != "$status" ]; then
  COLOR="$PRIMARY"
  ICON=""
elif [ "$PERCENTAGE" -le 20 ]; then
  COLOR="$ERROR"
fi

# The item invoking this script (name $NAME) will get its icon and label
# updated with the current battery status
sketchybar --set "$NAME" icon="$ICON" drawing=on label="${PERCENTAGE}%" icon.color="$COLOR" label.color="$COLOR"
