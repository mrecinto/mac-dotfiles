#!/bin/sh

case "$SENDER" in
  mouse.exited) exec sketchybar --set "$NAME" popup.drawing=off ;;
  mouse.entered) sketchybar --set "$NAME" popup.drawing=on ;;
esac

. "$CONFIG_DIR/theme/colors.sh"

status=$(pmset -g batt) || exit 0
case "$status" in
  *%*) ;;
  *) exec sketchybar --set "$NAME" popup.drawing=off drawing=off ;;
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

estimate="Calculating…"
case "$status" in
  *"; charged;"*) estimate="Battery full" ;;
  *"; not charging;"*|*"; AC attached;"*) estimate="Plugged in · Not charging" ;;
  *"; finishing charge;"*) estimate="Finishing charge" ;;
  *"; discharging;"*|*"; charging;"*)
    duration=$(printf '%s\n' "$status" | awk '
      /[0-9]+:[0-9][0-9] remaining/ {
        for (i = 1; i <= NF; i++) {
          if ($i !~ /^[0-9]+:[0-9][0-9]$/) continue
          split($i, t, ":")
          if (t[1] > 0) printf "%dh ", t[1]
          printf "%dm", t[2]
          exit
        }
      }')
    if [ -n "$duration" ]; then
      case "$status" in
        *"; charging;"*) estimate="$duration until full" ;;
        *) estimate="$duration remaining" ;;
      esac
    fi ;;
esac

sketchybar --set "$NAME" icon="$ICON" drawing=on label="${PERCENTAGE}%" icon.color="$COLOR" label.color="$COLOR" \
  --set battery.time label="$estimate"
