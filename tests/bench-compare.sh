#!/usr/bin/env bash
# Benchmarks angerspren against another shell in the test VM and prints a table.
#   tests/bench-compare.sh OTHER_NAME OTHER_COMMAND OTHER_BAR_NAMESPACE SETTINGS_JSON [RUNS]
# Needs vm-run in PATH (nix develop) and an idle machine: both shells render on the CPU in there.
set -euo pipefail
name=$1 command=$2 bar=$3 settings=$4 runs=${5:-3}
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r "${work:?}"' EXIT
ours=$(nix build --no-link --print-out-paths "$here/..#angerspren")/bin/angerspren
one() { # NAME COMMAND BAR RUN
  local d="$work/$1-$4"
  mkdir -p "$d/in"
  echo "$2" > "$d/in/shell-path"
  echo "$3" > "$d/in/bar-name"
  cp "$settings" "$d/in/settings.json"
  vm-run -o "$d/out" -t 500 "$here/bench.sh" "$d"/in/* > "$d/log" 2>&1 || { tail -n 20 "$d/log" >&2; return 1; }
}
# interleaved, so that a slow moment of the machine doesn't hit only one of them
for r in $(seq "$runs"); do
  one angerspren "$ours" quickshell:bar "$r"
  one "$name" "$command" "$bar" "$r"
done
# median over runs (and over repetitions, where a run has several; their first one is cold)
median() { sort -n | awk '{ v[NR] = $1 } END { print v[int((NR + 1) / 2)] }'; }
value() { cat "$work/$1"-*/out/bench | grep -E "^$2=" | cut -d= -f2 | median; }
printf '| | %s | angerspren | |\n|---|---|---|---|\n' "$name"
row() { local a b; a=$(value "$name" "$2"); b=$(value angerspren "$2"); awk -v l="$1" -v a="$a" -v b="$b" -v u="$3" -v d="$4" 'BEGIN { printf "| %s | %.*f %s | %.*f %s | %s |\n", l, (d > 1 ? 1 : 0), a / d, u, (d > 1 ? 1 : 0), b / d, u, (b > 0 ? sprintf("%.1fx", a / b) : "-") }'; }
row 'Cold start until the bar is mapped' 'start_ms_0' ms 1
row 'Restart until the bar is mapped' 'start_ms_[1-5]' ms 1
row 'Memory of the shell (PSS)' pss_kb MB 1024
row 'Memory the whole system needs for it' system_kb MB 1024
row 'Memory after use (PSS)' pss_after_kb MB 1024
row 'Threads' threads '' 1
row 'CPU per idle minute' idle_cpu_ms_per_min ms 1
row 'Wakeups per idle minute' idle_wakeups_per_min '' 1
row 'CPU to open and close the menu' menu_cpu_ms ms 1
row 'CPU per page switch' page_switch_cpu_ms ms 1
row 'CPU for 10 volume changes' osd_cpu_ms ms 1
row 'CPU for 3 notifications' notifications_cpu_ms ms 1
