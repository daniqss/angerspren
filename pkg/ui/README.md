# ui

Declarative views with retained state, painted in software on `paint`. Every frame a closure describes
the whole surface from the app's state; the scene lays it out, keeps what outlives a frame (hover,
animations, scrolling), and repaints only the pixels that changed. An idle scene costs nothing.
`ui.kit` has mandra's shared widgets on top.

## A complete view

`example_tests.blood` holds this code and runs it.

```blood
enum Msg { Typed, Pick { row: u64 }, Point { row: u64 }, Volume, Close }

struct State { apps: Vec<str>, search: ui.TextField, selected: u64, volume: f32, panel: ui.Reveal }

/// Only reads the state: it may run more than once per frame.
fn draw(s: State, t: ui.kit.Theme, mut v: ui.View<Msg>) {
    let sliding = s.panel.slide(v.now(), .Bottom, 300.0)
    v.moving(s.panel.moving(v.now()))
    v.col("panel", ui.Box { w: .Px(400.0), h: .Px(300.0), pad: ui.Insets.all(12.0), gap: 12.0, bg: .Color(t.background), block: true }.slid(sliding)) { mut v =>
        ui.kit.search_field(mut v, t, "search", s.search, "Search", "search", true, .Typed)
        let list = ui.List { count: s.apps.len(), row: 56.0, gap: 2.0, focus: .Some(s.selected), scroll: ui.Scroll { bar: .Some(t.scroll_bar()) } }
        v.list("list", ui.Box { w: .Fill, h: .Fill }, list) { mut v, i =>
            ui.kit.list_row(mut v, t, "row", ui.kit.ListRow { title: s.apps[i], leading: .Symbol(.None), symbol: "apps", selected: i == s.selected })
            v.on_click(.Pick(i))
            v.on_enter(.Point(i))
        }
        ui.kit.volume_slider(mut v, t, "volume", ui.kit.Slider { value: s.volume }, .Volume)
    }
}

fn update(mut s: State, move msg: Msg, info: ui.Info, now: u64) {
    match msg {
        .Typed => s.search.point(info)
        .Pick(row) => { s.selected = row; s.panel.set(false, now) }
        .Point(row) => s.selected = row
        .Volume => s.volume = info.value
        .Close => s.panel.set(false, now)
    }
}

/// Keys go to the field first; what it ignores is the app's.
fn key(mut s: State, key: ui.Key, mods: ui.Mods, now: u64) {
    match s.search.key(key, mods) {
        .Edited => s.selected = 0
        .Ignored => match key {
            .Down => s.selected = std.num.min(s.selected + 1, s.apps.len().saturating_sub(1))
            .Up => s.selected = s.selected.saturating_sub(1)
            .Escape => s.panel.set(false, now)
            _ => {}
        }
        // Copy, Cut and Paste are for whoever owns the clipboard
        _ => {}
    }
}

```

The loop owns a `Scene`, a `Canvas` per surface, one `TextEngine` and one `Images`:

```blood
while scene.next_event() is .Some(e) { update(mut s, e.msg, e.info, now) }
let out = scene.render(mut canvas, mut engine, images, scale, w, h, now) { mut v => draw(s, t, mut v) }
// copy out.damage (physical pixels) to the buffer and commit
// out.animating: render again at the next frame callback; otherwise sleep until
//   the state changes, an event came, or scene.needs_frame()
```

Drain `next_event` after rendering too: content that moves under a still pointer enters and leaves it,
and text fields work out the place the pointer picked while fonts are at hand.

## Rules

- **Draw only reads.** It can run up to three times a frame, because hover and list heights are only known
  after layout. Clone nothing you don't have to: `kit` structs hold `view str`.
- **`on_*` attach to the node declared just before**: a leaf, or the container whose body just ended.
- **Keys** name containers for hover, animation and scrolling, and scope the keys inside. They must be
  unique within the keyed box around them. `""` is fine for plain grouping: such a box is left out of paths and
  scopes. Give a key to everything clickable whose siblings come and go.
- **Paths** reach in from outside: `scene.rect("panel/list/3/row")`. Rows of a list and pages of a morph are
  keyed by their number.
- **Later is on top.** A press goes to the topmost node that wants that button, then to what's below,
  ancestors included, until a node with `block: true`.
- **All lengths are logical pixels**, times are ms from any fixed point. Edges are snapped to physical pixels.

## Layout

| `Size` | |
|---|---|
| `.Hug` | as big as the content (default) |
| `.Fill` | the room the siblings leave; across the main axis, all of it. Hugging parents count its content |
| `.Grow(w)` | `Fill` with a weight |
| `.Part(f)` | this part of the parent's room |
| `.Px(n)` | fixed |

`Box` fields: `w h min_w max_w min_h max_h unfold` · `pad gap align justify own` · `float dx dy` ·
`opacity clip block` · `bg crop border border_color radius snap` · `cursor`.

- `align` is across the main axis (horizontal in stacks), `justify` along it (vertical in stacks). Rows center
  their children across by default, columns and stacks start at the left, as Qt's layouts do.
- `own` overrides `align` for one child. `float` takes a child out of the flow and hangs it at a side or the
  center of its parent's whole box; `Fill` then means `anchors.fill`.
- `dx`, `dy` move a finished node with its content, input included: slides. `box.slid(reveal.slide(..))`.
- `opacity` fades a box as one picture. `crop` paints part of a background without changing its shape.
- `unfold` 0..1 takes only part of the height the content wants.
- Text never shrinks by itself: it elides or wraps when it's `w: .Fill`, `.Px` or past `max_w`.

## View

| | |
|---|---|
| `row col stack (key, box) { mut v => }` | containers |
| `scroll(key, box, Scroll) { mut v => }` | a column that scrolls: `bar`, `smooth`, `rewind` (to the top when it changes) |
| `list(key, box, List) { mut v, i => }` | equal rows, only visible ones built; `focus` is scrolled into view, `jump` to the top, when it changes |
| `list_by(key, box, List, { i => height }) { mut v, i => }` | rows of different heights |
| `morph(key, Morph, box) { mut v, page => }` | pages that fade while the box changes size |
| `rect(key, box)` `space()` | an empty box; what's left over |
| `text(str, Text)` `icon(name, Icon)` | text; a Material Symbol |
| `image(ImageId, Picture)` | `fit`, `radius`, `tint` through its alpha |
| `shape([Seg], Shape)` | an outline whose points are `at(fraction, px)` of the node |
| `field(key, TextField, placeholder, FieldLook, msg)` | a text field; hand the event's `Info` to `TextField.point` |
| `on_click(msg)` `on_click_of(button, msg)` `on_double_click(msg)` | |
| `on_press(button, msg)` | acts on the press |
| `on_drag(slack, msg)` | `DragStart`, `Drag`, `DragEnd`; captured; no click once past a slack above 0 |
| `on_slide(value, vertical, msg)` | press, drag and wheel give `info.value` |
| `on_shown(msg)` | the node wasn't there in the last frame: load what it shows |
| `on_enter(msg)` `on_leave(msg)` `on_wheel(msg)` | `info.delta` in 120ths, `info.steps` whole notches |
| `show_when(bool)` | scrolls the last node into view when it becomes true |
| `hovered(key)` `pressed(key)` `last_rect(key)` `top_row(key)` | usable before the node is declared |
| `animate(key, target, ms, easing)` `animate_color(..)` | `Behavior on`; feeds layout like any number |
| `cycle(key, on, period)` | phase of a loop that finishes its round; `ui.pulse(phase, low, easing)` |
| `moving(bool)` | asks for another frame, for movement the app computes |
| `now()` `width()` `height()` | |

A list whose selection follows the pointer (emoji) shouldn't use it as `focus`, or half visible rows would
jump under it: keep the row chosen by keyboard apart, or call `scene.scroll_to_row`.

A tray icon's shadow is the icon tinted black, floating at (1, 1), declared before the icon.

## Scene

| | |
|---|---|
| `render(mut canvas, mut engine, images, scale, w, h, now, draw) -> Output { damage, animating }` | |
| `measure(mut engine, scale, w, h, now, draw) -> (w, h)` | natural size, for surfaces that fit their content |
| `pointer_move(x, y)` `pointer_leave()` `pointer_button(button, down, now)` `pointer_wheel(delta, now)` | `delta` in 120ths, positive is up (Wayland's sign reversed) |
| `pointer_cancel()` | the compositor took the pointer, such as when a drag to another app starts |
| `mods` | keep the held modifiers here |
| `next_event() -> Option<Event { msg, info }>` | |
| `needs_frame()` `invalidate()` `cursor()` `rect(path)` | |
| `scroll_to(path, y)` `scroll_to_row(path, row, top)` `scroll_into_view(path)` | |

## State the app keeps

| | |
|---|---|
| `Reveal` | `new set toggle finish progress active moving slide`: shown/hidden with OutCubic in, InCubic out |
| `Morph` | `new go finish moving leaving progress opacity between balance` |
| `Countdown` | `new pause resume paused remaining done deadline` |
| `TextField` | `new text set clear insert key point selection selected cursor select_all select_word move_to` |
| `Images` | `new add remove get`; replace a picture by adding a new one, ids name one version |

`Easing.at` has Qt's `Linear OutCubic InCubic InOutCubic InOutQuad InOutSine`.

Font families are indices: give `TextEngine.new` them in the order `ui.MONO, CJK, ICONS, EMOJI`.

## Kit

All take a `ui.kit.Theme` (Colors.qml's names; `Theme {}` has mandra's defaults, `t.accent()` is the gradient,
`t.scroll_bar()` the menu's scrollbar). Sizes are constants in `ui.kit.sizes`. Each declares one node with your
key and leaves it last, so reactions follow it.

| | |
|---|---|
| `icon_button(mut v, t, key, icon, IconButton { size, active, disabled, color, turn })` | |
| `list_row(mut v, t, key, ListRow { title, subtitle, leading, symbol, selected, marked, height })` | |
| `list_row_with(.., row) { mut v => trailing }` | |
| `section_header(mut v, t, text, pad)` | mandra puts 6 above it |
| `volume_slider(mut v, t, key, Slider { value, muted, vertical, thickness, length, color }, msg)` | `info.value` |
| `meter(mut v, t, key, Slider)` | the same, only to look at |
| `node_volume(mut v, t, key, NodeVolume { volume, muted, icon, label }, mute, slide)` | |
| `search_field(mut v, t, key, field, placeholder, icon, focused, msg)` | |
| `bar_indicator(mut v, t, key, Indicator { icon, label, show, vertical, color, weight, opacity, cursor })` | |
| `reveal_text(mut v, key, text, RevealText { shown, color, vertical })` | |
| `separator(mut v, t)` `gradient_text(mut v, t, text, Text)` | |
| `bar_outline(mut v, t, Window)` `edge_tab(mut v, t, edge, Window)` | backgrounds that cover their parent |
| `cava_bars(mut v, t, levels, Bars { vertical, band, gap, reach, color })` | |
| `countdown_bar(mut v, remaining, color)` | first in a card with radius 10 and a border of 1 |
| `cover(mut v, t, key, art, size)` | a note while `art.is_none()` |

## Testing a view

Set `scene.boxes = true`: every character is then a box 0.6 em wide on lines 1.2 em high, so `scene.rect` can be
compared with numbers worked out by hand. Send pointer input, drain `next_event`, compare. A frame rendered
twice must return no damage.

Known limits: content can't be rotated (only text, by a quarter turn, and icons with `turn`), lists don't flick by
dragging, and text fields have no undo.
