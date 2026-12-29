#!/usr/bin/env bash
# Profiles what opening and closing the menu costs angerspren on this machine and writes the reports to OUTDIR.
#   tests/profile-host.sh [OUTDIR] [TOGGLES]
# Run it inside `nix develop`, from a graphical Hyprland session, with perf_event_paranoid <= 1. It builds angerspren
# with symbols, starts it in a session of its own (tests/host-session.sh) and records it with perf while the menu opens
# and closes TOGGLES times (default 40): perf stat for the counts, perf record for where the time goes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$here/../bench-results/profile-$(date +%F-%H%M)}
toggles=${2:-40}
mkdir -p "$out"
out=$(realpath "$out")

# the same program the package installs, with symbols, behind the package's own wrapper (fonts, emoji data, PATH)
(cd "$here/.." && blood build shell.main --symbols -o "$out/angerspren-symbols")
pkg=$(nix build --no-link --print-out-paths "$here/..#angerspren")
sed "s|\"$pkg/bin/.angerspren-wrapped\"|\"$out/angerspren-symbols\"|" "$pkg/bin/angerspren" > "$out/angerspren"
chmod +x "$out/angerspren"
grep -q "$out/angerspren-symbols" "$out/angerspren" || { echo "profile-host: the package's wrapper changed, can't point it at the build" >&2; exit 1; }

cat > "$out/inside.sh" << 'S'
set -u
export ANGERSPREN_SETTINGS=$SETTINGS
"$BENCH_OUT/angerspren" > "$BENCH_OUT/shell.log" 2>&1 & pid=$!
until hyprctl layers -j | jq -e '[.[].levels[][] | select(.namespace == "quickshell:bar")] | length > 0' > /dev/null; do sleep 0.05; done
sleep 5
global() { hyprctl dispatch "hl.dsp.global(\"quickshell:$1\")" > /dev/null; }
hyprctl dispatch 'hl.dsp.cursor.move({ x = 300, y = 900 })' > /dev/null
# warm: the first opening loads icons and builds caches, which is not what this is about
global menu-toggle-launcher; sleep 1; global menu-toggle-launcher; sleep 1
menu() { for _ in $(seq "$TOGGLES"); do global menu-toggle-launcher; sleep 0.25; global menu-toggle-launcher; sleep 0.25; done; sleep 1; }

perf stat -x, -o "$BENCH_OUT/stat.csv" -e task-clock,cycles,instructions,cache-misses,context-switches,page-faults -p $pid &
s=$!; sleep 0.5; menu; kill -INT $s; wait $s

perf record -F 1999 --call-graph dwarf,32768 -o "$BENCH_OUT/perf.data" -p $pid 2> "$BENCH_OUT/record.log" &
r=$!; sleep 0.5; menu; kill -INT $r; wait $r
kill $pid
S
SETTINGS=${SETTINGS:-$HOME/.config/mandra/settings.json} TOGGLES=$toggles "$here/host-session.sh" "$out" bash "$out/inside.sh"

cd "$out"
perf report -i perf.data --no-children --sort symbol --stdio --percent-limit 0.5 -g none > report-self.txt 2> /dev/null
perf report -i perf.data --children --sort symbol --stdio --percent-limit 2 -g caller,0.5,callee --max-stack 24 > report-tree.txt 2> /dev/null
perf report -i perf.data --no-children --sort dso --stdio -g none > report-dso.txt 2> /dev/null
echo "profile-host: per toggle (open + close), from $toggles:"
awk -F, -v n="$toggles" '$3 != "" { printf "  %-18s %14.0f\n", $3, $1 / n }' stat.csv
echo "profile-host: reports in $out (report-self.txt first)"
