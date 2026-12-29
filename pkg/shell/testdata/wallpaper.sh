# Wallpapers: fades, films, broken files, and settings rewritten while running. In the microVM:
#   blood build shell.main -o build/angerspren
#   vm -o out pkg/shell/testdata/wallpaper.sh build/angerspren
export PIPEWIRE_DEBUG=0
bad=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1: $3"; else echo "FAIL $1: wanted '$2', got '$3'"; bad=1; fi; }
pixel() { grim -g "1000,500 1x1" - | magick - -format '%[hex:p{0,0}]' info:; }
C=~/.config/angerspren
use() { jq -n --arg w "$1" '{ wallpaper: $w }' > $C/new; mv $C/new $C/settings.json; }
# the colors seen in $1 looks, in order, without repeats
seen() { for _ in $(seq "$1"); do pixel; echo; done | uniq | xargs; }
painters() { pgrep -fc '^/proc/self/exe paint'; }
mkdir -p $C
magick -size 3840x2160 xc:red -quality 95 red.jpg
magick -size 5000x3000 xc:blue "blue #é.png"
magick -size 300x200 xc:'rgba(0,255,0,0.5)' half.png
magick -delay 50 -size 480x270 xc:red xc:lime xc:blue -loop 0 film.gif
magick -delay 50 -size 480x270 xc:cyan xc:magenta -loop 0 -define webp:lossless=true film.webp
magick -size 1920x1080 plasma:red-blue plasma:green-white -set delay 5 -loop 0 big.gif
echo nonsense > broken.jpg

use "$PWD/red.jpg"
./angerspren > ~/out/angerspren.log 2>&1 &
shell=$!
sleep 6; ok "a picture" FE0000 "$(pixel)"; ok "its painter is gone" 0 "$(painters)"
use "file://$PWD/blue%20%23é.png"; colors=$(seen 12)
case $colors in FE0000*0000FF) ok "a fade" 1 1 ;; *) ok "a fade from red to blue" "FE0000 .. 0000FF" "$colors" ;; esac
[ "$(echo "$colors" | wc -w)" -gt 2 ] || echo "note: no look fell into the fade ($colors)"
case $colors in *0F1014*) ok "nothing in between" "" "$colors" ;; esac
use "$PWD/broken.jpg"; sleep 1.5; ok "a broken file keeps the old picture" 0000FF "$(pixel)"
sleep 1; ok "and is reported once" 1 "$(grep -c "can't show wallpaper $PWD/broken.jpg" ~/out/angerspren.log)"
use "$PWD/nothing.png"; sleep 1.5; ok "so does a missing one" 0000FF "$(pixel)"
use "$PWD/half.png"; sleep 2; ok "transparency shows the theme" 07880A "$(pixel)"
use "$PWD/film.gif"; sleep 1.5
ok "a GIF plays" "0000FF 00FF00 FF0000" "$(for _ in $(seq 16); do pixel; echo; done | sort -u | xargs)"
use "$PWD/film.webp"; sleep 1.5
ok "a WebP plays" "00FFFF FF00FF" "$(for _ in $(seq 12); do pixel; echo; done | sort -u | xargs)"
ok "by one painter" 1 "$(painters)"
ticks() { awk '{ print $14 + $15 }' /proc/$1/stat; }
use "$PWD/big.gif"; sleep 3; painter=$(pgrep -f '^/proc/self/exe paint'); a=$(ticks $shell) b=$(ticks "$painter"); sleep 5
echo "20 full screen pictures a second: $((($(ticks $shell) - a) / 5))% of a core, and $((($(ticks "$painter") - b) / 5))% for the painter"
use ""; sleep 1.5; ok "none has no surface" 0 "$(hyprctl layers | grep -c quickshell:wallpaper)"; ok "nor painter" 0 "$(painters)"
use "$PWD/red.jpg"; sleep 2; ok "back" FE0000 "$(pixel)"
magick -size 100x100 xc:white red.jpg; sleep 1; ok "a file rewritten in place stays as it was" FE0000 "$(pixel)"
ok "one full size buffer" 1 "$(for f in /proc/$shell/fd/*; do case $(readlink "$f") in *angerspren-pixels*) stat -Lc %s "$f" ;; esac; done | grep -c 8294400)"
grep -E 'VmHWM|VmRSS' /proc/$shell/status
a=$(ticks $shell); sleep 10; ok "the shell sleeps" yes "$([ $(($(ticks $shell) - a)) -le 3 ] && echo yes || echo "no, $(($(ticks $shell) - a)) ticks in 10 s")"
ok "no zombies" 0 "$(ps -eo ppid,stat | awk -v p=$shell '$1 == p && $2 ~ /Z/' | wc -l)"
use "$PWD/film.gif"; sleep 1; kill $shell; sleep 0.5; ok "it takes the painter along" 0 "$(painters)"
exit $bad
