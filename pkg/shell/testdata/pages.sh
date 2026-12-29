# The sound, bluetooth and power pages with real keys, a real pointer and a real PipeWire, against fake
# BlueZ and UPower. Run it in the microVM, never on a desktop:
#   blood build shell.main -o build/angerspren
#   vm -o out pkg/shell/testdata/pages.sh build/angerspren pkg/shell/testdata/fake_system.py
export PIPEWIRE_DEBUG=0
bad=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1: $3"; else echo "FAIL $1: wanted '$2', got '$3'"; bad=1; fi; }
key() { for k in "$@"; do vm-in key "$k"; sleep 0.1; done; sleep 0.3; }
click() { vm-in move "$1" "$2"; vm-in click; sleep 0.4; }
shot() { grim ~/out/"$1".png; }
pixel() { grim -g "$1,$2 1x1" - | magick - -format '%[hex:p{0,0}]' info:; }
node() { pw-dump | jq -r --arg n "$1" '[.[] | select(.type == "PipeWire:Interface:Node" and .info.props["node.name"] == $n)][0].id'; }
default() { pw-metadata 0 "$1" 2> /dev/null | sed -n "s/.*value:'{\"name\":\"\([^\"]*\)\"}'.*/\1/p"; }
vol() { wpctl get-volume "$1" | sed 's/Volume: //'; }
feeds() { pw-link -l | grep -A1 "^$1:output_FL" | sed -n 's/.*|-> \([^:]*\):.*/\1/p'; }
# what `cmd..` says once it says `want`, or after 5 s whatever it says then. A loaded machine (CI, or
# every check at once) takes longer than any fixed sleep from a key to PipeWire to wpctl
until_is() { local want=$1 got; shift; for _ in $(seq 50); do got=$("$@"); [ "$got" = "$want" ] && break; sleep 0.1; done; echo "$got"; }
# the same, for anything but `old`
until_not() { local old=$1 got; shift; for _ in $(seq 50); do got=$("$@"); [ "$got" != "$old" ] && break; sleep 0.1; done; echo "$got"; }
# waits until the region `geometry` shows the same twice, so a click lands where a scroll ended
settled() { local a b; a=$(grim -g "$1" - | md5sum); for _ in $(seq 20); do sleep 0.2; b=$(grim -g "$1" - | md5sum); [ "$a" = "$b" ] && return; a=$b; done; }
# what the fake system was asked since the last time
asked() { sleep 0.3; tail -n "+$(($(cat seen) + 1))" system.log | xargs; wc -l < system.log > seen; }
echo 0 > seen
# whether the card of the menu is on the screen: its tab strip is darker than any window
opened() { [ "$(pixel 640 790)" = "$strip" ] && echo yes || echo no; }

# nothing here may end the machine: the shell finds these first
mkdir fake
for c in systemctl loginctl hyprctl; do
  printf '#!/bin/sh\necho "%s $*" >> %s/launched.log\n' $c "$PWD" > fake/$c; chmod +x fake/$c
done
python3 fake_system.py > ~/out/fake_system.txt 2>&1 &
until grep -q ready system.log 2> /dev/null; do sleep 0.2; done
for _ in $(seq 100); do [ -n "$(default default.audio.sink)" ] && break; sleep 0.1; done
play() { pw-cat -p -a -P "{ node.name = $1 application.name = \"$2\" media.name = \"$3\" }" /dev/zero 2> /dev/null & }
# the menu lists streams in the order PipeWire made them: tunes must exist before calls starts
play tunes Tunes "A Song"; until_not null node tunes > /dev/null
play calls Calls "Somebody"; until_not null node calls > /dev/null; sleep 1
tunes=$(node tunes)
wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.4; wpctl set-volume "$tunes" 0.5
vm-in move 100 1000
PATH=$PWD/fake:$PATH ./angerspren > ~/out/angerspren.log 2>&1 &
shell=$!
for _ in $(seq 100); do hyprctl globalshortcuts | grep -q menu-toggle-power && break; sleep 0.2; done
sleep 5

echo "== sound, by keyboard"
key super+s; shot sound; strip=$(pixel 640 790)
key l; ok "l is 5% louder" "0.45" "$(until_is 0.45 vol @DEFAULT_AUDIO_SINK@)"
key left h; ok "left and h are quieter" "0.35" "$(until_is 0.35 vol @DEFAULT_AUDIO_SINK@)"
key m; ok "m mutes" "0.35 [MUTED]" "$(until_is "0.35 [MUTED]" vol @DEFAULT_AUDIO_SINK@)"
key enter; ok "enter unmutes" "0.35" "$(until_is 0.35 vol @DEFAULT_AUDIO_SINK@)"
key j enter; first=$(until_not "" default default.configured.audio.sink)
key j enter; second=$(until_not "$first" default default.configured.audio.sink)
ok "enter picks one device after the other" "headset speakers" "$(printf '%s\n' "$first" "$second" | sort | xargs)"
key esc; ok "escape closes the menu" no "$(opened)"

echo "== sound, by pointer"
key super+s
# the rows of the outputs are 44 apart, the slider of the first volume goes from 658 to 1240
click 949 319; ok "a click on the slider" "0.50" "$(until_is 0.50 vol @DEFAULT_AUDIO_SINK@)"
vm-in press; for x in 1000 1050 1094; do vm-in move $x 330; done; vm-in release; sleep 0.4
ok "a drag, even beside it" "0.75" "$(until_is 0.75 vol @DEFAULT_AUDIO_SINK@)"
vm-in move 949 319; vm-in scroll 1; sleep 0.4; ok "the wheel" "0.80" "$(until_is 0.80 vol @DEFAULT_AUDIO_SINK@)"
click 636 319; ok "the icon mutes" "0.80 [MUTED]" "$(until_is "0.80 [MUTED]" vol @DEFAULT_AUDIO_SINK@)"
click 636 319; until_is 0.80 vol @DEFAULT_AUDIO_SINK@ > /dev/null
was=$(default default.configured.audio.sink)
click 800 362; one=$(until_not "$was" default default.configured.audio.sink)
click 800 406; two=$(until_not "$one" default default.configured.audio.sink)
ok "clicks pick devices" "headset speakers" "$(printf '%s\n' "$one" "$two" | sort | xargs)"
# the stream follows the new default before it can be moved away from it
before=$(until_is headset feeds tunes)
click 1180 683; vm-in scroll -9; sleep 0.8; settled 600,260,720x500; shot sound-routes
# from the bottom up: the other application is 70 high, then come three outputs of 44
click 900 566; until_not "$before" feeds tunes > /dev/null; shot sound-routed
echo "tunes went from $before to $(feeds tunes)"
target=$(pw-metadata "$tunes" 2> /dev/null | sed -n "s/.*target.object.*value:'\([0-9]*\)'.*/\1/p")
ok "the stream's metadata names the sink it feeds" "$(pw-dump | jq -r --arg s "$target" '.[] | select(.info.props["object.serial"]? == ($s | tonumber? // -1)) | .info.props["node.name"]')" "$(feeds tunes)"
ok "picking another output moved it" yes "$([ "$(feeds tunes)" != "$before" ] && echo yes)"
pkill pw-cat; sleep 1; shot sound-silent
vm-in move 100 1000; key esc

echo "== bluetooth"
asked > /dev/null
key super+b; shot bluetooth
hci=/org/bluez/hci0 d=/org/bluez/hci0/dev_00_00_00_00_00_
key enter; shot bluetooth-busy; ok "enter disconnects" "disconnect ${d}03" "$(asked)"
sleep 1.5; key j j enter; sleep 1.5; asked > /dev/null; shot bluetooth-moved
# connecting sorted it to the top, and the keyboard went along
used=$(tail -n 1 system.log | cut -d ' ' -f 2)
key enter; ok "the keyboard follows its device" "disconnect $used" "$(asked)"; sleep 1.5
key s; sleep 2; shot bluetooth-scan
still=$(grim -g "1200,276 100x52" - | md5sum); sleep 0.3
ok "the radar turns" yes "$([ "$still" != "$(grim -g "1200,276 100x52" - | md5sum)" ] && echo yes)"
key s; ok "s starts and stops a scan" "scan on scan off" "$(asked)"
click 1246 302; ok "the button scans too" "scan on" "$(asked)"; click 1246 302; asked > /dev/null
key delete; ok "delete forgets the device" "forget $used" "$(asked)"
click 1266 356; ok "the button forgets the first" "forget ${d}01" "$(asked)"
click 1289 302; ok "the power button" "set $hci Powered 0" "$(asked)"; shot bluetooth-off
click 1289 302; asked > /dev/null
vm-in move 100 1000; sleep 3; key esc
# an idle shell doesn't wake up
ticks() { awk '{ print $14 + $15 }' /proc/$shell/stat; }

echo "== power"
key super+p; shot power
key l; sleep 0.3; shot power-reboot
vm-in move 1140 440; sleep 0.4; shot power-hover
echo "batteries 12" > system.ctl; sleep 1; shot power-many
vm-in move 900 650; vm-in scroll -3; sleep 0.6; shot power-scrolled
ok "nothing ran yet" "" "$(cat launched.log 2> /dev/null)"
vm-in move 100 1000; key esc; key super+p; key right enter
ok "enter runs the action" "systemctl reboot" "$(cat launched.log)"
ok "and closes the menu" no "$(opened)"
rm launched.log; key super+p; click 1140 330
ok "a click runs one" "loginctl lock-session" "$(cat launched.log)"

vm-in move 100 1000; sleep 1.5; t=$(ticks); sleep 3
ok "afterwards the shell sleeps" "$t" "$(ticks)"
kill -0 $shell; ok "and lives" 0 $?
cp system.log ~/out/
exit $bad
