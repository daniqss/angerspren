#!/usr/bin/env bash
# Benchmarks N shells against each other on this machine's own CPU and GPU and prints a table.
#   tests/bench-host.sh [-r RUNS] [-o RESULTS_DIR] [-s SETTINGS_JSON] NAME=COMMAND=BAR_NAMESPACE ...
# COMMAND starts the shell. `flake:REF` builds the flake output REF with nix and runs its main program, so a worktree
# can be named directly:
#   tests/bench-host.sh cpu=flake:.#angerspren=quickshell:bar mandra=flake:../mandra#mandra=quickshell
# A flake path builds what git tracks in it (uncommitted changes to tracked files included).
# The first candidate is the reference the table's ratios are against. RUNS defaults to 5 per candidate, interleaved
# round-robin; SETTINGS_JSON to ~/.config/mandra/settings.json (only read, and given to every shell through its
# environment); RESULTS_DIR to bench-results/DATE-HOST. One run takes about 9 minutes per candidate.
# The old form `tests/bench-host.sh OTHER_NAME OTHER_COMMAND OTHER_BAR SETTINGS_JSON [RUNS] [RESULTS_DIR]` still works:
# it compares this tree's angerspren (the reference) with OTHER.
#
# Run it from a graphical Hyprland session, inside `nix develop`. Every run is a fresh session of its own nested in
# the running one (tests/host-session.sh), so the shell, audio and settings of the running session aren't touched.
# Results stay in RESULTS_DIR: NAME-RUN/out/bench per run, `candidates`, `machine` (what the machine was like) and
# `table.md`. A busy machine skews everything: close what you can, and see docs/BENCHMARK.md for the rest.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '2,3p' "$0" | sed 's/^# *//' >&2; exit 2; }
runs=5 results='' settings=$HOME/.config/mandra/settings.json
if [ $# -ge 4 ] && [[ $1 != -* && $1 != *=* ]]; then
  # the old form
  set -- -s "$4" -r "${5:-5}" ${6:+-o "$6"} "angerspren=flake:$here/..#angerspren=quickshell:bar" "$1=$2=$3"
fi
while getopts r:o:s:h o; do
  case $o in r) runs=$OPTARG ;; o) results=$OPTARG ;; s) settings=$OPTARG ;; *) usage ;; esac
done
shift $((OPTIND - 1))
[ $# -ge 1 ] || usage
[ -r "$settings" ] || { echo "bench-host: can't read the settings file $settings (give one with -s)" >&2; exit 2; }
settings=$(realpath "$settings")

names=() commands=() bars=() sources=()
for spec in "$@"; do
  name=${spec%%=*} rest=${spec#*=}
  bar=${rest##*=} command=${rest%=*}
  [ -n "$name" ] && [ "$rest" != "$spec" ] && [ "$command" != "$rest" ] && [ -n "$command" ] && [ -n "$bar" ] \
    || { echo "bench-host: '$spec' is not NAME=COMMAND=BAR_NAMESPACE" >&2; usage; }
  [[ $name =~ ^[A-Za-z0-9_.]+(-[A-Za-z]+[A-Za-z0-9_.]*)*$ ]] \
    || { echo "bench-host: name '$name' must be letters, digits, _ . and - not followed by a digit" >&2; exit 2; }
  source=''
  if [[ $command == flake:* ]]; then
    ref=${command#flake:} path=${ref%%#*}
    [ ! -d "$path" ] || { path=$(realpath "$path"); ref=$path${ref#"${ref%%#*}"}; }
    echo "bench-host: building $ref" >&2
    out=$(nix build --no-link --print-out-paths "$ref" | head -n 1)
    prog=$(nix eval --raw "$ref.meta.mainProgram" 2> /dev/null) || { prog=${ref##*#}; prog=${prog##*.}; }
    command=$out/bin/$prog
    [ -x "$command" ] || { echo "bench-host: $ref built $out, but it has no bin/$prog" >&2; exit 1; }
    source=$ref
    if [ -d "$path" ] && git -C "$path" rev-parse > /dev/null 2>&1; then
      source+=" $(git -C "$path" rev-parse --abbrev-ref HEAD) $(git -C "$path" rev-parse --short HEAD)"
      [ -z "$(git -C "$path" status --porcelain --untracked-files=no)" ] || source+=" dirty"
    fi
  fi
  names+=("$name") commands+=("$command") bars+=("$bar") sources+=("$source")
done
[ "$(printf '%s\n' "${names[@]}" | sort | uniq -d)" = '' ] || { echo "bench-host: two candidates have the same name" >&2; exit 2; }
results=${results:-$here/../bench-results/$(date +%F-%H%M)-$(hostname)}
mkdir -p "$results"
results=$(realpath "$results")
for i in "${!names[@]}"; do printf '%s\t%s\t%s\n' "${names[$i]}" "${commands[$i]}" "${bars[$i]}"; done > "$results/candidates"

machine() {
  echo "date=$(date -Is)"
  local i
  for i in "${!names[@]}"; do
    echo "${names[$i]}=${commands[$i]} (bar ${bars[$i]})${sources[$i]:+ from ${sources[$i]}}"
  done
  echo "settings=$settings $(sha256sum "$settings" | cut -c1-16)"
  echo "runs=$runs"
  echo "kernel=$(uname -r)"
  echo "hyprland=$(Hyprland --version 2> /dev/null | head -n 1)"
  echo "cpu=$(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo)"
  echo "governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2> /dev/null)"
  echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2> /dev/null)"
  echo "freq_khz=$(cat /sys/devices/system/cpu/cpufreq/policy*/scaling_min_freq | sort -u | paste -sd,)-$(cat /sys/devices/system/cpu/cpufreq/policy*/scaling_max_freq | sort -u | paste -sd,)"
  echo "epp=$(cat /sys/devices/system/cpu/cpufreq/policy*/energy_performance_preference 2> /dev/null | sort -u | paste -sd,)"
  echo "sched_ext=$(cat /sys/kernel/sched_ext/state 2> /dev/null) $(cat /sys/kernel/sched_ext/root/ops 2> /dev/null)"
  echo "rapl_readable=$(if [ -r /sys/class/powercap/intel-rapl:0/energy_uj ]; then echo yes; else echo no; fi)"
  echo "perf_event_paranoid=$(cat /proc/sys/kernel/perf_event_paranoid 2> /dev/null) perf=$(command -v perf || echo none)"
  command -v nvidia-smi > /dev/null && echo "gpu=$(nvidia-smi --query-gpu=name,driver_version,pstate --format=csv,noheader)"
  echo "mode=${HOST_MODE:-1920x1080@60} headless, nested"
  echo "taskset=${BENCH_TASKSET:-none}"
  echo "energy_block_s=${BENCH_ENERGY_S:-30}"
  echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
}
machine > "$results/machine"

one() { # NAME COMMAND BAR RUN
  local d="$results/$1-$4"
  rm -rf "$d"; mkdir -p "$d/in"
  echo "$2" > "$d/in/shell-path"
  echo "$3" > "$d/in/bar-name"
  cp "$settings" "$d/in/settings.json"
  echo "bench-host: $1, run $4 of $runs ($(date +%T))" >&2
  (cd "$d/in" && timeout 1800 "$here/host-session.sh" "$d/out" bash "$here/bench.sh") > "$d/log" 2>&1 \
    || { tail -n 20 "$d/log" >&2; return 1; }
}
# interleaved, so that a slow moment of the machine doesn't hit only one of them
for r in $(seq "$runs"); do
  for i in "${!names[@]}"; do one "${names[$i]}" "${commands[$i]}" "${bars[$i]}" "$r"; done
done
echo "load_after=$(cut -d' ' -f1-3 /proc/loadavg)" >> "$results/machine"
"$here/bench-table.sh" "$results" "${names[@]}" | tee "$results/table.md"
