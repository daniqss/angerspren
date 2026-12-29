#!/usr/bin/env bash
# Counts each tree's own code and prints a markdown table, one column per tree.
#   tests/loc.sh [-x GLOB]... [NAME=]TREE...
# Lines that are blank or only a comment don't count (`//`, `/* */` and `#` comments, by language; a comment after code
# does). Files are what git tracks plus untracked ones it doesn't ignore (every file, outside git). Left out as not the
# project's own: .blood/ (Blood's package cache), build/, result*, bench-results/, research_notes/, reports/,
# node_modules/, vendor/ and third_party/ at any depth, any directory holding a file named VENDORED, and every path
# matching a -x GLOB (relative to the tree, e.g. -x 'pkg/wgpu_host/*'). Docs, locks and config files aren't code.
# Each cell is lines (files).
set -euo pipefail
usage() { sed -n '2,3p' "$0" | sed 's/^# *//' >&2; exit 2; }
extra=()
while getopts x:h o; do case $o in x) extra+=("$OPTARG") ;; *) usage ;; esac; done
shift $((OPTIND - 1))
[ $# -ge 1 ] || usage
kinds=(blood blood_tests c qml js py sh nix)
declare -A label=([blood]='Blood' [blood_tests]='Blood tests (`*_tests.blood`)' [c]='C' [qml]='QML' [js]='JavaScript'
  [py]='Python (test helpers)' [sh]='Shell' [nix]='Nix')

kind_of() { # PATH -> kind, or nothing
  case $1 in
    *_tests.blood) echo blood_tests ;; *.blood) echo blood ;; *.c | *.h) echo c ;; *.qml) echo qml ;;
    *.js | *.mjs) echo js ;; *.py) echo py ;; *.sh | *.bash) echo sh ;; *.nix) echo nix ;;
  esac
}
excluded() { # PATH
  case /$1 in
    /.blood/* | /build/* | /result* | /bench-results/* | /research_notes/* | /reports/* | /.git/* | /.direnv/* \
      | */node_modules/* | */vendor/* | */third_party/*) return 0 ;;
  esac
  local g; for g in ${extra[@]+"${extra[@]}"}; do [[ $1 == $g ]] && return 0; done
  local d=$1; while [[ $d == */* ]]; do d=${d%/*}; [ ! -e "$tree/$d/VENDORED" ] || return 0; done
  return 1
}
# FILES... on stdin as NUL-separated, STYLE (slash: // and /* */, hash: #, nix: # and /* */) -> code lines
count() {
  xargs -0 -r awk -v style="$1" '
    FNR == 1 { block = 0 }
    {
      l = $0; sub(/^[ \t]+/, "", l); sub(/[ \t\r]+$/, "", l)
      if (block) { if (index(l, "*/")) { block = 0; l = substr(l, index(l, "*/") + 2); sub(/^[ \t]+/, "", l) } else next }
      if (l == "") next
      if (style != "hash" && substr(l, 1, 2) == "/*") {
        if (!index(substr(l, 3), "*/")) { block = 1; next }
        l = substr(l, index(substr(l, 3), "*/") + 4); sub(/^[ \t]+/, "", l); if (l == "") next
      }
      if (style == "slash" && substr(l, 1, 2) == "//") next
      if (style != "slash" && substr(l, 1, 1) == "#") next
      n++
    }
    END { print n + 0 }' | awk '{ s += $1 } END { print s + 0 }'
}
style_of() { case $1 in sh | py) echo hash ;; nix) echo nix ;; *) echo slash ;; esac; }

names=()
declare -A cell
for arg in "$@"; do
  if [[ $arg == *=* ]]; then name=${arg%%=*} tree=${arg#*=}; else tree=$arg name=$(basename "$(realpath "$arg")"); fi
  [ -d "$tree" ] || { echo "loc: $tree is not a directory" >&2; exit 2; }
  tree=$(realpath "$tree")
  names+=("$name")
  if git -C "$tree" rev-parse --show-toplevel > /dev/null 2>&1; then
    list() { git -C "$tree" ls-files -z --cached --others --exclude-standard; }
  else
    list() { (cd "$tree" && find . -type f -print0 | sed -z 's|^\./||'); }
  fi
  declare -A nfiles=() lines=()
  for k in "${kinds[@]}"; do nfiles[$k]=0; done
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  while IFS= read -r -d '' f; do
    [ -f "$tree/$f" ] || continue
    excluded "$f" && continue
    k=$(kind_of "$f")
    if [ -z "$k" ] && [ -x "$tree/$f" ] && head -n 1 "$tree/$f" | grep -qE '^#!.*\b(ba|z)?sh\b'; then k=sh; fi
    [ -n "$k" ] || continue
    printf '%s\0' "$tree/$f" >> "$tmp/$k"
    nfiles[$k]=$((nfiles[$k] + 1))
  done < <(list)
  total=0 totalf=0
  for k in "${kinds[@]}"; do
    n=0; [ ! -f "$tmp/$k" ] || n=$(count "$(style_of $k)" < "$tmp/$k")
    cell[$name.$k]="$n (${nfiles[$k]})"
    total=$((total + n)) totalf=$((totalf + nfiles[$k]))
  done
  cell[$name.total]="$total ($totalf)"
  rm -rf "$tmp"; trap - EXIT
done

head='| lines (files) |' line='|---|'
for n in "${names[@]}"; do head+=" $n |"; line+='---:|'; done
printf '%s\n%s\n' "$head" "$line"
for k in "${kinds[@]}" total; do
  any='' r="| ${label[$k]:-**Total**} |"
  for n in "${names[@]}"; do c=${cell[$n.$k]}; [ "$c" = '0 (0)' ] || any=1; r+=" $c |"; done
  if [ -n "$any" ]; then echo "$r"; fi
done
