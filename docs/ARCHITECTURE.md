# Architecture

```
            sys  (kernel: sockets, memfd, spawn, inotify, poll)
             |
  wayland  dbus  pipewire  hyprland     sans-IO protocol state machines
             |
          services                      notifications, tray, mpris, upower, networkmanager, bluez
   desk                                 settings, colors, desktop entries, icons, emoji, clipboard
  paint --> ui                          software canvas + text; layout, widgets, animation, input
             \     |
               shell                    state, views, event loop, ipc  (shell.main)
```

## The shape of a protocol client

```blood
pub struct Client { pub tx: std.bytes.Bytes, pub tx_fds: Vec<i32>, .. }
pub fn Client.new(..) -> Client                       // queues the handshake in tx
pub fn Client.receive(mut c: Client, bytes: [u8], ..) // any split of the stream; updates state, queues replies and events
pub fn Client.next_event(mut c: Client) -> Option<Event>
```

The loop writes `tx` when the socket allows it (and clears what was sent), and feeds what it reads.
Requests are methods that append to `tx`. A protocol error sets `pub failed: Option<str>`; the loop
then drops the connection and, for D-Bus and PipeWire, reconnects later. Nothing in these packages
traps on input.

## paint

Pixels are premultiplied `0xAARRGGBB` in a `Vec<u32>`, exactly wl_shm ARGB8888. Coordinates are
physical pixels in `f32`; `ui` multiplies by the output scale. `Canvas` has a clip rectangle; everything
drawn is clipped. All shapes are antialiased. Fonts are found by family, sized in pixels, with
variable axes for Material Symbols (`FILL`, `wght`, `GRAD`, `opsz`) whose icons are ligatures of their names.

## ui

Declarative: every frame `draw(state, mut v)` describes the tree, `ui` lays it out, paints it, and
remembers hit regions with their messages. State that belongs to the toolkit (animations, scroll
offsets, hover) is keyed by path and lives in the `Scene`. The scene reports whether it needs another
frame, which rectangles changed, and the input region.

## Mandra parity

The behaviour spec is mandra's QML in `../mandra/src`; sizes, colors, durations and easings come from
`config/Sizes.qml`, `config/Colors.qml` and the widgets. Two deliberate differences: the clock wakes
once a minute, and cava only runs while its bars are visible.
