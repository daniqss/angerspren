#!/usr/bin/env bash
# host-session.sh OUTDIR COMMAND [ARGS..]
#
# Runs COMMAND in a session of its own, nested in the graphical session it is started from: a private D-Bus, a PipeWire
# with only null sinks (no real sound card, no bluetooth) and a nested Hyprland that draws to a headless output of
# $HOST_MODE (default 1920x1080@60) on this machine's GPU. Nothing reaches the running session's shell, audio,
# notifications or settings. COMMAND sees OUTDIR as $BENCH_OUT and the compositor's pid as $COMPOSITOR_PID.
#
# What it doesn't give: a real display. The headless output paces frames with a timer, not with a screen's vblank.
set -u
if [ -z "${ANGB_INNER:-}" ]; then
  out=$(mkdir -p "$1" && realpath "$1")
  rt=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
  host=${WAYLAND_DISPLAY:-}
  # a terminal that lost the variable (tmux, a resumed session) still runs inside the session: take its socket
  if [ -z "$host" ]; then
    for s in "$rt"/wayland-[0-9]*; do [ -S "$s" ] && { host=$s; break; }; done
    [ -n "$host" ] && echo "host-session: no WAYLAND_DISPLAY, using $host" >&2
  fi
  [ -n "$host" ] || { echo "host-session: needs a running Wayland session (no WAYLAND_DISPLAY, no socket in $rt)" >&2; exit 2; }
  case $host in /*) ;; *) host=$rt/$host ;; esac
  [ -S "$host" ] || { echo "host-session: $host is not a Wayland socket" >&2; exit 2; }
  # short, because a unix socket path has to fit in 108 bytes with its nul: hyprland puts
  # hypr/<40 hex>_<10 digits>_<up to 10 digits>/.socket2.sock in it, 105 bytes from here
  run=$(mktemp -d "/run/user/$(id -u)/ag.XXXXX")
  shift
  # a bus that starts no services on demand: portals, gvfs and the like would mount things and outlive the session
  cat > "$run/bus.conf" << C
<busconfig>
  <type>session</type>
  <listen>unix:dir=$run</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
C
  exec env -u HYPRLAND_INSTANCE_SIGNATURE -u DBUS_SESSION_BUS_ADDRESS -u PIPEWIRE_REMOTE -u PULSE_SERVER -u DISPLAY \
    ANGB_INNER=1 ANGB_RUN="$run" BENCH_OUT="$out" XDG_RUNTIME_DIR="$run" WAYLAND_DISPLAY="$host" \
    CLIPHIST_DB_PATH="$run/cliphist.db" GIO_USE_VFS=local GVFS_DISABLE_FUSE=1 \
    dbus-run-session --config-file="$run/bus.conf" -- bash "$0" "$@"
fi

run=$ANGB_RUN out=$BENCH_OUT cfg=$ANGB_RUN/cfg
cleanup() {
  # hyprland forks a helper that is left stuck on a lock when its parent goes, and ignores SIGTERM
  local kids=''; [ -n "${hypr:-}" ] && kids=$(pgrep -P "$hypr")
  [ -n "${hypr:-}" ] && kill "$hypr" 2> /dev/null && wait "$hypr" 2> /dev/null
  [ -z "$kids" ] || kill -9 $kids 2> /dev/null
  kill $(jobs -p) 2> /dev/null; wait 2> /dev/null
  cp "$run"/hypr/*/hyprland.log "$out/hyprland-full.log" 2> /dev/null
  local m; for m in "$run/gvfs" "$run/doc"; do mountpoint -q "$m" 2> /dev/null && fusermount -u "$m"; done
  rm -rf "${run:?}"
}
trap cleanup EXIT
mkdir -p "$cfg/hypr" "$cfg/pipewire/pipewire.conf.d" "$cfg/wireplumber/wireplumber.conf.d"
export XDG_CURRENT_DESKTOP=Hyprland XDG_SESSION_TYPE=wayland

cat > "$cfg/pipewire/pipewire.conf.d/null.conf" << 'C'
context.objects = [
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "speakers" node.description = "Test Speakers" media.class = Audio/Sink audio.position = [ FL FR ] monitor.channel-volumes = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "headset" node.description = "Test Headset" media.class = Audio/Sink audio.position = [ FL FR ] monitor.channel-volumes = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = "mic" node.description = "Test Microphone" media.class = Audio/Source/Virtual audio.position = [ FL FR ] } }
]
C
# the real devices belong to the running session
cat > "$cfg/wireplumber/wireplumber.conf.d/no-devices.conf" << 'C'
wireplumber.profiles = {
  main = {
    monitor.alsa = disabled
    monitor.alsa-midi = disabled
    monitor.bluez = disabled
    monitor.bluez-midi = disabled
    monitor.v4l2 = disabled
    monitor.libcamera = disabled
  }
}
C
XDG_CONFIG_HOME=$cfg pipewire > "$out/pipewire.log" 2>&1 &
XDG_CONFIG_HOME=$cfg wireplumber > "$out/wireplumber.log" 2>&1 &

# the window Hyprland opens in the running session is turned off; it draws to the headless output instead
cat > "$cfg/hypr/hyprland.lua" << C
hl.monitor({ output = "BENCH", mode = "${HOST_MODE:-1920x1080@60}", position = "0x0", scale = ${HOST_SCALE:-1} })
hl.monitor({ output = "WAYLAND-1", disabled = true })
hl.config({
  -- no notice for being started without start-hyprland: it would sit in screenshots and cost the compositor
  misc = { disable_hyprland_logo = true, disable_splash_rendering = true, disable_watchdog_warning = true },
  animations = { enabled = false },
  decoration = { blur = { enabled = false }, shadow = { enabled = false } },
  xwayland = { enabled = false },
  ecosystem = { no_update_news = true, no_donation_nag = true },
})
C
Hyprland -c "$cfg/hypr/hyprland.lua" > "$out/hyprland.log" 2>&1 &
hypr=$!
shopt -s nullglob
ready=''
for _ in $(seq 300); do
  kill -0 $hypr 2> /dev/null || { echo "host-session: hyprland died" >&2; tail -n 40 "$out/hyprland.log" >&2; exit 99; }
  sigs=("$run"/hypr/*/.socket.sock)
  if [ ${#sigs[@]} -gt 0 ]; then
    export HYPRLAND_INSTANCE_SIGNATURE=$(basename "$(dirname "${sigs[0]}")")
    if hyprctl version > /dev/null 2>&1; then ready=1; break; fi
  fi
  sleep 0.1
done
[ -n "$ready" ] || { echo "host-session: hyprland never came up" >&2; exit 99; }
# without its event socket a shell never hears of workspaces, and a benchmark measures its redialling
for _ in $(seq 50); do [ -S "$run/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock" ] && break; sleep 0.1; done
[ -S "$run/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock" ] || { echo "host-session: hyprland made no event socket" >&2; exit 99; }
hyprctl output create headless BENCH > /dev/null
for _ in $(seq 100); do hyprctl monitors 2> /dev/null | grep -q 'Monitor BENCH' && break; sleep 0.1; done
socks=("$run"/wayland-[0-9])
export WAYLAND_DISPLAY=$(basename "${socks[0]}") COMPOSITOR_PID=$hypr
sleep 0.5
"$@"
