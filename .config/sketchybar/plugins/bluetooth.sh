#!/bin/bash
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
dir=$(dirname "$0")
. "$dir/../theme/colors.sh"
bar() { sketchybar --set bluetooth "$@"; }
update_icon() {
  if [[ $power == 0 ]]; then
    bar icon=󰂲 icon.color=0xff999fa6
  elif [[ $power != 1 ]]; then
    bar icon=󰂯 icon.color="$ERROR"
  elif jq -e 'any(.[]; .connected == true or .connected == 1)' <<< "$devices" >/dev/null; then
    bar icon=󰂱 icon.color="$PRIMARY"
  else
    bar icon=󰂯 icon.color=0xff64b5ff
  fi
}
case "${1:-$SENDER}" in
  routine|forced|system_woke)
    power=$(blueutil --power)
    [[ $power == 1 ]] && devices=$(blueutil --paired --format json)
    update_icon
    exit ;;
  mouse.exited.global) bar popup.drawing=off; exit ;;
  mouse.clicked)
    if sketchybar --query bluetooth | jq -e '.popup.drawing == "on" or .popup.drawing == true' >/dev/null; then
      bar popup.drawing=off
      exit
    fi ;;
  connect|disconnect)
    [[ $2 =~ ^[[:xdigit:]]{2}([:-][[:xdigit:]]{2}){5}$ ]] || exit 1
    sketchybar --set "bt_device.$2" label="Working…" click_script=""
    want=0
    [[ $1 == connect ]] && want=1
    blueutil "--$1" "$2"
    for i in {1..10}; do
      [[ $(blueutil --is-connected "$2") == "$want" ]] && break
      sleep 0.5
    done
    [[ $(blueutil --is-connected "$2") == "$want" ]] || failure="$2" ;;
  *) exit ;;
esac
args=(--remove '/^bt_device\..*/')
row() {
  args+=(--add item "bt_device.$1" popup.bluetooth --set "bt_device.$1"
    icon="$2" icon.color="$3" icon.font="JetBrainsMono Nerd Font:Regular:14.0"
    label="$4" label.font="JetBrainsMono Nerd Font:Regular:14.0" click_script="$5")
}
power=$(blueutil --power)
if [[ $power == 0 ]]; then
  message="Bluetooth is off"
elif [[ $power != 1 ]] || ! devices=$(blueutil --paired --format json) ||
     ! jq -e 'type=="array"' <<< "$devices" >/dev/null; then
  message="Check Bluetooth access"
else
  while IFS=$'\t' read -r address connected name; do
    [[ $address =~ ^[[:xdigit:]]{2}([:-][[:xdigit:]]{2}){5}$ ]] || continue
    action=connect title=Connect dot=○ color=$ON_BACKGROUND
    if [[ $connected == true || $connected == 1 ]]; then
      action=disconnect title=Disconnect dot=● color=$PRIMARY
    fi
    [[ $address == "$failure" ]] && title="Failed · Retry" && color=$ERROR
    row "$address" "$dot" "$color" "${name:-$address}   $title" "\"$dir/bluetooth.sh\" $action $address"
    found=1
  done < <(jq -r '.[] | [.address,.connected,(.name // .address | gsub("[[:cntrl:]]";" "))] | @tsv' <<< "$devices")
  [[ $found ]] || message="No paired devices"
fi
update_icon
row settings 󰂯 "$PRIMARY" "${message:+$message · }Bluetooth Settings…" "open x-apple.systempreferences:com.apple.BluetoothSettings"
[[ $SENDER == mouse.clicked && $# == 0 ]] && args+=(--set bluetooth popup.drawing=on)
sketchybar "${args[@]}"
