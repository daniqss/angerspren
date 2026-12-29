# The client against a real PipeWire and WirePlumber. Run it in the microVM, never on a desktop:
#   blood build pipewire.probe.main -o build/probe && vm -o out pkg/pipewire/live.sh build/probe
# The machine has the null sinks "speakers" and "headset", the source "mic", and a snd-dummy card that
# is the default sink and has its volume behind a device route.
probe=./probe
# the tools complain about the missing rtkit otherwise
export PIPEWIRE_DEBUG=0
bad=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1: $3"; else echo "FAIL $1: wanted '$2', got '$3'"; bad=1; fi; }
node() { pw-dump | jq -r --arg n "$1" '[.[] | select(.type == "PipeWire:Interface:Node" and .info.props["node.name"] == $n)][0].id'; }
default() { pw-metadata 0 "$1" 2> /dev/null | sed -n "s/.*value:'{\"name\":\"\([^\"]*\)\"}'.*/\1/p"; }
wp() { wpctl get-volume "$1" | sed 's/Volume: //'; }
# what the last listing of the probe says about a node, as wpctl would
said() { awk -v id="$1" '$1 == "*" { $1 = ""; $0 = $0 } $1 == id { line = $0 } END { print line }' "$2" |
  sed -E 's/.*\] ([0-9]+)(\.[0-9]+)?%( muted)?.*/\1\3/' | awk '{ printf "%.2f%s\n", $1 / 100, $2 ? " [MUTED]" : "" }'; }
target() { sed -nE "s/.*tunes \[.*-> ([0-9]+)$/\1/p" "$1" | tail -n 1; }

for _ in $(seq 100); do [ -n "$(default default.audio.sink)" ] && break; sleep 0.1; done
pw-cat -p -a -P '{ node.name = tunes application.name = Tunes media.name = "A Song" }' /dev/zero 2> /dev/null &
sleep 2
card=$(node "$(default default.audio.sink)"); speakers=$(node speakers); headset=$(node headset); mic=$(node mic); tunes=$(node tunes)
echo "card $card, speakers $speakers, headset $headset, mic $mic, tunes $tunes"
wpctl status

$probe watch 0 > list; cat list
for id in $card $speakers $headset $mic $tunes; do ok "reads $id" "$(wp "$id")" "$(said "$id" list)"; done
ok "default sink is marked" "$card" "$(awk '$1 == "*" && $3 == "Kind.Sink" { print $2; exit }' list)"
ok "stream feeds the card" "$card" "$(target list)"

echo "== the card, through its route"
amixer -c 0 sget Master | tail -n 2
$probe volume "$card" 0.55 > log; ok "volume" "0.55" "$(wp "$card")"; ok "it reads back" "0.55" "$(said "$card" log)"
amixer -c 0 sget Master | tail -n 2
pw-dump | jq -c '.[] | select(.type == "PipeWire:Interface:Device") | .info.params.Route // [] | .[] | { index, device, props: { mute: .props.mute, channelVolumes: .props.channelVolumes }, save }'
$probe mute "$card" > log; ok "mute" "0.55 [MUTED]" "$(wp "$card")"; ok "it reads back" "0.55 [MUTED]" "$(said "$card" log)"
$probe mute "$card" > log; ok "unmute" "0.55" "$(wp "$card")"
$probe drag "$card" > log; ok "a drag ends on its last value" "1.00" "$(wp "$card")"; ok "it reads back" "1.00" "$(said "$card" log)"
ok "nobody saw the drag's echoes" "2" "$(grep -c "^Event" log)"
$probe volume "$card" 0.4 > log; ok "volume again" "0.40" "$(wp "$card")"

echo "== nodes with their own volume"
for id in $speakers $mic $tunes; do
  $probe volume "$id" 0.35 > log; ok "volume $id" "0.35" "$(wp "$id")"; ok "it reads back" "0.35" "$(said "$id" log)"
  $probe nudge "$id" 0.06 > log; ok "nudge $id" "0.41" "$(wp "$id")"
  $probe drag "$id" > log; ok "drag $id" "1.00" "$(wp "$id")"; ok "it reads back" "1.00" "$(said "$id" log)"
done
pw-cli s "$headset" Props '{ channelVolumes: [ 0.512, 0.064 ] }' > /dev/null
$probe volume "$headset" 0.3 > log
ok "balance stays" "[0.064,0.008]" "$(pw-dump | jq -c --argjson id "$headset" '.[] | select(.id == $id) | .info.params.Props[0].channelVolumes | map(. * 1000 | round / 1000)')"

echo "== changes made elsewhere"
$probe watch 3 > log & sleep 1.5
wpctl set-volume "$card" 0.7; wpctl set-mute "$speakers" 1; wait $!
ok "the card's change is an event" 1 "$(grep -c "VolumeChanged { node: $card }" log)"; ok "its value" "0.70" "$(said "$card" log)"
ok "the mute is an event" 1 "$(grep -c "VolumeChanged { node: $speakers }" log)"; ok "its value" "1.00 [MUTED]" "$(said "$speakers" log)"

echo "== defaults and routing"
$probe sink "$headset" > log; cat log
ok "default sink" headset "$(default default.audio.sink)"; ok "configured" headset "$(default default.configured.audio.sink)"
ok "the stream followed" "$headset" "$(target log)"
$probe source "$mic" > log; ok "configured source" mic "$(default default.configured.audio.source)"
$probe route "$tunes" "$speakers" > log; cat log; pw-metadata "$tunes"
ok "routed" "$speakers" "$(target log)"
ok "pw-link agrees" speakers "$(pw-link -l | grep -A1 '^tunes:output_FL' | sed -n 's/.*|-> \([^:]*\):.*/\1/p')"

echo "== the daemon goes away and comes back"
$probe watch 8 > log 2>&1 & p=$!; sleep 1
pkill -x wireplumber; sleep 0.5; (wireplumber > ~/out/wireplumber2.log 2>&1 &); sleep 2
pkill -x pipewire; wait $p; ok "the probe ends with an error" 1 $?; tail -n 1 log
(pipewire > ~/out/pipewire2.log 2>&1 &); sleep 1; pkill -x wireplumber; sleep 0.5; (wireplumber > ~/out/wireplumber3.log 2>&1 &); sleep 3
$probe watch 0 > log; ok "a new client starts clean" 0 $?; cat log
exit $bad
