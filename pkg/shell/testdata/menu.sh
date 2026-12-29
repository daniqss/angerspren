# The menu's frame, launcher, clipboard and emoji pages under the real Hyprland of the test VM
# (nix/vm.nix), with real input and a real cliphist.
#
#   blood build shell.main -o build/angerspren
#   vm -o OUT pkg/shell/testdata/menu.sh build/angerspren
set -u
type vm-in > /dev/null || exit 2  # only exists in the vm: this takes over the keyboard
out=~/out failures=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: got '$2', want '$3'"; failures=$((failures + 1)); fi; }
# the command prints this within three seconds
soon() { local what=$1 want=$2 got=; shift 2; for _ in $(seq 30); do got=$("$@" 2>/dev/null); [ "$got" = "$want" ] && break; sleep 0.1; done; check "$what" "$got" "$want"; }
# several inputs without a pause between them, as fast as the kernel takes them
burst() { printf '%s\n' "$@" > "$XDG_RUNTIME_DIR/dotool"; }

# a launcher with two apps, whose scopes don't need systemd
mkdir -p bin share/applications ~/.config/mandra
printf '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done; shift; exec "$@"\n' > bin/systemd-run; chmod +x bin/systemd-run
app() { printf '[Desktop Entry]\nType=Application\nName=%s\nIcon=%s\nPath=/tmp\nExec=sh -c "pwd > /tmp/ran-%s"\n' "$2" "$3" "$1" > "share/applications/$1.desktop"; }
app zebra "Zebra crossing" foot; app quagga "Quagga" none
cat > emoji-test.txt <<E
# group: Smileys & Emotion
1F600 ; fully-qualified # 😀 E1.0 grinning face
1F601 ; fully-qualified # 😁 E0.6 beaming face
# group: Symbols
1F499 ; fully-qualified # 💙 E0.6 blue heart
1F49A ; fully-qualified # 💚 E0.6 green heart
E
echo "{ \"emojiData\": \"$PWD/emoji-test.txt\", \"window\": { \"border\": 2, \"gaps\": 3, \"rounding\": 10 } }" > ~/.config/mandra/settings.json
magick -size 300x200 xc:'#ff0000' red.png; magick -size 200x300 xc:'#00ff00' green.png
printf 'first text' | cliphist store; cliphist store < red.png; cliphist store < green.png; printf 'second text' | cliphist store
PATH=$PWD/bin:$PATH XDG_DATA_DIRS=$PWD/share:$XDG_DATA_DIRS ./angerspren 2> $out/shell.log &
shell=$!

# 3 is the overlay layer, 0 the background
level() { hyprctl layers -j | jq -r '.[].levels | to_entries[] | select(any(.value[]; .namespace == "quickshell:menu")) | .key'; }
copied() { wl-paste -n; }
color() { grim -t ppm - | magick - -crop "1x1+$1+$2" -format '%[hex:u.p{0,0}]' info:; }
soon "the closed menu waits in the background" 0 level
vm-in move 1800 1000

# after it has read the others; the next opening reads them again
app okapi Okapi none
burst "key super+a" "type zeb" "key enter"
soon "typing right after the shortcut loses nothing" /tmp cat /tmp/ran-zebra
soon "starting an app closes the menu" 0 level
check "it was counted" "$(cat ~/.local/share/angerspren/launches.json)" '{"counts":{"zebra":1}}'
vm-in key super+a; soon "it opens over everything" 3 level
sleep 1.5; vm-in type okapi; vm-in key enter
soon "an app installed meanwhile is there" /tmp cat /tmp/ran-okapi
vm-in key super+a; vm-in key super+v; soon "another shortcut switches the page" 3 level
vm-in key super+v; soon "the same one closes" 0 level
vm-in key super+a; soon "open" 3 level; vm-in key esc; soon "escape closes" 0 level
vm-in key super+a; soon "open" 3 level; vm-in click; soon "a click outside closes" 0 level
vm-in key super+a; vm-in move 960 795; vm-in click; sleep 0.3; check "one between the tabs doesn't" "$(level)" 3
vm-in key esc; vm-in move 1800 1000

# newest first: second text, green, red, first text
vm-in key super+v; vm-in type FIRST; vm-in key enter; soon "enter copies what was searched for" "first text" copied
vm-in key super+v; sleep 1; vm-in key down; sleep 1; grim $out/clipboard.png
check "an image has a thumbnail" "$(color 645 414)" 00FF00
check "and a preview" "$(color 1130 520)" 00FF00
vm-in key enter; soon "enter copies the image" "$(md5sum < green.png)" sh -c "wl-paste -t image/png | md5sum"
vm-in key super+v; sleep 0.5; vm-in key shift+delete; vm-in key esc
soon "shift+delete removes the entry" 0 sh -c "cliphist list | grep -c 'second text'"

# the terminal under the menu types the name of what is dropped on it
foot -a target -W 400x40 sh -c 'stty raw -echo; cat > /tmp/dropped' & sleep 1
hyprctl dispatch "hl.dsp.window.fullscreen()" > /dev/null; sleep 0.5
vm-in key super+v; sleep 1; vm-in move 800 356; vm-in press; vm-in move 830 380; vm-in move 850 400
soon "a drag uncovers the desktop" 0 level
vm-in move 900 600; sleep 0.3; grim $out/drag.png; vm-in move 910 610; vm-in release
soon "an image is dropped as a file" 1 grep -c "clipboard/clipboard-" /tmp/dropped
hyprctl dispatch "hl.dsp.window.kill()" > /dev/null

printf okapi | wl-copy; rm -f /tmp/ran-okapi
vm-in key super+a; vm-in key ctrl+v; sleep 0.5; vm-in key enter; soon "ctrl+v pastes into the search" /tmp cat /tmp/ran-okapi
vm-in key super+a; vm-in type quagga; vm-in key ctrl+a; vm-in key ctrl+c; soon "ctrl+c copies from it" quagga copied
vm-in key esc

burst "key super+e" "type heart" "key right" "key enter"; soon "an emoji is copied" 💚 copied
check "and remembered" "$(cat ~/.local/share/angerspren/emoji.json)" '{"used":["💚"]}'
vm-in key super+e; sleep 0.5; grim $out/emoji.png; vm-in key enter; soon "the recent ones come first" 💚 copied

vm-in key super+v; sleep 0.5; vm-in move 1287 296; vm-in click; vm-in key esc; soon "the broom wipes the history" 0 sh -c "cliphist list | wc -l"

# an idle shell sleeps: jiffies spent in two seconds
spent() { awk '{print $14 + $15}' /proc/$shell/stat; }
sleep 1; before=$(spent); sleep 2; check "closed, it doesn't use the processor" "$(($(spent) - before < 3))" 1
vm-in key super+a; sleep 1.5; before=$(spent); sleep 2; check "nor open" "$(($(spent) - before < 3))" 1
kill $shell; cat $out/shell.log
exit $((failures > 0))
