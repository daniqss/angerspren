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
setvol 0.6; sleep 0.8; shot slim; ok "a volume shows the panel" yes "$(slim)"
sleep 1.8; ok "and it goes" no "$(slim)"
wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 1; sleep 0.8; ok "muting the microphone too" yes "$(slim)"
wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 0; sleep 2.6; ok "gone again" no "$(slim)"
setvol 0.6; sleep 0.8; ok "the same volume is no news" no "$(slim)"

echo "== the player"
mkfifo player; python3 fake_player.py < player > player.log 2>&1 & exec 7> player
sleep 8; ok "no cava without the panel" 0 "$(cavas)"
pw-cat -p -a --format s16 --volume 0.5 noise.raw 2> /dev/null 7>&- &
echo "track Second file://$PWD/cover.png" >&7
sleep 0.5; ok "a song shows its cover" FFA500 "$(pixel 1888 500)"
ok "cava runs" 1 "$(cavas)"
sleep 1.8; shot bars; ok "the bars have grown" yes "$(grown)"
ok "still there after more than two seconds" yes "$(slim)"
sleep 2.4; ok "gone after four" no "$(slim)"; ok "and cava with it" 0 "$(cavas)"

echo "== the full layout"
setvol 0.5; sleep 0.6; vm-in move 1890 540; sleep 3; shot full; ok "hovering keeps it, grown" yes "$(full 540)"
top=425
click 1733 $((top + 45)); ok "a click on the slider" 0.50 "$(vol @DEFAULT_AUDIO_SINK@)"
vm-in press; for x in 1700 1650 1565; do vm-in move $x 600; done; vm-in release; sleep 0.4
ok "a drag, even beside it" 0.00 "$(vol @DEFAULT_AUDIO_SINK@)"
vm-in move 1733 $((top + 45)); vm-in scroll 1; sleep 0.3; ok "the wheel" 0.05 "$(vol @DEFAULT_AUDIO_SINK@)"
click 1578 $((top + 44)); ok "the icon mutes" "0.05 [MUTED]" "$(vol @DEFAULT_AUDIO_SINK@)"; click 1578 $((top + 44))
click 1578 $((top + 92)); ok "and the microphone" "1.00 [MUTED]" "$(vol @DEFAULT_AUDIO_SOURCE@)"; click 1578 $((top + 92))
click 1611 $((top + 166)); click 1719 $((top + 192)); click 1757 $((top + 192)); click 1680 $((top + 192))
ok "the player was told" "Pause Pause Next" "$(sed -n 's/^player \([A-Z]\)/\1/p' player.log | xargs)"
away; sleep 0.8; ok "leaving dismisses" no "$(full 540)"
for y in 245 700 835; do
  setvol 0.3; sleep 0.2; setvol 0.5; sleep 0.5; vm-in move 1890 $y; sleep 2; ok "coming in at $y keeps it" yes "$(full $((y < 260 ? 260 : y > 820 ? 820 : y)))"
  shot full-$y; away; sleep 0.8
done
exec 7>&-; sleep 1; setvol 0.4; sleep 0.8; shot slim-again; ok "no cover without a player" no "$(is 1853 540)"; sleep 2

echo "== notifications"
dbus-monitor --session "interface='org.freedesktop.Notifications',member='NotificationClosed'" >> closed.log 2> /dev/null &
closed() { sleep 0.3; grep -A2 'member=NotificationClosed' closed.log | awk '/uint32/ { printf "%s%s", $2, n++ % 2 ? " " : ":" }'; : > closed.log; }
cards() { hyprctl layers | grep -c quickshell:notifications; }
sleep 0.5; closed > /dev/null
one=$(notify-send -p -t 1500 One "a body"); sleep 0.4; ok "a card" yes "$(is 1100 40)"
sleep 1.7; ok "its time ran out" "$one:1" "$(closed | xargs)"; ok "no surface is left" 0 "$(cards)"
two=$(notify-send -p Two); sleep 0.3; click 980 40; ok "a click dismisses" "$two:2" "$(closed | xargs)"; away
three=$(notify-send -p -t 1000 Three); sleep 0.2; vm-in move 980 40; sleep 2; ok "it waits for the pointer" "" "$(closed | xargs)"
ok "still there" yes "$(is 1100 40)"; away; sleep 1.2; ok "and goes on without it" "$three:1" "$(closed | xargs)"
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
