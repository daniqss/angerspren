# Plan

What comes after parity with mandra: making the shell cheaper where it was measured to waste, and measuring better.
Coding agents follow this file.

## How to use this file

- Read it before you start an iteration, together with `CLAUDE.md` and `docs/ARCHITECTURE.md`.
- Work on one iteration at a time, in order, unless an iteration says it can go in parallel.
- When an iteration lands, update it here: mark it **done** with the date, and write the measured numbers before and
  after (median and range, the command, the results folder). Put the new figures in `docs/BENCHMARK.md` too.
- If a measurement contradicts this plan, the measurement wins. Change the plan and say why.
- Keep it short. Delete what no longer helps the next agent.

## Where things stand

Every feature of mandra is implemented (`docs/STATUS.md`). `nix flake check` runs the unit, property and model tests and
eight live suites in the microVM. The figures that matter come from the second host pass in `docs/BENCHMARK.md`
("Second pass, CPU fixed at 2.9 GHz"), raw data in `bench-results/fixed/`. Median (range) of 5 runs:

| | angerspren | mandra |
|---|---|---|
| CPU to open and close the menu | 8.7 ms (8.3-8.8) | 12.6 ms |
| Compositor CPU for the same | 5.0 ms (5.0-5.3) | 5.1 ms |
| CPU per page switch | 29.9 ms (29.9-30.4) | 69.5 ms |
| CPU per idle minute | 1.51 ms (1.38-1.78) | 37.5 ms |
| Wakeups per idle minute | 62 (7-62), two groups: 7-9 and 62 (explained and fixed in I2) | 347 |
| Memory of the shell (PSS) | 26.5 MB (26.4-26.6) | 262 MB |
| Start until the bar is mapped | 67 ms (67-92) | 1366 ms |

Profile of the menu (`bench-results/fixed/profile/`, 40 toggles): per opening and closing 8.5 ms, 24.5 M cycles,
34.8 M instructions, 344 page faults. `Canvas.resize` filling one `Vec.push` at a time is 25%, zeroing again in
`Display.paint` 5.5% and in `resize` 3.2%, `pwrite` 7.4%, the kernel allocating and zeroing shmem pages at least 11%.

These are the baseline for every acceptance criterion below: menu 8.7 ms shell CPU, 5.0 ms compositor, 344 page
faults per toggle, idle 1.51 ms per minute, 7 wakeups per minute, PSS 26.5 MB.

## Decision record: Blood's `ui` module is not adopted

Evaluated on 2026-12-29 against Blood 0.0.25 (tag `v0.0.25`, commit 427981f). Verdict: keep `pkg/paint` + `pkg/ui` and
optimise them. Full report: `reports/Evaluación del ui de Blood.md`. Notes and raw data:
`research_notes/Evaluación del ui de Blood/` (`capacidades_ui.md`, `costes_render.md`, `encaje_y_migracion.md`,
`proto/`, `results/`).

Why, measured with a one-bar prototype (1920x40 layer surface, three labels) in `tests/host-session.sh` sessions:

- 78.5 MB PSS for one bar. angerspren's whole shell is 26.5 MB.
- 202 MiB of VRAM with the stock wgpu-native, 26 MiB with a patched one (`MemoryHints::MemoryUsage`). angerspren uses 0.
- Idle is not idle: about 4000 wakeups per minute with the default 16 ms poll wait, at least 301 with `wait_ms = 2000`,
  the cap in its C. About 240 of those come from the NVIDIA driver's `[vkps] Update` thread, which any open Vulkan
  device has. angerspren: 7-62.
- GPU only: wgpu-native v29 on Vulkan, no wl_shm path. Without the renderer no window opens.
- In the GPU-less microVM it segfaults at start in Mesa's device-select layer. It runs only with `NODEVICE_SELECT=1`
  on lavapipe.
- Missing in the 0.0.25 API: xdg_popup (tray), shaped input regions (bar, OSD, toasts), fractional scale, `set_layer` at
  runtime (the menu moves from `Background` to `Overlay`), global shortcuts, drag and drop, output hotplug. No access to
  the registry or `wl_display`, so protocols can only be added by patching its C.
- Each window opens its own Wayland connection and its own poll. The shell would be about five Wayland clients.
- It breaks the repo rules: sans-IO surfaces, one thread and one `poll` (6 threads), idle means idle, no new C (any
  patch to its host is C in this repo).

Re-evaluate only when upstream changes one of these:

- a software or wl_shm path in the Linux host;
- access to the registry or `wl_display`, or rectangle input regions, `set_layer`, xdg_popup in the public API;
- an idle wait of -1 (no 2000 ms cap);
- a way to pass wgpu memory hints at runtime;
- one Wayland connection shared by all windows.

How to re-check:

1. Clone the new tag: `git clone --depth 1 --branch vX.Y.Z https://github.com/anomalyco/blood`. Grep
   `pkg/ui/linux/*.c` for `wl_shm`, `set_layer`, `xdg_popup`, `set_input_region`, and `pkg/ui/linux/shell_linux.c` for
   the `wait_ms > 2000u` cap.
2. If something changed, rebuild the prototype. It vendors Blood's packages into `proto/pkg/` from
   `~/.cache/blood/v1/pkgs/<hash>`: copy them again for the new tag. `proto/bench.sh` and `proto/vm.sh` hard-code a
   vulkan-loader store path and `proto/build-lowmem.sh` a wgpu-native one: update them.
3. `nix develop -c bash "research_notes/Evaluación del ui de Blood/proto/build.sh"`, then
   `bash "research_notes/Evaluación del ui de Blood/proto/run-host.sh"` (3 + 3 fresh `tests/host-session.sh` sessions,
   results in `results/host-N` and `results/lowmem-N`). Method and tables to compare with: `costes_render.md` § 3-4.
4. Fix the CPU first (see ground rules). The first evaluation ran with the clock free.

Ideas that may be worth borrowing, as ideas only, not code, and unverified whether they separate from `ui`'s FFI: the
`ui.Wakeup` contract, the UAX#29 cursor steps of `text/edit_core.blood` (word movement and undo, which `docs/STATUS.md`
lists as missing), and the springs of `motion`.

## Ground rules for performance work

- Never start a shell, a compositor, PipeWire or anything with audio in the user's running session. The user's desktop
  is not a test bench.
- Host measurements only through `tests/host-session.sh`, `tests/bench-host.sh` and `tests/profile-host.sh`. They nest
  a Hyprland with a private D-Bus and null sinks.
- Tests run in the microVM: `vm-run` for one script, `nix flake check` for everything,
  `nix build .#checks.x86_64-linux.menu -o out` for one live suite.
- Anything that needs root is done by the user. Give them the literal commands, in order, and always end with
  `sudo bench-cpu auto`. The usual ones:
  - `sudo bench-cpu fixed` (performance governor and EPP, turbo off, every core at 2.9 GHz) before a pass,
    `sudo bench-cpu auto` after it. `bench-cpu` alone shows the state.
  - `sync; echo 3 | sudo tee /proc/sys/vm/drop_caches` before a cold start.
  - `sudo sysctl kernel.kptr_restrict=0` and `sudo sysctl kernel.perf_event_paranoid=1` for kernel symbols in a profile.
  - `udevadm` rules, for example to make counters readable.
- Compare only passes run under the same conditions: fixed CPU, same mandra store path, same settings file. The fixed
  pass used `/nix/store/kfpn53vyklnswhmq66v4vm891p4jc7w8-mandra-0.1.0/bin/mandra`, bar namespace `quickshell`,
  `~/.config/mandra/settings.json`.
- RAPL package energy over blocks of a few seconds is unusable: mandra's volume block came out below the machine's idle
  floor. Use the cores domain, or blocks of 30 s or more with a baseline of the same length just before.
- Record machine metadata. `bench-host.sh` writes `RESULTS_DIR/machine` (CPU, governor, turbo, frequencies, EPP,
  sched_ext, GPU, load). Keep it with every pass and note the load and what else was open.
- Report median and range, never one run. Say what was measured and what is assumed or estimated. The gains written in
  this plan are estimates from the profile until an iteration measures them.

## Iterations

Commands used below:

```sh
# a pass of 5 interleaved runs, under `sudo bench-cpu fixed`
tests/bench-host.sh -r 5 -o bench-results/I<n>-after angerspren=flake:.#angerspren=quickshell:bar \
  mandra=/nix/store/kfpn53vyklnswhmq66v4vm891p4jc7w8-mandra-0.1.0/bin/mandra=quickshell
# the three implementations, plus code size (docs/BENCHMARK.md, "Comparing implementations")
tests/compare-all.sh -r 5
# where the menu's time goes (40 toggles); prints per-toggle counts, reports in OUTDIR
tests/profile-host.sh bench-results/I<n>-after/profile 40
# rasterizer timings
blood bench -k paint --save I<n>-before    # then, after the change:
blood bench -k paint --compare I<n>-before
```

Run them from a graphical Hyprland session inside `nix develop`. `bench-host.sh` builds the working tree with
`nix build .#angerspren`, so the "after" pass measures your change.

### I1. Fill canvases in bulk, clear once

Goal: a new or grown canvas is zeroed once, with a bulk fill, not three times with one push per pixel.

Evidence: 25% of the menu is `fit` in `pkg/paint/canvas.blood` pushing 2.07 M pixels one at a time; 5.5% is
`Canvas.clear` from `Display.paint`; 3.2% is `fill_row` in `Canvas.resize` (measured). An opening goes
`paint_surface` -> `paint.Canvas.new(pw, ph)` -> `Canvas.resize` -> `fit` (push zeros) -> `fill_row(mut c.px, 0)`
(zeros again) -> `Scene.finish` -> `Display.paint` -> `c.clear(area.rect())` over the full damage (zeros a third time).

Steps:

1. `pkg/paint/canvas.blood`, `fit`: grow with one bulk operation. `std.Vec.append_copy(mut v, std.Vec.filled(n, zero))`
   is the obvious candidate. Check with the profile that it ends in a `memset`, not a loop; `std.Vec.filled` is also used
   by `pkg/svg_icons`. If neither is bulk, ask `blood map --sig 'std.Vec.*'` again before writing a loop of your own.
2. `Canvas.resize`: only the pixels kept from before need `fill_row`. Make `fit` return the old length and zero
   `0..min(old, new)`; the grown tail is already zero.
3. `Display.paint` (`pkg/ui/display.blood`): skip `c.clear` when the canvas is known to be transparent. Only the caller
   knows. In `Scene.finish` (`pkg/ui/scene.blood`) the canvas is fresh when it was just resized; pass that down as a
   `fresh: bool`. `paint_surface` in `pkg/shell/surfaces.blood` makes a new canvas itself and only calls
   `s.scene.invalidate()`, so the scene doesn't see it: either let `Scene.finish` do the resize (check that
   `wayland.physical(w, scale120)` and `(w * scale).round()` always agree, or the canvas is rebuilt every frame), or add a
   `Scene` method that marks the next frame as painting on a clean canvas.
4. Add `bench_new_screen` to `pkg/paint/bench.blood`: `Canvas.new(1920, 1080)` per step, and one for a resize that grows.
5. Tests in `pkg/paint/*_tests.blood` and `pkg/ui/*_tests.blood`: a resized canvas is all transparent whether it grew or
   shrank; a fresh canvas painted without the clear gives the same pixels as with it.

Measure: `blood bench -k paint` before and after; `tests/profile-host.sh` and `tests/bench-host.sh` under fixed CPU.

Accept: menu shell CPU at or below 6.5 ms (from 8.7); `fit` and `memset` from `Display.paint` gone from
`report-self.txt`; compositor 5.0 ms unchanged; idle, wakeups and PSS unchanged within their ranges. Estimated gain
about 2.5 ms (assumed).

Risks: `Canvas.px` is `pub`, so a flag on the canvas saying "clean" could lie; keep the knowledge with the caller. The
layers in `Display.paint` (`d.layers`) are cleared per group and must stay so.

### I2. Explain and fix the bimodal idle wakeups — **done** 2026-12-29

The 62 was the shell dialling Hyprland's event socket once a second, in sessions where that socket doesn't exist.
`tests/host-session.sh` made the runtime dir `/run/user/1000/angb.XXXXXX` (26 bytes). Hyprland's instance signature
ends in a number of nine or ten digits. With ten, `.socket2.sock` is 108 bytes, which leaves no room for the nul in
`sun_path`. Hyprland then logs `[Socket2::UnixImpl] path is too long. (2) IPC will not work.` and makes no event socket.
That happened in about half the sessions. `Host.down()` stayed true and `retry_at` came round every `RETRY_MS`.
strace showed `poll(.., 1000) = 0 (Timeout)` 60 times a minute and no `connect` (sys refused the 108-byte path).
In every session measured, a missing `.socket2.sock` went with 64-77 wakeups and a present one with 2-24.

Fix, in the shell: `Backoff` in `pkg/shell/host.blood`. While a peer stays away, each dial that leaves something down
waits twice as long as the one before: 1, 2, 4 ... 60 s. A new hang-up, or everything being up, starts again from 1 s.
Redialling has its own deadline (`dial_at`): `retry_at` still paces Hyprland snapshots at 1 s, and sharing it broke
the menu suite.
Tests: `pkg/shell/host_tests.blood`. Those sessions also lost Hyprland's events (workspaces didn't
update) until the harness was fixed: `tests/host-session.sh` makes `ag.XXXXX` (105 bytes at most to the socket) and stops when Hyprland made no event socket.

A second source in the same idle minute: `ip monitor link` prints a message every few seconds while the host's wifi
card scans unconnected. Each message used to start `ip -j link show type wireguard`, which cost about three more
wakeups (pipe, hang-up, SIGCHLD). `desk.vpn_may_have_changed` now runs the query only for `link/none` links
(wireguard) or messages it can't read. Tests: `pkg/desk/status_tests.blood`.

Measured: `voluntary_ctxt_switches` of every thread of the shell's tree over 60 s, 20 s after start, in
`tests/host-session.sh` sessions with the user's settings, CPU not fixed, other agents running. Before (12 sessions):
median 8.5, range 2-77. That is 2-24 with the event socket and 66-77 in the three sessions without it. After
(14 sessions): median 7, range 4-35. Without the event socket it was 4, 4, 7, 7, 7, 25 and 35. The shell itself had 4-22,
and `ip` 0-13. Runs above 9 had 3-13 `ip monitor` messages (host wifi) and system bus signals: host-session shares the
host's system bus and network, so the shell sees real NetworkManager and link events. `bench-host.sh` under fixed CPU
was not run again here (other agents were using the machine).

What's left in a quiet idle minute (strace): the clock's minute (a poll timeout, a frame and its done event, 2-3),
SIGCHLD from the signal fd, a system bus signal now and then, and one dial a minute while a peer stays away.

### I3. Keep the menu's canvas and buffer for a while after closing

Goal: reopening the menu soon after closing it reuses warm memory instead of allocating and faulting 8 MB twice.

Evidence: at least 11% of the menu is the kernel allocating and zeroing shmem pages; 344 page faults per toggle
(measured). On close, `paint_surface` replaces the canvas with `paint.Canvas.new(0, 0)` and calls `way.clear(s.id)`;
`Client.clear` (`pkg/wayland/present.blood`) calls `drop_buffers` (`pkg/wayland/surface.blood`), which frees every slot
and its memfd. On open, `fit_slot` makes a new memfd and `pwrite` faults its pages in.

Steps:

1. Close: keep the canvas's capacity with `s.canvas.resize(0, 0)` instead of a new canvas. Keep resetting the scene;
   hover must not survive.
2. `pkg/wayland`: add a way to blank a surface but keep its newest buffer, for example a `keep: bool` on `Client.clear`
   or a separate request. It attaches the 1x1 blank like `Client.clear` and marks the pool resting, so `free_idle`
   frees only the extra slots once the compositor releases them. Add a request that drops what was kept.
3. Expiry: a deadline in the shell, for example `kept_until: Option<u64>` on `Surface`, included in `Host.timeout`. It
   exists only while something is kept, so idle stays idle. When it passes: drop the canvas and the kept buffer. Start
   with 5 s; make the value a named constant with a comment saying why.
4. Tests: `pkg/wayland/client_tests.blood` for the request sequence (attach blank, keep one buffer, release, drop);
   `pool_tests.blood` for the pool; a shell test that the deadline is set on close and gone after expiry.

Memory trade-off, to write down in `docs/BENCHMARK.md` when it lands: for up to the expiry after a close, about 8 MB of
canvas (in the shell's PSS) and about 8 MB of shared memory (in "memory the whole system needs") at 1920x1080. After
expiry it is as today.

Measure: `tests/profile-host.sh` (its toggles are 0.25 s apart, so they all hit the warm path) and `tests/bench-host.sh`.
Also measure an opening after expiry (I6 adds that block); the warm figure alone would flatter this change.

Accept: with I1, menu shell CPU at or below 5 ms and page faults at or below 50 per toggle on the warm path (estimated
4-5 ms, assumed); first opening after expiry no worse than before; PSS after use within 1 MB of 26.5 MB once expired.

Risks: memory held while the user isn't looking at the menu. The compositor may still read the kept buffer: never write
it until it is released (`pool.blood` already tracks `Hold`).

### I4. A menu surface the size of its card

Goal: paint and copy the card's pixels, not the whole screen's.

Evidence: the menu is a full-screen layer surface (`menu_style` anchors `FULL`, input `.Everything`), and `draw_menu`
(`pkg/shell/menu.blood`) fills it with a constant scrim (`"dim"`, `DIM_ALPHA` 89) under a card of `MENU_WIDTH` 720 by
about 570 logical pixels: about 20% of a 1920x1080 screen (assumed from the sizes). Hyprland advertises
`wl_subcompositor` (checked 2026-12-29 with `wayland-info` against the host Hyprland 0.57.2; recheck in the nested session).

Steps:

1. Confirm the globals in a nested session and keep the output with the iteration:
   `tests/host-session.sh bench-results/I4 bash -c 'nix shell nixpkgs#wayland-utils -c wayland-info > "$BENCH_OUT/wayland-info"'`.
2. `pkg/wayland/client.blood`, `on_registry`: bind `wl_subcompositor` like the others. Add a request that makes a
   subsurface of a surface, with its own viewport, a position and sync mode, and that `present`, `set_input_region` and
   pointer events treat like any other `SurfaceId`.
3. The parent menu surface shows the scrim as one pixel stretched by the viewport, like the 1x1 blank of
   `Client.clear`, but with the scrim color. No canvas for it. It keeps input `.Everything`; a click on it is the
   backdrop click (`.Menu(.Backdrop)`), now handled by the host from the surface it hit.
4. The card goes on the subsurface, drawn by the scene without the `"dim"` rect. Size it to the largest card (the page
   height morphs between pages): a size that changes per frame would make `fit_slot` reallocate.
5. Keyboard stays on the layer surface (`keyboard: .Exclusive` when open). The layer change at runtime is unchanged.
6. Tests: request sequences in `client_tests.blood`; the live `menu` check (`nix build .#checks.x86_64-linux.menu -o out`)
   with its screenshots compared against the current ones.

Measure: as I1, plus PSS after use and system memory.

Accept: menu shell CPU at or below half of what it is after I1/I3; compositor menu CPU at or below 5.0 ms; screenshots
of every page identical apart from antialiasing at the card's edge; no change to idle.

Risks: Hyprland's handling of subsurfaces of layer surfaces, and of input on a surface with a 1x1 buffer, must be seen
in the live check, not assumed. Pointer coordinates move to the subsurface's origin. Without `wl_subcompositor` keep the
full-screen path. This is the largest change in the plan: design it together with I3, since both decide how much memory
the menu keeps.

### I5. Let the compositor draw solid fills and fades

Goal: use the compositor's GPU for what it can do from a protocol request, without linking EGL or Vulkan.

Evidence: the wallpaper crossfade (`mixed` in `pkg/shell/wallpaper.blood`) costs 1.93 ms per frame and scaling it in the
painter child 19.7 ms (`bench_crossfade`, `bench_wallpaper_scaled`, `bench-results/fixed/paint.txt`, measured); 400 ms
of fade at 60 Hz is about 46 ms of CPU per wallpaper change (assumed). `Client.clear` allocates a memfd for its 1x1
blank. The menu scrim is constant (I4). Hyprland advertises `wp_single_pixel_buffer_manager_v1`, `wp_alpha_modifier_v1`
and `wp_viewporter` (checked 2026-12-29 with `wayland-info` against the host Hyprland 0.57.2, which also lists
`wp_presentation`, `wp_fifo_manager_v1`, `wp_commit_timing_manager_v1` and `zwp_linux_dmabuf_v1`; recheck as in I4 step 1).

Steps:

1. Bind `wp_single_pixel_buffer_manager_v1` and `wp_alpha_modifier_v1` in `on_registry`. Both are optional: without
   them the current code paths stay.
2. Single-pixel buffers (premultiplied 32-bit channels) for `Client.clear`'s blank and for the scrim of I4.
3. Wallpaper fade: the new picture on a subsurface (needs I4's subsurface request) whose alpha the compositor
   multiplies with `wp_alpha_modifier_surface_v1.set_multiplier` each frame, instead of `mixed` in the CPU. A plain-color
   old wallpaper becomes a single-pixel buffer.
4. Wallpaper scaling: send the picture at its own size and let the viewport scale and crop it
   (`set_source`/`set_destination`), when the compositor's filter is acceptable. The user's wallpaper is already
   1920x1080, so this matters for other pictures and scales.
5. Tests: request sequences in `client_tests.blood`; the live `wallpaper` check.

Measure: `tests/bench-host.sh` plus a wallpaper change block (add it to `tests/bench.sh`: CPU of the shell and of the
compositor across one change).

Accept: shell CPU per wallpaper change at most a third of today's, with the compositor's CPU for the change not up by
more than the shell saved; menu figures not worse.

Risks: the scaling filter becomes Hyprland's choice; compare screenshots. Other compositors may lack the protocols, so
both paths stay tested.

### I6. Better measurements

Goal: measure what people see and what the CPU does, not only CPU time sums. Most of these can go in parallel with
I1-I5, and some are needed to judge them.

1. Latency to the screen. Bind `wp_presentation` in `pkg/wayland` and, only when a debug variable is set (a new
   `ANGERSPREN_*` one), ask for feedback on each commit and log the time from the shortcut to the presented frame.
   Without the variable nothing is requested, so idle stays idle. For mandra, `WAYLAND_DEBUG=1` plus Qt's own
   presentation time.
2. A per-frame histogram: frames per opening, damaged area, time per frame (p50, p95, max), with the first opening
   kept apart from later ones. Add a block to `tests/bench.sh` that opens the menu once after more than I3's expiry.
   Harness part done 2026-12-29: `menu_first_cpu_ms` (and its cycles) is the first opening after the start, apart
   from the warm ones. Still to do: the histogram, and the opening after I3's expiry.
3. Cycles and instructions per block, for both shells: `perf stat -e cycles,instructions -p PID` around each block of
   `tests/bench.sh`. They don't depend on the clock, so they explain the first host pass's unexplained 12.8 ms.
   **Done 2026-12-29 (harness)**: `cycles_BLOCK`, `instructions_BLOCK` and `compositor_*` in `tests/bench.sh`, rows
   in `tests/bench-table.sh`; skipped without perf or with `perf_event_paranoid` above 1. No pass measured with them yet.
4. Energy: blocks of 30 s or more that repeat the action, a baseline of the same length just before, mean power with a
   confidence interval, cores domain first. Once with `scx_lavd` off, done by the user.
   **Harness done 2026-12-29**: `energy_ACTION_{cores,pkg}_{j,w}` over 30 s blocks (`BENCH_ENERGY_S`) for the menu,
   page switches, volume and notifications, minus an idle block of the same length just before. The confidence
   interval and the pass with `scx_lavd` off are still to do.
5. Cold start: `drop_caches` (root, by the user) before the first round. `bench-host.sh` runs all rounds in one go, so
   either the user runs one round at a time after the drop, or the user adds a subcommand to their `bench-cpu`.
6. Scenario B: Hyprland on DRM/KMS on another TTY at 144 Hz, with a real vblank. Write a script for it; the user runs
   it, since it takes over a real display.
7. GPU cost of uploading shm buffers: `nvidia-smi dmon` (coarse), or Hyprland's `debug:overlay` timings.
8. **Done 2026-12-29 (harness)**: N shells in one pass and code size. `tests/bench-host.sh` takes
   `NAME=COMMAND=BAR_NAMESPACE` candidates (`flake:REF` builds one), `tests/bench-table.sh` prints N columns with
   ratios to the first, `tests/loc.sh` counts code per tree, `tests/compare-all.sh` runs both for the CPU painter,
   the GPU `ui` port and mandra. The idle wakeups per process and thread (I2 step 1) are in every run.

Accept: each new figure is in `docs/BENCHMARK.md` with its method; the harness changes are in `tests/` and keep their
usage lines in the header comment.

### I7. Study: draw straight into the memfd

Goal: decide whether mapping the shared memory and drawing into it is worth it. A study, not a change.

Evidence: `pwrite` is 7.4% of the menu, plus part of the kernel's page work (measured). `store_pixels` in
`pkg/wayland/present.blood` copies the canvas with `Pixels.pwrite`.

Questions to answer: can Blood bind `mmap`/`munmap` the way `pkg/sys/sys.blood` binds `memfd_create`, and write through
the mapping without C? If not, it needs C, which the rules forbid. How would the canvas live in memory the compositor
reads, when `pool.blood` is built on never touching a buffer the compositor holds? Does it still pay after I1-I4?

Accept: a short note in `research_notes/` with the answer and, if positive, a measured prototype.

### Deferred or rejected

- **Multithreading.** `blood map` shows no public thread API in `std` (there is `thread_id` and the runtime's internal
  `std/rt/thread.blood`, nothing to spawn one). Threads would need pthreads in C, against the rules, and the one-poll
  design is what gives 2 threads and 7 wakeups. Per-frame work is a few ms and about half of it is waste that I1-I4
  remove. The large jobs (decoding and scaling the wallpaper) already run in a child process; if more is needed, more
  painter children, not threads.
- **io_uring.** The menu makes 5 context switches per toggle. The kernel's cost is copying and allocating pages, which
  io_uring removes neither of. Hardened kernels often disable it, which would mean two paths in `pkg/sys`. Before
  closing it for good: `perf trace -s` on the menu. If syscalls other than `pwrite` are below 5% of its time, it stays
  closed.
- **Full GPU rendering** (dmabuf with EGL or Vulkan). That is what mandra does, and here it costs 262 MB, 89-107 MiB of
  VRAM, 15 threads and 1.4 s to start. angerspren already uses less CPU per action. I5 gets the useful part without the
  cost.
- **Blood's `ui`.** See the decision record.

## Known harness issues and limits

- The headless output of the nested Hyprland paces frames with a timer, not a vblank. Latency figures need scenario B.
- `scx_lavd` (sched_ext, through `scx_loader.service`) was on in every host pass. `bench-host.sh` records it in
  `machine`.
- Nested Hyprland left a helper child stuck on a lock after each round. `cleanup` in `tests/host-session.sh` now kills
  it. If `pgrep -a Hyprland` shows leftovers after a pass, that came back.
- `tests/profile-host.sh` needs `perf_event_paranoid` at 1 or lower, and `kptr_restrict` at 0 for kernel symbols.
- `bench-results/` is gitignored. Results live only on this machine: cite them by folder and copy the figures into
  `docs/BENCHMARK.md`.
- `research_notes/` and `reports/` are in the repo root.
- In the microVM there is no GPU and the shared file system slows the start. Use it for tests, not for host figures.

## Finishing an iteration

1. `blood check && blood lint`.
2. `blood test` on every package you touched (for example `blood test pkg/paint`, `blood test pkg/ui`,
   `blood test pkg/wayland`, `blood test pkg/shell`); new property tests once with `--seeds 200`, and the plain suite too.
3. `nix flake check`.
4. The user runs `sudo bench-cpu fixed`; then `tests/profile-host.sh` and `tests/bench-host.sh` into
   `bench-results/I<n>-after/`; then the user runs `sudo bench-cpu auto`.
5. Compare with `bench-results/fixed/` (or the previous iteration's results). Update `docs/BENCHMARK.md` and this file:
   done, date, before and after, folder.
