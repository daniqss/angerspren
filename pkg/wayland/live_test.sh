# Drives the probe under the real Hyprland of the test VM (nix/vm.nix) and checks what the
# compositor made of it. Positions are logical pixels, so it holds at any scale.
#
#   blood build wayland.probe.main -o build/probe && vm -o OUT pkg/wayland/live_test.sh build/probe
set -euo pipefail
type vm-in > /dev/null  # only exists in the vm: this takes over the pointer and the keyboard
log=~/out/probe.log
LANG=en_US.UTF-8 ./probe 2> "$log" &
pid=$!

failures=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: got '$2', want '$3'"; failures=$((failures + 1)); fi; }
# the event must reach the probe within two seconds
sees() { for _ in $(seq 40); do grep -qE "$2" "$log" && { echo "ok    $1"; return; }; sleep 0.05; done; echo "FAIL  $1: no $2"; failures=$((failures + 1)); }
# a pixel of the last `shot`, in physical pixels so nothing is resampled
shot() { grim -t ppm ~/out/shot.ppm; }
raw() { tail -c +$(($(head -n 3 ~/out/shot.ppm | wc -c) + 1 + ($2 * mode_width + $1) * 3)) ~/out/shot.ppm | { head -c 3; cat > /dev/null; } | od -An -tu1 | xargs; }
pixel() { shot; raw "$(jq -n "$1 * $scale | floor")" "$(jq -n "$2 * $scale | floor")"; }
layer() { hyprctl layers -j | jq -r --arg n "$1" '.[].levels | to_entries[] | select(any(.value[]; .namespace == $n)) | .key'; }
scale=$(hyprctl monitors -j | jq '.[0].scale')
mode_width=$(hyprctl monitors -j | jq '.[0].width')
width=$(hyprctl monitors -j | jq '.[0] | .width / .scale | floor')
height=$(hyprctl monitors -j | jq '.[0] | .height / .scale | floor')
# vm-in moves in physical pixels
goto() { vm-in move "$(jq -n "$1 * $scale")" "$(jq -n "$2 * $scale")"; sleep 0.2; }

sees "the menu is configured at the output's scale" "Configure .*width: $width, .*scale: $(jq -n "$scale * 120")"
sleep 0.5
check "the bar is red" "$(pixel 20 500)" "255 0 0"
edge=$(jq -n "40 * $scale")
check "the bar is sharp up to its last pixel" "$(raw $((edge - 1)) 500)" "255 0 0"
check "and ends there" "$([ "$(raw "$edge" 500)" != "255 0 0" ] && echo yes)" yes
check "the bar is on the top layer" "$(layer probe:bar)" 2
check "the closed menu waits in the background" "$(layer probe:menu)" 0
check "the bar reserves its width" "$(hyprctl monitors -j | jq '.[0].reserved[0]')" 40
check "the shortcut is registered" "$(hyprctl globalshortcuts | grep -c 'quickshell:menu-toggle-launcher')" 1

goto 20 500
sees "the pointer enters the bar where it is" 'PointerEnter .*x: (19|20)[.0-9]*, y: (499|500)'
vm-in scroll 1
sees "a wheel notch" 'Wheel .*dy: -?120, precise: false'
vm-in click
sees "a click" 'Button .*button: 272, pressed: true'
sleep 0.5
check "the popup is green" "$(pixel 100 550)" "0 255 0"
grim ~/out/popup.png
goto 600 600
vm-in click
sees "a click elsewhere dismisses the popup" 'PopupDone'
sleep 0.5
check "the popup is gone" "$([ "$(pixel 100 550)" != "0 255 0" ] && echo yes)" yes

vm-in key super+a
sees "the global shortcut" 'Shortcut .*pressed: true'
sees "its release" 'Shortcut .*pressed: false'
sees "the menu takes the keyboard" 'KeyboardEnter'
sleep 0.5
check "the open menu is an overlay" "$(layer probe:menu)" 3
check "the card is blue" "$(pixel $((width / 2)) $((height / 2)))" "0 0 255"
grim ~/out/menu.png
vm-in type xY
sees "typed text" 'Key .*text: "?x"?, .*pressed: true'
sees "a shifted key" 'Key .*text: "?Y"?, mods: .*shift: true.*pressed: true'
vm-in keydown b
sleep 1.2
vm-in keyup b
sees "a held key repeats" 'Key .*text: "?b"?, .*repeat: true'
repeats=$(grep -c 'repeat: true' "$log")
sleep 0.5
check "and stops with its release" "$(grep -c 'repeat: true' "$log")" "$repeats"
vm-in key esc
sees "closing gives the keyboard back" 'KeyboardLeave'
sleep 0.5
check "the closed menu is back in the background" "$(layer probe:menu)" 0
check "the card is gone" "$([ "$(pixel $((width / 2)) $((height / 2)))" != "0 0 255" ] && echo yes)" yes

goto 20 300
vm-in press right
sleep 0.3
goto 25 400
sees "our own drag hovers the bar" 'DragEnter'
sees "and moves over it" 'DragMove'
sleep 0.3
check "the icon is centred on the pointer" "$(pixel 12 387)" "0 255 0"
check "and not hanging from it" "$(pixel 30 420)" "255 0 0"
grim ~/out/drag.png
goto 600 400
sees "and is followed outside while nothing else is there" 'DragMove .*x: (599|600)'
vm-in release right
sees "and leaves when it ends" 'DragLeave'
sees "a drag dropped on nothing is cancelled" 'DragCancelled'
hyprctl output create headless EXTRA > /dev/null
sees "an output appears" 'OutputAdded .*n: [2-9]'
hyprctl output remove EXTRA > /dev/null
sees "and leaves" 'OutputRemoved'
check "the probe is still connected" "$(kill -0 $pid && echo yes)" yes
check "an idle probe sleeps" "$(a=$(cut -d' ' -f14,15 /proc/$pid/stat); s=$(grep ^voluntary /proc/$pid/status); sleep 1; [ "$a $s" = "$(cut -d' ' -f14,15 /proc/$pid/stat) $(grep ^voluntary /proc/$pid/status)" ] && echo yes)" yes

[ "$failures" = 0 ] || { echo "--- events"; cat "$log"; exit 1; }
