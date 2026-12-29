# vm-run [-o OUTDIR] [-r ROOT_SCRIPT] [-t SECONDS] [-m WxH@HZ] [-s SCALE] SCRIPT [FILE..]
#
# Boots the test microVM, runs SCRIPT as an unprivileged user inside a Hyprland session with FILEs beside
# it, and exits with its status. Everything SCRIPT writes to ~/out lands in OUTDIR.
out=./vm-out root='' timeout=300 mode='' scale=''
while getopts o:r:t:m:s: f; do
  case $f in o) out=$OPTARG ;; r) root=$OPTARG ;; t) timeout=$OPTARG ;; m) mode=$OPTARG ;; s) scale=$OPTARG ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1))
script=$1; shift
dir=$(mktemp -d "${TMPDIR:-/tmp}/angvm.XXXXXX")
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/job/in" "$dir/job/out" "$out"
out=$(realpath "$out")
cp "$script" "$dir/job/in/cmd"
[ -z "$root" ] || cp "$root" "$dir/job/root"
[ $# -eq 0 ] || cp -rL "$@" "$dir/job/in/"
printf 'VM_TIMEOUT=%q\nVM_MODE=%q\nVM_SCALE=%q\n' "$timeout" "$mode" "$scale" > "$dir/job/env"
(cd "$dir" && timeout $((timeout + 90)) microvm-run < /dev/null > console.log 2>&1) || true
cp "$dir/console.log" "$out/"
cp -r "$dir/job/out/." "$out/"
cat "$out/log" 2>/dev/null || true
[ -e "$dir/job/status" ] || { echo "vm-run: the vm never finished, see $out/console.log" >&2; tail -n 30 "$out/console.log" >&2; exit 98; }
exit "$(cat "$dir/job/status")"
