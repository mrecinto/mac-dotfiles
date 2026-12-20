#!/bin/sh
if [ "${1:-}" = --click ]; then
  . "$CONFIG_DIR/theme/colors.sh"
  # Start at full intensity and let SketchyBar animate while macOS switches.
  sketchybar --set appearance background.color="$PRIMARY" icon.y_offset=-4 \
    --animate sin 9 --set appearance icon.y_offset=4 \
    --animate sin 12 --set appearance icon.y_offset=0 \
    --animate sin 36 --set appearance background.color=0x00000000
  exec /bin/sh "$CONFIG_DIR/plugins/wallpaper.sh" --toggle
fi

if [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ]; then
  icon='🌙'
else
  icon='☀️'
fi
sketchybar --set appearance icon.font="Apple Color Emoji:Regular:18.0" icon="$icon"
