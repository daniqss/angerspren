# Measures one shell in a Hyprland session and writes key=value lines to $BENCH_OUT/bench (default ~/out/bench).
#   shell-path  a file with the command that starts the shell
#   bar-name    a file with the namespace of its bar's layer surface
#   settings.json  given to both shells through their environment, so no config of the user's is touched
# Run it once per shell and session: `tests/bench-compare.sh` does it in the test VM, `tests/bench-host.sh` on this
# machine (inside `tests/host-session.sh`), and both print a table.
set -u
shell=$(cat shell-path) bar=$(cat bar-name)
out=${BENCH_OUT:-$HOME/out}
mkdir -p "$out"
export MANDRA_SETTINGS=$PWD/settings.json ANGERSPREN_SETTINGS=$PWD/settings.json
# the compositor, whose work for the shell (copying its pixels, compositing its surfaces) doesn't show in the shell
comp=${COMPOSITOR_PID:-$(pgrep -n Hyprland)}
say() { echo "$1=$2" | tee -a "$out/bench"; }
ms() { echo $(($(date +%s%N) / 1000000)); }
# the process and everything it started, without the wrapper scripts that exec into it
tree() { local p; for p in "$@"; do echo "$p"; tree $(pgrep -P "$p"); done; }
pss() { local sum=0 p; for p in $(tree "$1"); do sum=$((sum + $(awk '/^Pss:/{print $2}' /proc/$p/smaps_rollup 2>/dev/null || echo 0))); done; echo $sum; }
# time on a cpu of the tree, in ns (schedstat: the scheduler's own clock, not 10 ms ticks)
cpu_ns() { local sum=0 p t; for p in $(tree "$1"); do for t in /proc/$p/task/*/schedstat; do sum=$((sum + $(cut -d' ' -f1 "$t" 2>/dev/null || echo 0))); done; done; echo $sum; }
# NS_BEFORE NS_AFTER [DIVISOR] -> ms with two decimals
ms_of() { awk -v a="$1" -v b="$2" -v d="${3:-1}" 'BEGIN { printf "%.2f", (b - a) / 1e6 / d }'; }
wakeups() { local sum=0 p; for p in $(tree "$1"); do for t in /proc/$p/task/*/status; do sum=$((sum + $(awk '/^voluntary/{print $2}' "$t" 2>/dev/null || echo 0))); done; done; echo $sum; }
free_kb() { sync; awk '/MemAvailable/{print $2}' /proc/meminfo; }
mapped() { hyprctl layers -j | jq -e --arg n "$bar" '[.[].levels[][] | select(.namespace == $n)] | length > 0' > /dev/null; }
# video memory of the tree in MiB, where there is an NVIDIA GPU to ask
gpu_mib() {
  command -v nvidia-smi > /dev/null || return 0
  local pids; pids=$(tree "$1" | paste -sd'|')
  nvidia-smi | awk -v re="^($pids)\$" '$5 ~ re && $(NF - 1) ~ /MiB$/ { sub("MiB", "", $(NF - 1)); s += $(NF - 1) } END { print s + 0 }'
}
# energy of the whole machine (RAPL, package and cores) in mJ, where the counters can be read: it includes everything
# else running, so compare against the idle minute without a shell (baseline_*)
rapl=/sys/class/powercap/intel-rapl:0
energy=''; [ -r "$rapl/energy_uj" ] && [ -r "$rapl/intel-rapl:0:0/energy_uj" ] && energy=1
uj() { cat "$1/energy_uj"; }
# UJ_BEFORE UJ_AFTER MAX_RANGE [DIVISOR] -> mJ, across one wrap of the counter
mj_of() { awk -v a="$1" -v b="$2" -v m="$3" -v d="${4:-1}" 'BEGIN { x = b - a; if (x < 0) x += m; printf "%.1f", x / 1000 / d }'; }
e_mark() { [ -z "$energy" ] || { p0=$(uj $rapl) k0=$(uj $rapl/intel-rapl:0:0); }; }
e_done() {
  [ -z "$energy" ] && return 0
  say "pkg_mj_$1" "$(mj_of $p0 "$(uj $rapl)" "$(cat $rapl/max_energy_range_uj)" "${2:-1}")"
  say "cores_mj_$1" "$(mj_of $k0 "$(uj $rapl/intel-rapl:0:0)" "$(cat $rapl/intel-rapl:0:0/max_energy_range_uj)" "${2:-1}")"
}
# a block of work: mark, do it, then `done_block NAME [DIVISOR]` says the shell's and the compositor's cpu for it
mark() { c0=$(cpu_ns $pid) h0=$(cpu_ns $comp); e_mark; }
done_block() { say "$1" "$(ms_of $c0 "$(cpu_ns $pid)" "${2:-1}")"; say "compositor_$1" "$(ms_of $h0 "$(cpu_ns $comp)" "${2:-1}")"; e_done "$1" "${2:-1}"; }

start() { ${BENCH_TASKSET:+taskset -c $BENCH_TASKSET} $shell > "$out/shell.log" 2>&1 & pid=$!; }

sleep 3
# start: the first one reads everything from disk (in the VM; on a host it's what the page cache has), the others are
# what a restart feels like
for i in 0 1 2 3 4 5; do
  t=$(ms); start
  until mapped; do sleep 0.005; done
  say "start_ms_$i" $(($(ms) - t))
  sleep 4
  if [ $i != 5 ]; then kill $pid; wait $pid 2>/dev/null; sleep 1; fi
done
kill $pid; wait $pid 2>/dev/null; sleep 2

# the machine without any shell, what the energy figures compare against
if [ -n "$energy" ]; then e_mark; sleep 60; e_done baseline_idle_per_min; fi

before=$(free_kb); start; sleep 20
say pss_kb "$(pss $pid)"
say system_kb $((before - $(free_kb)))
say threads "$(for p in $(tree $pid); do ls /proc/$p/task; done | wc -l)"
g=$(gpu_mib $pid); [ -z "$g" ] || say gpu_mib "$g"

mark; w=$(wakeups $pid); sleep 60
done_block idle_cpu_ms_per_min
say idle_wakeups_per_min $(($(wakeups $pid) - w))

# the menu: what opening and closing it costs. Not how long it takes: a screenshot alone needs 60 ms in the VM,
# see docs/BENCHMARK.md for that
global() { hyprctl dispatch "hl.dsp.global(\"quickshell:$1\")" > /dev/null; }
hyprctl dispatch 'hl.dsp.cursor.move({ x = 300, y = 900 })' > /dev/null
mark
for i in $(seq 20); do global menu-toggle-launcher; sleep 0.25; global menu-toggle-launcher; sleep 0.25; done; sleep 1
done_block menu_cpu_ms 20

mark
for i in $(seq 10); do global menu-toggle-emoji; sleep 0.4; global menu-toggle-power; sleep 0.4; done; global menu-toggle-power; sleep 1
done_block page_switch_cpu_ms 20

# the volume panel: slides in and out, with 10 changes
mark
for i in 41 43 45 47 49 51 53 55 57 59; do wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.$i 2> /dev/null; sleep 0.1; done; sleep 3
done_block osd_cpu_ms

mark
for i in 1 2 3; do notify-send -t 3000 "Notification $i" "Some text for its body"; done; sleep 5
done_block notifications_cpu_ms

sleep 5
say pss_after_kb "$(pss $pid)"
g=$(gpu_mib $pid); [ -z "$g" ] || say gpu_after_mib "$g"
kill $pid
