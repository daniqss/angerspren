# The bar and the tray menus under the real Hyprland of the test VM (nix/vm.nix), with real input and
# fake batteries, network, bluetooth and tray items.
#
#   blood build shell.main -o build/angerspren && blood build wayland.probe.main -o build/wprobe
#   vm -o OUT pkg/shell/testdata/bar.sh build/angerspren build/wprobe pkg/shell/testdata/bar_{mocks,tray}.py
set -u
type vm-in > /dev/null || exit 2  # only exists in the vm: this takes over the pointer
out=~/out failures=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: got '$2', want '$3'"; failures=$((failures + 1)); fi; }
# the command prints this within three seconds
soon() { local what=$1 want=$2 got=; shift 2; for _ in $(seq 30); do got=$("$@" 2>/dev/null); [ "$got" = "$want" ] && break; sleep 0.1; done; check "$what" "$got" "$want"; }

cat > settings.json <<J
{ "terminal": ["sh", "-c", "touch /tmp/ran-\$0"], "window": { "border": 2, "gaps": 3, "rounding": 10 } }
J
mkdir -p ~/.config/mandra ~/.config/hypr "$XDG_RUNTIME_DIR/voxtype"
cp settings.json ~/.config/mandra/
echo 'function default_app(n) return hl.dsp.exec_cmd("touch /tmp/app-" .. n) end' >> ~/.config/hypr/hyprland.lua
hyprctl reload > /dev/null
./angerspren 2> $out/shell.log &
shell=$!
soon "the bar reserves its width" 41 sh -c "hyprctl monitors -j | jq '.[0].reserved[0]'"
grim $out/bare.png

# where things are: 9 tiles of 28 pixels with gaps of 6 from 48 down
tile() { vm-in move 20 $((62 + ($1 - 1) * 34)); sleep 0.2; }
on() { hyprctl monitors -j | jq ".[$1].activeWorkspace.id"; }
# count of pixels of color $2 in crop $1
count() { grim -t ppm - | magick - -crop "$1" +repage -fill black +opaque "$2" -fill white -opaque "$2" -format '%[fx:round(mean*w*h)]' info:; }
some() { [ "$(count "$1" "$2")" -gt "$3" ] && echo yes; }

tile 4; vm-in press; soon "a press shows the workspace" 4 on 0; vm-in release
vm-in scroll 1; soon "the wheel goes up through them" 3 on 0
vm-in scroll -2; soon "and down" 5 on 0
tile 2; vm-in click right; soon "a right click opens the default app" yes sh -c "[ -e /tmp/app-2 ] && echo yes"
check "and stays here" "$(on 0)" 5

# the lowest indicators, up from the bottom: power, clock, then the microphone and the sound
muted() { wpctl get-volume "$1" | grep -o MUTED; }
volume() { wpctl get-volume "$1" | cut -d' ' -f2; }
speakers=@DEFAULT_AUDIO_SINK@ mic=@DEFAULT_AUDIO_SOURCE@
wpctl set-volume $speakers 0.5; wpctl set-volume $mic 0.5; sleep 0.5
vm-in move 20 927; sleep 0.5; vm-in click; soon "a click mutes the microphone" MUTED muted $mic
vm-in click; soon "another one doesn't" "" muted $mic
vm-in scroll 1; soon "a notch is 6%" 0.56 volume $mic
# it has moved up: the label of the microphone folds in
vm-in move 20 900; sleep 0.5; vm-in click; soon "a click mutes the sound" MUTED muted $speakers
vm-in scroll -1; soon "the wheel lowers it" 0.44 volume $speakers
vm-in move 900 500; sleep 0.5

echo idle > "$XDG_RUNTIME_DIR/voxtype/state"
soon "dictation shows up" yes some 40x40+0+906 '#e7e5e4' 0
rm "$XDG_RUNTIME_DIR/voxtype/state"
for s in upower networkmanager bluez5; do python3 bar_mocks.py start $s; done
python3 bar_mocks.py wifi 60; python3 bar_mocks.py battery 15 2; python3 bar_mocks.py device "Test phone" on
sleep 0.7; grim $out/mocks.png
# above the clock: separator, battery with its label, separator, bluetooth, network
vm-in move 20 914; sleep 0.5; vm-in click; soon "the battery opens its program" yes sh -c "[ -e /tmp/ran-btm ] && echo yes"
check "a low battery is red" "$(some 40x50+0+885 '#ffb4ab' 20)" yes
python3 bar_mocks.py battery 80 1; sleep 0.5
check "a charging one isn't" "$(some 40x60+0+885 '#ffb4ab' 0)" ""
python3 bar_mocks.py stop upower
# away first: labels unfold under the pointer and move what is above them
vm-in move 900 500; sleep 0.7
vm-in move 20 898; sleep 0.5; vm-in click; soon "the network opens its program" yes sh -c "[ -e /tmp/ran-nmtui ] && echo yes"
python3 bar_mocks.py stop networkmanager; python3 bar_mocks.py stop bluez5
vm-in move 900 500; sleep 0.7

# the tray: icons end 14 + 1 + 14 above the sound, whose box starts at 886
python3 bar_tray.py "" pixels > $out/tray.log 2>&1 &
tray=$!
soon "the tray shows the pixels of an item" yes some 40x40+0+830 '#ff0000' 200
grim $out/tray.png
vm-in move 20 849; sleep 0.2; vm-in click; soon "a left click activates" 1 grep -c Activate $out/tray.log
vm-in click right; sleep 0.7; grim $out/menu.png
check "a right click opens the menu" "$(some 40x300+50+560 '#ff8800' 200)" yes
soon "the app hears of it" 1 grep -c 'Event 0 opened' $out/tray.log
# entries from the bottom of the icon, 857, up: 6 of padding, then 32 each
# in two steps, because the menu moves up under a still pointer when it grows
entry() { for x in 140 150; do vm-in move $x $((857 - 6 - 15 - ($1 - 1) * 32)); sleep 0.1; done; }
entry 3; vm-in click; soon "a submenu opens" 1 grep -c 'Event 6 opened' $out/tray.log
sleep 0.3; grim $out/submenu.png
entry 3; vm-in click; soon "an entry of it is clicked" 1 grep -c 'Event 7 clicked\|Event 8 opened' $out/tray.log
vm-in move 900 500; soon "the menu closes when the pointer leaves" "" some 40x300+50+500 '#ff8800' 0
soon "and the app hears that too" 1 grep -c 'Event 0 closed' $out/tray.log
vm-in move 20 849; sleep 0.2; vm-in click right; sleep 0.5; kill $tray
soon "the menu goes with its app" "" some 40x300+50+560 '#ff8800' 0
vm-in move 900 500

# a drag from another program: the probe's bar is right of ours
./wprobe 2> $out/wprobe.log &
probe=$!
sleep 1
grim $out/probe.png
vm-in move 60 900; sleep 0.2; vm-in press right; sleep 0.3; for i in $(seq 20); do vm-in move $((60 - i * 2)) $((900 - i * 31)); done
vm-in move 20 264; tile 7; soon "a drag resting on a workspace switches to it" 7 on 0
vm-in release right; kill $probe; sleep 0.5
vm-in move 900 500

hyprctl output create headless > /dev/null
soon "a new monitor gets a bar" 41 sh -c "hyprctl monitors -j | jq '.[1].reserved[0]'"
sleep 0.5; hyprctl monitors -j | jq -c '.[] | [.id, .name, .activeWorkspace.id, .x]'
second=$(hyprctl monitors -j | jq -r '.[1].name')
grim -o "$second" $out/second.png
hyprctl dispatch "hl.dsp.cursor.move({ x = $(hyprctl monitors -j | jq '.[1].x') + 20, y = 62 })" > /dev/null; sleep 0.3
vm-in click; soon "its workspaces open on it" 1 on 1
check "and the first keeps its own" "$(on 0)" 7
hyprctl output remove "$second" > /dev/null; sleep 0.5

ticks() { awk '{ print $14 + $15 }' /proc/$shell/stat; }
hyprctl dispatch "hl.dsp.cursor.move({ x = 900, y = 500 })" > /dev/null; sleep 1
before=$(ticks); sleep 3; check "an idle bar uses no processor time" "$(ticks)" "$before"
kill -0 $shell 2>/dev/null; check "the shell never died" $? 0
cat $out/shell.log
echo "failures: $failures"
[ $failures = 0 ]
