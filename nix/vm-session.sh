# Starts PipeWire and Hyprland for the calling user, then runs the given command inside.
out=$HOME/out
mkdir -p ~/.config/hypr ~/.config/pipewire/pipewire.conf.d
export XDG_CURRENT_DESKTOP=Hyprland XDG_SESSION_TYPE=wayland
cat > ~/.config/pipewire/pipewire.conf.d/null.conf <<'C'
context.objects = [
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "speakers" node.description = "Test Speakers" media.class = Audio/Sink audio.position = [ FL FR ] monitor.channel-volumes = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "headset" node.description = "Test Headset" media.class = Audio/Sink audio.position = [ FL FR ] monitor.channel-volumes = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "mic" node.description = "Test Microphone" media.class = Audio/Source/Virtual audio.position = [ FL FR ] } }
]
C
pipewire > "$out/pipewire.log" 2>&1 &
wireplumber > "$out/wireplumber.log" 2>&1 &

cat > ~/.config/hypr/hyprland.lua <<C
hl.monitor({ output = "", mode = "${VM_MODE:-1920x1080@60}", position = "auto", scale = ${VM_SCALE:-1} })
hl.config({
  misc = { disable_hyprland_logo = true, disable_splash_rendering = true },
  animations = { enabled = false },
  decoration = { blur = { enabled = false }, shadow = { enabled = false } },
})
for key, page in pairs({ A = "launcher", V = "clipboard", E = "emoji", S = "sound", B = "bluetooth", P = "power" }) do
  hl.bind("SUPER + " .. key, hl.dsp.global("quickshell:menu-toggle-" .. page))
end
hl.bind("SUPER + Z", hl.dsp.global("quickshell:bar-toggle"))
C
# keeps virtual devices plugged in before hyprland looks for input
mkfifo "$XDG_RUNTIME_DIR/dotool"
DOTOOL_XKB_LAYOUT=us dotool < "$XDG_RUNTIME_DIR/dotool" > "$out/dotool.log" 2>&1 &
exec 9> "$XDG_RUNTIME_DIR/dotool"

LIBSEAT_BACKEND=seatd Hyprland > "$out/hyprland.log" 2>&1 &
hypr=$!
shopt -s nullglob
for _ in $(seq 300); do
  sigs=("$XDG_RUNTIME_DIR"/hypr/*/.socket.sock)
  socks=("$XDG_RUNTIME_DIR"/wayland-[0-9])
  if [ ${#sigs[@]} -gt 0 ] && [ ${#socks[@]} -gt 0 ]; then
    sig=$(basename "$(dirname "${sigs[0]}")")
    sock=$(basename "${socks[0]}")
    HYPRLAND_INSTANCE_SIGNATURE=$sig hyprctl monitors 2>/dev/null | grep -q Monitor && break
  fi
  kill -0 $hypr 2>/dev/null || { echo "vm-session: hyprland died"; tail -n 60 "$out/hyprland.log"; exit 99; }
  sleep 0.1
done
export HYPRLAND_INSTANCE_SIGNATURE=$sig WAYLAND_DISPLAY=$sock
sleep 0.3
hyprctl dismissnotify > /dev/null
"$@"
code=$?
cp "$XDG_RUNTIME_DIR/hypr/$sig/hyprland.log" "$out/hyprland-full.log" 2>/dev/null
exit $code
