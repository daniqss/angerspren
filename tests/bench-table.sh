#!/usr/bin/env bash
# The markdown table of a comparison of N shells.
#   tests/bench-table.sh DIR [NAME...]
# Reads DIR/NAME-*/out/bench (one per run; tests/bench-host.sh and tests/bench-compare.sh write them). NAMEs default
# to DIR/candidates (first word of each line, written by bench-host.sh), else to every NAME found in DIR. Each cell is
# the median over runs (and over repetitions, where a run has several; their first one is cold), with the range when
# the runs differ. The first NAME is the reference: the last columns are every other NAME divided by it. Rows nobody
# measured are left out. A second table lists the idle wakeups per process of each shell's tree.
# The old form `bench-table.sh OTHER_NAME DIR` still works: it is `bench-table.sh DIR angerspren OTHER_NAME`.
set -euo pipefail
if [ $# -eq 2 ] && [ ! -d "$1" ] && [ -d "$2" ]; then set -- "$2" angerspren "$1"; fi
dir=${1:?usage: tests/bench-table.sh DIR [NAME...]}; shift
names=("$@")
if [ ${#names[@]} -eq 0 ] && [ -f "$dir/candidates" ]; then mapfile -t names < <(awk '{ print $1 }' "$dir/candidates"); fi
if [ ${#names[@]} -eq 0 ]; then
  mapfile -t names < <(for b in "$dir"/*-*/out/bench; do b=${b%/out/bench}; b=${b##*/}; echo "${b%-*}"; done | sort -u)
fi
[ ${#names[@]} -gt 0 ] || { echo "bench-table: no results in $dir" >&2; exit 1; }
values() { cat "$dir/$1"-[0-9]*/out/bench 2> /dev/null | grep -E "^($2)=" | cut -d= -f2 || true; }
# -> median min max count
stats() { sort -g | awk '{ v[NR] = $1 } END { if (NR) print v[int((NR + 1) / 2)], v[1], v[NR], NR }'; }

head='| |' line='|---|'
for n in "${names[@]}"; do head+=" $n |"; line+='---|'; done
for n in "${names[@]:1}"; do head+=" $n / ${names[0]} |"; line+='---|'; done
printf '%s\n%s\n' "$head" "$line"
row() { # LABEL KEY_REGEX UNIT DIVISOR
  local n s any='' cells=()
  for n in "${names[@]}"; do s=$(values "$n" "$2" | stats); [ -z "$s" ] || any=1; cells+=("$s"); done
  [ -n "$any" ] || return 0
  printf '%s\n' "${cells[@]}" | awk -v l="$1" -v u="$3" -v d="$4" '
    function f(x) { x = x / d; a = x < 0 ? -x : x; return sprintf(a == 0 || a >= 100 || x == int(x) ? "%.0f" : a >= 10 ? "%.1f" : "%.2f", x) }
    { med[NR] = $1; lo[NR] = $2; hi[NR] = $3; cnt[NR] = $4 }
    END {
      s = "| " l
      for (i = 1; i <= NR; i++) {
        if (cnt[i] == "") { s = s " | -"; continue }
        c = f(med[i]) (u == "" ? "" : " " u)
        if (cnt[i] > 1 && f(lo[i]) != f(hi[i])) c = c " (" f(lo[i]) (lo[i] < 0 ? " to " : "-") f(hi[i]) ")"
        s = s " | " c
      }
      for (i = 2; i <= NR; i++)
        s = s " | " ((cnt[1] != "" && cnt[i] != "" && med[1] > 0 && med[i] >= 0) ? sprintf("%.2fx", med[i] / med[1]) : "-")
      print s " |"
    }'
}
row 'Cold start until the bar is mapped' 'start_ms_0' ms 1
row 'Restart until the bar is mapped' 'start_ms_[1-5]' ms 1
row 'Memory of the shell (PSS)' pss_kb MB 1024
row 'Memory the whole system needs for it' system_kb MB 1024
row 'Memory after use (PSS)' pss_after_kb MB 1024
row 'Video memory' gpu_mib MiB 1
row 'Video memory after use' gpu_after_mib MiB 1
row 'Threads' threads '' 1
row 'CPU per idle minute' idle_cpu_ms_per_min ms 1
row 'Wakeups per idle minute' idle_wakeups_per_min '' 1
row 'CPU to open and close the menu the first time' menu_first_cpu_ms ms 1
row 'CPU to open and close the menu' menu_cpu_ms ms 1
row 'CPU per page switch' page_switch_cpu_ms ms 1
row 'CPU for 10 volume changes' osd_cpu_ms ms 1
row 'CPU for 3 notifications' notifications_cpu_ms ms 1
row 'Compositor CPU per idle minute' compositor_idle_cpu_ms_per_min ms 1
row 'Compositor CPU to open and close the menu the first time' compositor_menu_first_cpu_ms ms 1
row 'Compositor CPU to open and close the menu' compositor_menu_cpu_ms ms 1
row 'Compositor CPU per page switch' compositor_page_switch_cpu_ms ms 1
row 'Compositor CPU for 10 volume changes' compositor_osd_cpu_ms ms 1
row 'Compositor CPU for 3 notifications' compositor_notifications_cpu_ms ms 1
# perf: counts that don't depend on the clock
for b in 'idle_per_min:per idle minute' 'menu_first:to open and close the menu the first time' \
  'menu:to open and close the menu' 'page_switch:per page switch' 'osd:for 10 volume changes' \
  'notifications:for 3 notifications'; do
  row "Cycles ${b#*:}" "cycles_${b%%:*}" M 1000000
  row "Instructions ${b#*:}" "instructions_${b%%:*}" M 1000000
done
for b in 'idle_per_min:per idle minute' 'menu_first:to open and close the menu the first time' \
  'menu:to open and close the menu' 'page_switch:per page switch'; do
  row "Compositor cycles ${b#*:}" "compositor_cycles_${b%%:*}" M 1000000
done
# RAPL counts the whole machine: read these against an idle block measured in the same session
row 'Machine energy per idle minute, no shell (package)' pkg_mj_baseline_idle_per_min J 1000
row 'Machine energy per idle minute, no shell (cores)' cores_mj_baseline_idle_per_min J 1000
row 'Machine energy per idle minute (package)' pkg_mj_idle_cpu_ms_per_min J 1000
row 'Machine energy per idle minute (cores)' cores_mj_idle_cpu_ms_per_min J 1000
for b in 'menu:toggling the menu' 'page_switch:switching pages' 'osd:changing the volume' 'notifications:notifications'; do
  row "Actions in the energy block, ${b#*:}" "energy_${b%%:*}_n" '' 1
  for dom in cores pkg; do
    label=$([ $dom = cores ] && echo cores || echo package)
    row "Extra energy over the block, ${b#*:} ($label)" "energy_${b%%:*}_${dom}_j" J 1
    row "Extra power, ${b#*:} ($label)" "energy_${b%%:*}_${dom}_w" W 1
  done
done

# which process of each tree wakes up while idle
procs=''
for n in "${names[@]}"; do
  keys=$(cat "$dir/$n"-[0-9]*/out/bench 2> /dev/null | sed -n 's/^idle_wakeups_proc_\([^=]*\)=.*/\1/p' | sort -u || true)
  for k in $keys; do
    [ -n "$procs" ] || { printf '\n| Idle wakeups per minute, by process | process | median (range) |\n|---|---|---|\n'; procs=1; }
    values "$n" "idle_wakeups_proc_$k" | stats | awk -v n="$n" -v k="$k" '{ printf "| %s | %s | %d%s |\n", n, k, $1, ($2 != $3 ? sprintf(" (%d-%d)", $2, $3) : "") }'
  done
done
