#!/bin/sh
set -eu

helper_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_file="$helper_dir/menu-bridge.swift"
. "$CONFIG_DIR/theme/colors.sh"
export THEME_CACHE PRIMARY SURFACE_TINT ON_BACKGROUND ON_PRIMARY SURFACE_VARIANT ERROR
mkdir -p "$THEME_CACHE"
renderer="$helper_dir/WorkspaceBar.swift"
source_version=$(cat "$source_file" "$renderer" | cksum | awk '{print $1}')
build_root="${TMPDIR:-/tmp}/sketchybar-menu-bridge-$(id -u)"
cache_dir="$build_root/$source_version"
mkdir -p "$cache_dir"
if [ ! -x "$cache_dir/sb-menu-bridge" ]; then
  # Keep the bar visible if compilation fails; reuse modules across source edits.
  sketchybar --bar hidden=off y_offset=0
  cp "$source_file" "$cache_dir/main.swift"
  xcrun swiftc -O -module-cache-path "$build_root/modules" "$cache_dir/main.swift" "$renderer" -o "$cache_dir/sb-menu-bridge"
fi
exec "$cache_dir/sb-menu-bridge" "$(command -v sketchybar)" "$(command -v aerospace || true)"
