#!/usr/bin/env bash
# bench-table.sh OTHER_NAME DIR
# The markdown table of a comparison: medians over DIR/angerspren-*/out/bench and DIR/OTHER_NAME-*/out/bench
# (and over repetitions, where a run has several; their first one is cold). Rows nobody measured are left out.
set -euo pipefail
name=$1 dir=$2
median() { sort -g | awk '{ v[NR] = $1 } END { if (NR) print v[int((NR + 1) / 2)] }'; }
value() { cat "$dir/$1"-*/out/bench 2> /dev/null | grep -E "^$2=" | cut -d= -f2 | median; }
printf '| | %s | angerspren | |\n|---|---|---|---|\n' "$name"
row() {
  local a b; a=$(value "$name" "$2"); b=$(value angerspren "$2")
  [ -n "$a$b" ] || return 0
  awk -v l="$1" -v a="${a:-0}" -v b="${b:-0}" -v u="$3" -v d="$4" '
    function f(x) { x = x / d; return sprintf(x == 0 || x >= 100 ? "%.0f" : x >= 10 ? "%.1f" : "%.2f", x) }
    BEGIN { printf "| %s | %s %s | %s %s | %s |\n", l, f(a), u, f(b), u, (b > 0 ? sprintf("%.1fx", a / b) : "-") }'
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
row 'CPU to open and close the menu' menu_cpu_ms ms 1
row 'CPU per page switch' page_switch_cpu_ms ms 1
row 'CPU for 10 volume changes' osd_cpu_ms ms 1
row 'CPU for 3 notifications' notifications_cpu_ms ms 1
row 'Compositor CPU per idle minute' compositor_idle_cpu_ms_per_min ms 1
row 'Compositor CPU to open and close the menu' compositor_menu_cpu_ms ms 1
row 'Compositor CPU per page switch' compositor_page_switch_cpu_ms ms 1
row 'Compositor CPU for 10 volume changes' compositor_osd_cpu_ms ms 1
row 'Compositor CPU for 3 notifications' compositor_notifications_cpu_ms ms 1
# RAPL counts the whole machine: read these against the idle minute without a shell, measured in the same sessions
row 'Machine energy per idle minute, no shell (package)' pkg_mj_baseline_idle_per_min J 1000
row 'Machine energy per idle minute, no shell (cores)' cores_mj_baseline_idle_per_min J 1000
row 'Machine energy per idle minute (package)' pkg_mj_idle_cpu_ms_per_min J 1000
row 'Machine energy per idle minute (cores)' cores_mj_idle_cpu_ms_per_min J 1000
row 'Machine energy to open and close the menu (package)' pkg_mj_menu_cpu_ms J 1000
row 'Machine energy per page switch (package)' pkg_mj_page_switch_cpu_ms J 1000
row 'Machine energy for 10 volume changes (package)' pkg_mj_osd_cpu_ms J 1000
row 'Machine energy for 3 notifications (package)' pkg_mj_notifications_cpu_ms J 1000
