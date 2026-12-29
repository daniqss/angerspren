# Measures one shell inside the test VM and writes key=value lines to ~/out/bench.
#   shell-path  a file with the command that starts the shell
#   bar-name    a file with the namespace of its bar's layer surface
# Run it once per shell and boot; `tests/bench-compare.sh` does both and prints a table.
set -u
shell=$(cat shell-path) bar=$(cat bar-name)
mkdir -p ~/.config/mandra && cp settings.json ~/.config/mandra/
say() { echo "$1=$2" | tee -a ~/out/bench; }
ms() { echo $(($(date +%s%N) / 1000000)); }
# the process and everything it started, without the wrapper scripts that exec into it
tree() { local p; for p in "$@"; do echo "$p"; tree $(pgrep -P "$p"); done; }
pss() { local sum=0 p; for p in $(tree "$1"); do sum=$((sum + $(awk '/^Pss:/{print $2}' /proc/$p/smaps_rollup 2>/dev/null || echo 0))); done; echo $sum; }
# user and system time of the tree, in ms
cpu() { local sum=0 p; for p in $(tree "$1"); do sum=$((sum + $(awk '{print $14 + $15}' /proc/$p/stat 2>/dev/null || echo 0))); done; echo $((sum * 10)); }
wakeups() { local sum=0 p; for p in $(tree "$1"); do for t in /proc/$p/task/*/status; do sum=$((sum + $(awk '/^voluntary/{print $2}' "$t" 2>/dev/null || echo 0))); done; done; echo $sum; }
free_kb() { sync; awk '/MemAvailable/{print $2}' /proc/meminfo; }
mapped() { hyprctl layers -j | jq -e --arg n "$bar" '[.[].levels[][] | select(.namespace == $n)] | length > 0' > /dev/null; }

start() { $shell > ~/out/shell.log 2>&1 & pid=$!; }

sleep 3
# start: the first one reads everything from disk, the others are what a restart feels like
for i in 0 1 2 3 4 5; do
  t=$(ms); start
  until mapped; do sleep 0.005; done
  say "start_ms_$i" $(($(ms) - t))
  sleep 4
  if [ $i != 5 ]; then kill $pid; wait $pid 2>/dev/null; sleep 1; fi
done
kill $pid; wait $pid 2>/dev/null; sleep 2

before=$(free_kb); start; sleep 20
say pss_kb "$(pss $pid)"
say system_kb $((before - $(free_kb)))
say threads "$(for p in $(tree $pid); do ls /proc/$p/task; done | wc -l)"

c=$(cpu $pid) w=$(wakeups $pid); sleep 60
say idle_cpu_ms_per_min $(($(cpu $pid) - c))
say idle_wakeups_per_min $(($(wakeups $pid) - w))

# the menu: what opening and closing it costs. Not how long it takes: a screenshot alone needs 60 ms in here,
# see docs/BENCHMARK.md for that
global() { hyprctl dispatch "hl.dsp.global(\"quickshell:$1\")" > /dev/null; }
vm-in move 300 900
c=$(cpu $pid)
for i in $(seq 20); do global menu-toggle-launcher; sleep 0.25; global menu-toggle-launcher; sleep 0.25; done; sleep 1
say menu_cpu_ms $((($(cpu $pid) - c) / 20))

c=$(cpu $pid)
for i in $(seq 10); do global menu-toggle-emoji; sleep 0.4; global menu-toggle-power; sleep 0.4; done; vm-in key esc; sleep 1
say page_switch_cpu_ms $((($(cpu $pid) - c) / 20))

# the volume panel: slides in and out, with 10 changes
c=$(cpu $pid)
for i in 41 43 45 47 49 51 53 55 57 59; do wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.$i 2> /dev/null; sleep 0.1; done; sleep 3
say osd_cpu_ms $(($(cpu $pid) - c))

c=$(cpu $pid)
for i in 1 2 3; do notify-send -t 3000 "Notification $i" "Some text for its body"; done; sleep 5
say notifications_cpu_ms $(($(cpu $pid) - c))

sleep 5
say pss_after_kb "$(pss $pid)"
kill $pid
