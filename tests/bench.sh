# Measures one shell in a Hyprland session and writes key=value lines to $BENCH_OUT/bench (default ~/out/bench).
#   shell-path  a file with the command that starts the shell
#   bar-name    a file with the namespace of its bar's layer surface
#   settings.json  given to every shell through its environment, so no config of the user's is touched
# Run it once per shell and session: `tests/bench-compare.sh` does it in the test VM, `tests/bench-host.sh` on this
# machine (inside `tests/host-session.sh`), and both print a table.
#
# Where the machine allows it, it also writes:
#   cycles_BLOCK, instructions_BLOCK (and compositor_*): perf stat around each block, needs perf and
#     perf_event_paranoid <= 1. They don't depend on the clock. BENCH_PERF=0 turns them off.
#   energy_ACTION_{pkg,cores}_{j,w}: RAPL, over blocks of BENCH_ENERGY_S seconds (default 30) that repeat ACTION, minus
#     an idle block of the same length just before. BENCH_ENERGY_S=0 skips them.
# In the test VM there is neither, and those keys are left out.
# Other environment: BENCH_TASKSET, the cpus the shell runs on.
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
# one line per thread of the tree: pid, process comm, tid, thread comm, voluntary switches, cpu ns
per_thread() {
  local p t pc
  for p in $(tree "$1"); do
    pc=$(tr -c 'A-Za-z0-9_.\n-' _ < /proc/$p/comm 2>/dev/null) || continue
    for t in /proc/$p/task/*; do
      echo "$p $pc ${t##*/} $(tr -c 'A-Za-z0-9_.\n-' _ < $t/comm) $(awk '/^voluntary/{print $2}' $t/status) $(cut -d' ' -f1 $t/schedstat)"
    done 2> /dev/null
  done
}
free_kb() { sync; awk '/MemAvailable/{print $2}' /proc/meminfo; }
mapped() { hyprctl layers -j | jq -e --arg n "$bar" '[.[].levels[][] | select(.namespace == $n)] | length > 0' > /dev/null; }
# video memory of the tree in MiB, where there is an NVIDIA GPU to ask
gpu_mib() {
  command -v nvidia-smi > /dev/null || return 0
  local pids; pids=$(tree "$1" | paste -sd'|')
  nvidia-smi | awk -v re="^($pids)\$" '$5 ~ re && $(NF - 1) ~ /MiB$/ { sub("MiB", "", $(NF - 1)); s += $(NF - 1) } END { print s + 0 }'
}
# energy of the whole machine (RAPL, package and cores) in mJ, where the counters can be read: it includes everything
# else running, so compare against an idle block of the same length (baseline_*, energy_*)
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
# cycles and instructions of the shell's tree and of the compositor, where perf may count them
perf_ok=''
if [ "${BENCH_PERF:-1}" != 0 ] && command -v perf > /dev/null \
  && [ "$(cat /proc/sys/kernel/perf_event_paranoid 2> /dev/null || echo 9)" -le 1 ] \
  && perf stat -x, -e cycles,instructions true 2>&1 > /dev/null | grep -qE '^[0-9]+,[^,]*,[^,]*cycles'; then
  perf_ok=1
fi
p_mark() {
  [ -z "$perf_ok" ] && return 0
  perf stat -x, -o "$out/perf-shell.csv" -e cycles,instructions -p "$(tree $pid | paste -sd,)" 2> /dev/null & ps0=$!
  perf stat -x, -o "$out/perf-comp.csv" -e cycles,instructions -p "$comp" 2> /dev/null & pc0=$!
  # attaching takes a moment; what it costs the shell must not land in the block
  sleep 0.3
}
# FILE EVENT DIVISOR -> the count, or nothing when perf couldn't count it
p_count() { awk -F, -v e="$2" -v d="$3" '$3 ~ e && $1 ~ /^[0-9]+$/ { s += $1; n++ } END { if (n) printf "%.0f", s / d }' "$1" 2> /dev/null; }
p_done() { # BLOCK DIVISOR
  [ -z "$perf_ok" ] && return 0
  kill -INT $ps0 $pc0 2> /dev/null; wait $ps0 $pc0 2> /dev/null
  local e v
  for e in cycles instructions; do
    v=$(p_count "$out/perf-shell.csv" $e "$2"); [ -z "$v" ] || say "${e}_$1" "$v"
    v=$(p_count "$out/perf-comp.csv" $e "$2"); [ -z "$v" ] || say "compositor_${e}_$1" "$v"
  done
}
# a block of work: mark, do it, then `done_block NAME [DIVISOR]` says the shell's and the compositor's cpu for it, and
# their cycles and instructions as cycles_BLOCK (BLOCK is NAME without `_cpu_ms`)
mark() { p_mark; c0=$(cpu_ns $pid) h0=$(cpu_ns $comp); }
done_block() {
  say "$1" "$(ms_of $c0 "$(cpu_ns $pid)" "${2:-1}")"
  say "compositor_$1" "$(ms_of $h0 "$(cpu_ns $comp)" "${2:-1}")"
  p_done "${1/_cpu_ms/}" "${2:-1}"
}

# energy over long blocks: RAPL over a few seconds is unusable (a block came out below the machine's idle floor), so
# NAME ACTION [FINISH] runs an idle block of $esecs, then ACTION over and over for as long, then FINISH (put the shell
# back), and says the difference to the idle block in J and W for the package and the cores
esecs=${BENCH_ENERGY_S:-30}
now_ns() { date +%s%N; }
energy_block() {
  [ -n "$energy" ] && [ "$esecs" -gt 0 ] || return 0
  local name=$1 n=0 t0 t1 t2 p0 p1 p2 k0 k1 k2 c0 c1 end
  sleep 2
  t0=$(now_ns) p0=$(uj $rapl) k0=$(uj $rapl/intel-rapl:0:0)
  sleep "$esecs"
  t1=$(now_ns) p1=$(uj $rapl) k1=$(uj $rapl/intel-rapl:0:0) c0=$(cpu_ns $pid)
  end=$((t1 + esecs * 1000000000))
  while [ "$(now_ns)" -lt "$end" ]; do $2; n=$((n + 1)); done
  [ -z "${3:-}" ] || $3
  t2=$(now_ns) p2=$(uj $rapl) k2=$(uj $rapl/intel-rapl:0:0) c1=$(cpu_ns $pid)
  say "energy_${name}_n" "$n"
  say "energy_${name}_s" "$(awk -v a="$t1" -v b="$t2" 'BEGIN { printf "%.2f", (b - a) / 1e9 }')"
  say "energy_${name}_cpu_ms" "$(ms_of $c0 $c1)"
  local d a b c m
  for d in pkg cores; do
    if [ $d = pkg ]; then a=$p0 b=$p1 c=$p2 m=$(cat $rapl/max_energy_range_uj); else a=$k0 b=$k1 c=$k2 m=$(cat $rapl/intel-rapl:0:0/max_energy_range_uj); fi
    # the idle block's power times the action block's length is what the machine would have used anyway
    awk -v a="$a" -v b="$b" -v c="$c" -v m="$m" -v t0="$t0" -v t1="$t1" -v t2="$t2" -v k="energy_${name}_$d" 'BEGIN {
      i = b - a; if (i < 0) i += m; x = c - b; if (x < 0) x += m
      iw = i / 1e6 / ((t1 - t0) / 1e9); xw = x / 1e6 / ((t2 - t1) / 1e9)
      printf "%s_base_w=%.3f\n%s_w=%.3f\n%s_j=%.3f\n", k, iw, k, xw - iw, k, (xw - iw) * (t2 - t1) / 1e9 }' \
      | tee -a "$out/bench"
  done
}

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

# idle: what wakes which process and thread of the tree, in idle-threads (pid comm tid comm wakeups cpu_ms)
mark; e_mark; w=$(wakeups $pid); per_thread $pid > "$out/idle-threads-before"; sleep 60
per_thread $pid > "$out/idle-threads-after"
say idle_wakeups_per_min $(($(wakeups $pid) - w))
e_done idle_cpu_ms_per_min
done_block idle_cpu_ms_per_min
awk 'NR == FNR { w[$3] = $5; c[$3] = $6; next } { printf "%s %s %s %s %d %.2f\n", $1, $2, $3, $4, $5 - w[$3], ($6 - c[$3]) / 1e6 }' \
  "$out/idle-threads-before" "$out/idle-threads-after" > "$out/idle-threads"
awk '{ s[$2] += $5 } END { for (p in s) printf "idle_wakeups_proc_%s=%d\n", p, s[p] }' "$out/idle-threads" | sort | tee -a "$out/bench"

# the menu: what opening and closing it costs. Not how long it takes: a screenshot alone needs 60 ms in the VM,
# see docs/BENCHMARK.md for that
global() { hyprctl dispatch "hl.dsp.global(\"quickshell:$1\")" > /dev/null; }
hyprctl dispatch 'hl.dsp.cursor.move({ x = 300, y = 900 })' > /dev/null
# the first opening after the start loads icons and builds caches: kept apart from the warm ones
mark
global menu-toggle-launcher; sleep 1; global menu-toggle-launcher; sleep 1
done_block menu_first_cpu_ms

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

# energy, the same actions repeated for $esecs each
a_menu() { global menu-toggle-launcher; sleep 0.25; global menu-toggle-launcher; sleep 0.25; }
a_pages() { global menu-toggle-emoji; sleep 0.4; global menu-toggle-power; sleep 0.4; }
f_pages() { global menu-toggle-power; sleep 1; }
v=40
a_osd() { local i; for i in 0 1 2 3 4 5 6 7 8 9; do v=$((v == 60 ? 40 : v + 1)); wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.$v 2> /dev/null; sleep 0.1; done; sleep 2; }
a_notify() { notify-send -t 3000 "Notification" "Some text for its body"; sleep 1; }
energy_block menu a_menu
energy_block page_switch a_pages f_pages
energy_block osd a_osd
energy_block notifications a_notify
kill $pid
