#!/usr/bin/env bash
# Benchmarks angerspren against another shell on this machine's own CPU and GPU and prints a table.
#   tests/bench-host.sh OTHER_NAME OTHER_COMMAND OTHER_BAR_NAMESPACE SETTINGS_JSON [RUNS] [RESULTS_DIR]
# Run it from a graphical Hyprland session, inside `nix develop`. Every run is a fresh session of its own nested in
# the running one (tests/host-session.sh), so the shell, audio and settings of the running session aren't touched.
# Results stay in RESULTS_DIR (default bench-results/DATE-HOST), with what the machine was like in `machine`.
# A busy machine skews everything: close what you can, and see docs/BENCHMARK.md for the rest.
set -euo pipefail
name=$1 command=$2 bar=$3 settings=$4 runs=${5:-5}
here=$(cd "$(dirname "$0")" && pwd)
results=${6:-$here/../bench-results/$(date +%F-%H%M)-$(hostname)}
mkdir -p "$results"
results=$(realpath "$results")
ours=$(nix build --no-link --print-out-paths "$here/..#angerspren")/bin/angerspren

machine() {
  echo "date=$(date -Is)"
  echo "angerspren=$ours"
  echo "$name=$command"
  echo "kernel=$(uname -r)"
  echo "hyprland=$(Hyprland --version 2> /dev/null | head -n 1)"
  echo "cpu=$(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo)"
  echo "governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2> /dev/null)"
  echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2> /dev/null)"
  echo "freq_khz=$(cat /sys/devices/system/cpu/cpufreq/policy*/scaling_min_freq | sort -u | paste -sd,)-$(cat /sys/devices/system/cpu/cpufreq/policy*/scaling_max_freq | sort -u | paste -sd,)"
  echo "epp=$(cat /sys/devices/system/cpu/cpufreq/policy*/energy_performance_preference 2> /dev/null | sort -u | paste -sd,)"
  echo "sched_ext=$(cat /sys/kernel/sched_ext/state 2> /dev/null) $(cat /sys/kernel/sched_ext/root/ops 2> /dev/null)"
  echo "rapl_readable=$(if [ -r /sys/class/powercap/intel-rapl:0/energy_uj ]; then echo yes; else echo no; fi)"
  command -v nvidia-smi > /dev/null && echo "gpu=$(nvidia-smi --query-gpu=name,driver_version,pstate --format=csv,noheader)"
  echo "mode=${HOST_MODE:-1920x1080@60} headless, nested"
  echo "taskset=${BENCH_TASKSET:-none}"
  echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
}
machine > "$results/machine"

one() { # NAME COMMAND BAR RUN
  local d="$results/$1-$4"
  rm -rf "$d"; mkdir -p "$d/in"
  echo "$2" > "$d/in/shell-path"
  echo "$3" > "$d/in/bar-name"
  cp "$settings" "$d/in/settings.json"
  echo "bench-host: $1, run $4 of $runs" >&2
  (cd "$d/in" && timeout 600 "$here/host-session.sh" "$d/out" bash "$here/bench.sh") > "$d/log" 2>&1 \
    || { tail -n 20 "$d/log" >&2; return 1; }
}
# interleaved, so that a slow moment of the machine doesn't hit only one of them
for r in $(seq "$runs"); do
  one angerspren "$ours" quickshell:bar "$r"
  one "$name" "$command" "$bar" "$r"
done
echo "load_after=$(cut -d' ' -f1-3 /proc/loadavg)" >> "$results/machine"
"$here/bench-table.sh" "$name" "$results" | tee "$results/table.md"
