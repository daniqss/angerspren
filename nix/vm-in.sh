# Real input through uinput: vm-in move X Y | click [left|right|middle] | press B | release B | scroll N
#                            | key super+a | keydown K | keyup K | type TEXT
pipe=$XDG_RUNTIME_DIR/dotool
size() { hyprctl monitors -j | jq -r '.[0] | "\(.width) \(.height)"'; }
case $1 in
  move) read -r w h < <(size); awk -v x="$2" -v y="$3" -v w="$w" -v h="$h" 'BEGIN { printf "mouseto %f %f\n", x / w, y / h }' ;;
  click) echo "click ${2:-left}" ;;
  press) echo "buttondown ${2:-left}" ;;
  release) echo "buttonup ${2:-left}" ;;
  scroll) echo "wheel $2" ;;
  key) echo "key $2" ;;
  keydown) echo "keydown $2" ;;
  keyup) echo "keyup $2" ;;
  type) echo "type $2" ;;
  *) echo "vm-in: unknown $1" >&2; exit 2 ;;
esac > "$pipe"
sleep 0.05
