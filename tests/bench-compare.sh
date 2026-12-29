#!/usr/bin/env bash
# Benchmarks angerspren against another shell in the test VM and prints a table, angerspren as the reference.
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
"$here/bench-table.sh" "$work" angerspren "$name"
