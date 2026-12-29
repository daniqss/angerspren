#!/usr/bin/env bash
# Compares the three implementations on this machine: angerspren with the CPU painter, angerspren on Blood's GPU `ui`,
# and mandra on Quickshell. Builds each, benchmarks them interleaved (tests/bench-host.sh, the CPU painter as the
# reference) and counts their code (tests/loc.sh).
#   tests/compare-all.sh [-r RUNS] [-o DIR] [-s SETTINGS_JSON] [-c CPU_TREE] [-g GPU_TREE] [-m MANDRA_TREE]
# Trees default to the worktrees next to this one: ../optimize-cpu-painter-angerspren, ../use-blood-wgpu-ui-angerspren
# (each falling back to ../main-angerspren when missing, said in `machine`) and ../mandra. Each is built from its flake
# (`#angerspren`, `#mandra`), so what git tracks in it, uncommitted changes to tracked files included.
# Writes DIR (default bench-results/compare-DATE): table.md, loc.md, machine, and every run's raw results.
# RUNS defaults to 5: about 9 minutes per run and candidate, so 2h15 for the default. Run it inside `nix develop`, from
# a graphical Hyprland session; nothing runs in that session itself (see tests/host-session.sh).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/../.." && pwd)
runs=5 dir='' settings=$HOME/.config/mandra/settings.json
args="$*"
cpu=$top/optimize-cpu-painter-angerspren gpu=$top/use-blood-wgpu-ui-angerspren mandra=$top/mandra
while getopts r:o:s:c:g:m:h o; do
  case $o in
    r) runs=$OPTARG ;; o) dir=$OPTARG ;; s) settings=$OPTARG ;; c) cpu=$OPTARG ;; g) gpu=$OPTARG ;; m) mandra=$OPTARG ;;
    *) sed -n '5p' "$0" | sed 's/^# *//' >&2; exit 2 ;;
  esac
done
dir=${dir:-$here/../bench-results/compare-$(date +%F-%H%M)}
notes=()
for v in cpu gpu; do
  if [ ! -f "${!v}/flake.nix" ]; then
    notes+=("${v}_tree_missing=${!v}, used $top/main-angerspren instead")
    echo "compare-all: ${!v} is missing, using $top/main-angerspren for angerspren-$v" >&2
    printf -v "$v" '%s' "$top/main-angerspren"
  fi
done
[ -f "$mandra/flake.nix" ] || { echo "compare-all: no mandra flake at $mandra (give one with -m)" >&2; exit 2; }
cpu=$(realpath "$cpu") gpu=$(realpath "$gpu") mandra=$(realpath "$mandra")
[ "$cpu" != "$gpu" ] || echo "compare-all: angerspren-cpu and angerspren-gpu are the same tree, $cpu" >&2

fixed() {
  cat >&2 << E
compare-all: for a pass with the CPU clock fixed, run these yourself, in this order:
  sudo bench-cpu fixed
  tests/compare-all.sh${args:+ $args}
  sudo bench-cpu auto
compare-all: optionally before it, for a start from a cold page cache (only the first run's start is cold):
  sync; echo 3 | sudo tee /proc/sys/vm/drop_caches
E
}
fixed
if [ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2> /dev/null)" != 1 ]; then
  echo "compare-all: the CPU clock is free now (turbo on): fine for a check, not for figures to compare" >&2
fi

mkdir -p "$dir"
dir=$(realpath "$dir")
"$here/bench-host.sh" -r "$runs" -o "$dir" -s "$settings" \
  "angerspren-cpu=flake:$cpu#angerspren=quickshell:bar" \
  "angerspren-gpu=flake:$gpu#angerspren=quickshell:bar" \
  "mandra=flake:$mandra#mandra=quickshell" > /dev/null
for n in "${notes[@]+"${notes[@]}"}"; do echo "$n" >> "$dir/machine"; done
"$here/loc.sh" "angerspren-cpu=$cpu" "angerspren-gpu=$gpu" "mandra=$mandra" > "$dir/loc.md"
cat "$dir/table.md"; echo; cat "$dir/loc.md"
echo "compare-all: results in $dir" >&2
if [ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2> /dev/null)" = 1 ]; then
  echo "compare-all: the clock is still fixed; when you are done: sudo bench-cpu auto" >&2
fi
