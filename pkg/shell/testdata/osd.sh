# The volume panel and the notification cards with real keys, a real pointer, a real PipeWire and a fake
# player. Run it in the microVM, never on a desktop:
#   blood build shell.main -o build/angerspren
#   vm -o out pkg/shell/testdata/osd.sh build/angerspren pkg/services/testdata/fake_player.py
export PIPEWIRE_DEBUG=0
bad=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1: $3"; else echo "FAIL $1: wanted '$2', got '$3'"; bad=1; fi; }
shot() { grim ~/out/"$1".png; }
pixel() { grim -g "$1,$2 1x1" - | magick - -format '%[hex:p{0,0}]' info:; }
vol() { wpctl get-volume "$1" | sed 's/Volume: //'; }
setvol() { wpctl set-volume @DEFAULT_AUDIO_SINK@ "$1"; }
click() { vm-in move "$1" "$2"; vm-in click; sleep 0.4; }
away() { vm-in move 900 600; }
# panels and cards have the theme's background, the empty screen a lighter one
is() { [ "$(pixel "$1" "$2")" = 0F1014 ] && echo yes || echo no; }
slim() { is 1915 540; }
full() { is 1560 "$1"; }
# a dot at rest is 4 wide around 1888
grown() { grim -g "1881,540 1x64" - | magick - txt: | grep -q '#AFC6FF' && echo yes || echo no; }
cavas() { pgrep -xc cava; }
# what `cmd..` says once it says `want`, or after 5 s whatever it says then. A loaded machine (CI, or
# every check at once) is slower from a change to PipeWire to the shell to the screen than any fixed sleep
until_is() { local want=$1 got; shift; for _ in $(seq 50); do got=$("$@"); [ "$got" = "$want" ] && break; sleep 0.1; done; echo "$got"; }
# sleeps until `s` seconds after the mark, so slow checks before don't push the next one later
mark() { t0=$(date +%s.%N); }
by() { sleep "$(awk -v t0="$t0" -v s="$1" -v now="$(date +%s.%N)" 'BEGIN { d = t0 + s - now; print (d > 0 ? d : 0) }')"; }

mkdir -p ~/.config/angerspren
echo '{ "wallpaper": "", "window": { "gaps": 3, "border": 2, "rounding": 10 } }' > ~/.config/angerspren/settings.json
magick -size 600x600 xc:orange cover.png
head -c 20000000 /dev/urandom > noise.raw
for _ in $(seq 100); do wpctl get-volume @DEFAULT_AUDIO_SINK@ > /dev/null 2>&1 && break; sleep 0.1; done
setvol 0.4; away
./angerspren > ~/out/angerspren.log 2>&1 &
shell=$!
for _ in $(seq 100); do hyprctl globalshortcuts | grep -q menu-toggle-power && break; sleep 0.2; done
sleep 3
ok "the start shows nothing" no "$(slim)"

echo "== volumes"
# how long the panel stays is osd_tests' business; here it must come and go on the real thing
setvol 0.6; ok "a volume shows the panel" yes "$(until_is yes slim)"; shot slim
sleep 1.8; ok "and it goes" no "$(until_is no slim)"
wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 1; ok "muting the microphone too" yes "$(until_is yes slim)"
wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 0; sleep 1.8; ok "gone again" no "$(until_is no slim)"
setvol 0.6; sleep 0.8; ok "the same volume is no news" no "$(slim)"

echo "== the player"
mkfifo player; python3 fake_player.py < player > player.log 2>&1 & exec 7> player
# python and dbus take seconds to start on a busy machine, and the first song shows the panel for four
for _ in $(seq 100); do grep -q "player ready" player.log && break; sleep 0.2; done
sleep 8; ok "no cava without the panel" 0 "$(cavas)"
pw-cat -p -a --format s16 --volume 0.5 noise.raw 2> /dev/null 7>&- &
echo "track Second file://$PWD/cover.png" >&7; mark
ok "a song shows its cover" FFA500 "$(until_is FFA500 pixel 1888 500)"
ok "cava runs" 1 "$(until_is 1 cavas)"
# the cheap checks first, timed from the song: grabbing the whole screen takes long on a slow machine
by 2.3; ok "still there after more than two seconds" yes "$(slim)"
ok "the bars have grown" yes "$(until_is yes grown)"; shot bars
by 4.7; ok "gone after four" no "$(until_is no slim)"; ok "and cava with it" 0 "$(until_is 0 cavas)"

echo "== the full layout"
setvol 0.5; sleep 0.6; vm-in move 1890 540; sleep 3; shot full; ok "hovering keeps it, grown" yes "$(full 540)"
top=425
click 1733 $((top + 45)); ok "a click on the slider" 0.50 "$(until_is 0.50 vol @DEFAULT_AUDIO_SINK@)"
vm-in press; for x in 1700 1650 1565; do vm-in move $x 600; done; vm-in release; sleep 0.4
ok "a drag, even beside it" 0.00 "$(until_is 0.00 vol @DEFAULT_AUDIO_SINK@)"
vm-in move 1733 $((top + 45)); vm-in scroll 1; sleep 0.3; ok "the wheel" 0.05 "$(until_is 0.05 vol @DEFAULT_AUDIO_SINK@)"
click 1578 $((top + 44)); ok "the icon mutes" "0.05 [MUTED]" "$(until_is "0.05 [MUTED]" vol @DEFAULT_AUDIO_SINK@)"
click 1578 $((top + 44)); until_is 0.05 vol @DEFAULT_AUDIO_SINK@ > /dev/null
click 1578 $((top + 92)); ok "and the microphone" "1.00 [MUTED]" "$(until_is "1.00 [MUTED]" vol @DEFAULT_AUDIO_SOURCE@)"
click 1578 $((top + 92)); until_is 1.00 vol @DEFAULT_AUDIO_SOURCE@ > /dev/null
told() { sed -n 's/^player \([A-Z]\)/\1/p' player.log | xargs; }
click 1611 $((top + 166)); click 1719 $((top + 192)); click 1757 $((top + 192)); click 1680 $((top + 192))
ok "the player was told" "Pause Pause Next" "$(until_is "Pause Pause Next" told)"
away; sleep 0.8; ok "leaving dismisses" no "$(until_is no full 540)"
for y in 245 700 835; do
  setvol 0.3; sleep 0.2; setvol 0.5; sleep 0.5; vm-in move 1890 $y; sleep 2; ok "coming in at $y keeps it" yes "$(full $((y < 260 ? 260 : y > 820 ? 820 : y)))"
  shot full-$y; away; sleep 0.8; until_is no slim > /dev/null
done
exec 7>&-; sleep 1; setvol 0.4; sleep 0.8; shot slim-again; ok "no cover without a player" no "$(is 1853 540)"; sleep 2

echo "== notifications"
dbus-monitor --session "interface='org.freedesktop.Notifications',member='NotificationClosed'" >> closed.log 2> /dev/null &
# what was closed since the last `: > closed.log`, as id:reason
closes() { grep -A2 'member=NotificationClosed' closed.log | awk '/uint32/ { printf "%s%s", $2, n++ % 2 ? " " : ":" }' | xargs; }
cards() { hyprctl layers | grep -c quickshell:notifications; }
sleep 0.5; : > closed.log
one=$(notify-send -p -t 1500 One "a body"); ok "a card" yes "$(until_is yes is 1100 40)"
sleep 1.1; ok "its time ran out" "$one:1" "$(until_is "$one:1" closes)"; : > closed.log; ok "no surface is left" 0 "$(until_is 0 cards)"
two=$(notify-send -p Two); until_is yes is 1100 40 > /dev/null; click 980 40; ok "a click dismisses" "$two:2" "$(until_is "$two:2" closes)"; : > closed.log; away
# long enough for the pointer to get there on a busy machine; the card must outlive it under the pointer
three=$(notify-send -p -t 3000 Three); until_is yes is 1100 40 > /dev/null; vm-in move 980 40; sleep 3.5; ok "it waits for the pointer" "" "$(closes)"
ok "still there" yes "$(is 1100 40)"; away; ok "and goes on without it" "$three:1" "$(until_is "$three:1" closes)"; : > closed.log
notify-send -t 60000 -i nowhere "No such icon" "text"; sleep 0.4; shot no-icon
notify-send -t 60000 -h string:image-path:"$PWD/cover.png" Picture "with a file"; sleep 0.5; ok "a picture" FFA500 "$(pixel 857 126)"
notify-send -t 60000 "Long" "$(head -c 100000 /dev/zero | tr '\0' 'x') $(printf '\xe2\x80\xae%.0s' $(seq 200))"
mkfifo pipe; for f in /dev/zero "$PWD/pipe" "$PWD"; do notify-send -t 60000 -h string:image-path:"$f" "Not a picture"; done
for i in $(seq 60); do notify-send -t 60000 "Card $i" "text $i"; done; sleep 1; shot many
ok "the shell is alive" yes "$(kill -0 $shell && echo yes)"
python3 - <<'P'
# dismisses all of them
import dbus
n = dbus.Interface(dbus.SessionBus().get_object("org.freedesktop.Notifications", "/org/freedesktop/Notifications"), "org.freedesktop.Notifications")
for i in range(1, 100): n.CloseNotification(i)
P
sleep 0.5; ok "all closed" 0 "$(cards)"

echo "== rest"
kill -0 $shell || { cat ~/out/angerspren.log; exit 1; }
sleep 1; ticks() { awk '{ print $14 + $15 }' /proc/$shell/stat; }
a=$(ticks); n=$(awk '/^voluntary/ { print $2 }' /proc/$shell/status); sleep 10
echo "10 s of rest: $(($(ticks) - a)) ticks, $(($(awk '/^voluntary/ { print $2 }' /proc/$shell/status) - n)) wakeups"
ok "the shell sleeps" yes "$([ $(($(ticks) - a)) -le 3 ] && echo yes || echo no)"
ok "no zombies" 0 "$(ps -eo ppid,stat | awk -v p=$shell '$1 == p && $2 ~ /Z/' | wc -l)"
kill $shell; wait $shell 2> /dev/null
exit $bad
