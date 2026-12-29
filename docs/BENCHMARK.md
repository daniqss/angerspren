# Benchmark against mandra

`tests/bench-compare.sh`, 2026-12-29: median of 3 runs per shell, interleaved, each in a fresh boot of the test microVM (4 cores,
3 GB, 1920x1080, Hyprland 0.57.2, same settings and wallpaper, host otherwise quiet). mandra is 0.1.0 on Quickshell 0.3.2.

**The VM has no GPU.** Quickshell renders with OpenGL, there on the CPU, so its start and animation figures are worse than on a real
desktop and its memory includes the software renderer. On the author's desktop with an NVIDIA GPU the same mandra uses 177-190 MB
(PSS) and 13 threads. Idle figures don't depend on the GPU. angerspren always draws on the CPU.

| | mandra | angerspren | |
|---|---|---|---|
| Cold start until the bar is mapped | 10097 ms | 2529 ms | 4.0x |
| Restart until the bar is mapped | 8781 ms | 2471 ms | 3.6x |
| Memory of the shell (PSS) | 309.4 MB | 24.0 MB | 12.9x |
| Memory the whole system needs for it | 266.3 MB | 25.7 MB | 10.4x |
| Memory after use (PSS) | 304.5 MB | 26.3 MB | 11.6x |
| Threads | 23  | 2  | 11.5x |
| CPU per idle minute | 150 ms | 0 ms | - |
| Wakeups per idle minute | 433  | 2  | 216.5x |
| CPU to open and close the menu | 108 ms | 10 ms | 10.8x |
| CPU per page switch | 225 ms | 20 ms | 11.2x |
| CPU for 10 volume changes | 660 ms | 50 ms | 13.2x |
| CPU for 3 notifications | 2230 ms | 90 ms | 24.8x |

Pixels a surface shares with the compositor are in the second memory row, not in the first.

The start figures are inflated by the VM's shared file system, which is slow at listing icon themes. With the icons in the VM's own
memory the bar is there after 0.7 s with angerspren and 5.7 s with mandra (medians of 4).

## Opening the menu

From receiving the shortcut to handing the frame to the compositor, read from the Wayland traffic of 8 openings each:

| | mandra | angerspren |
|---|---|---|
| first opening | 104 ms | 26 ms |
| later ones, median (range) | 2 ms (1-6) | 9 ms (3-24) |

Once warm both fit in a frame of a 60 Hz screen, so nobody will see a difference; mandra's keeps its scene around and is quicker. It
wasn't checked that the first frame mandra sends already shows the menu.

## On real hardware

`tests/bench-host.sh`, 2026-12-29: median of 5 runs per shell, interleaved, each in a fresh session of its own
(`tests/host-session.sh`: nested Hyprland 0.57.2 drawing on the GPU to a headless 1920x1080@60 output, private D-Bus,
PipeWire with null sinks). i5-9400 (6 cores, `powersave`, turbo on), RTX 3060 Ti with driver 620.73.04, kernel 7.4.0.
The desktop wasn't idle (Steam and terminals open; load 0.8). Raw results stay in `bench-results/`.

Here mandra renders on the GPU. The headless output paces frames with a timer, not a screen's vblank, and the page cache is
warm, so the "cold" start isn't one.

| | mandra | angerspren | |
|---|---|---|---|
| Start until the bar is mapped | 1061 ms | 63 ms | 16.8x |
| Restart until the bar is mapped | 1017 ms | 79 ms | 12.9x |
| Memory of the shell (PSS) | 257 MB | 25.9 MB | 9.9x |
| Memory the whole system needs for it | 232 MB | 27.7 MB | 8.4x |
| Memory after use (PSS) | 246 MB | 30.6 MB | 8.0x |
| Video memory | 89 MiB (105 with the menu open) | 0 MiB | - |
| Threads | 15 | 2 | 7.5x |
| CPU per idle minute | 94 ms | 4.7 ms | 20x |
| Wakeups per idle minute | 319 | 8 | 40x |
| CPU to open and close the menu | 8.7 ms | 12.8 ms | 0.7x |
| CPU per page switch | 53.5 ms | 71.2 ms | 0.8x |
| CPU for 10 volume changes | 223 ms | 116 ms | 1.9x |
| CPU for 3 notifications | 215 ms | 117 ms | 1.8x |
| Compositor CPU per idle minute | 10.3 ms | 9.4 ms | 1.1x |
| Compositor CPU to open and close the menu | 3.8 ms | 7.6 ms | 0.5x |
| Compositor CPU per page switch | 18.0 ms | 20.0 ms | 0.9x |
| Compositor CPU for 10 volume changes | 137 ms | 126 ms | 1.1x |
| Compositor CPU for 3 notifications | 214 ms | 201 ms | 1.1x |

With a GPU mandra is quicker at the menu: opening and closing it costs it 8.7 ms against 12.8 ms, and a page switch 54 against
71, because angerspren paints those pixels on the CPU and the compositor then uploads them (7.6 ms against 3.8 ms on its
side). The rest still favours angerspren. CPU is read from schedstat in ns, so small figures are real now, not 10 ms ticks.
angerspren's idle minute was noisy in three runs out of five (10 ms and 101 wakeups; 72 wakeups; 37 ms) against 4.7 ms and
7 wakeups in the others, which were not explained; the medians leave them out. Video memory was measured with `nvidia-smi` in one extra session per shell; the nested
Hyprland's own was 56 MiB with either, 66 with angerspren's menu open.

### Second pass, CPU fixed at 2.9 GHz

Same harness, 2026-12-29 19:00, after `sudo bench-cpu fixed` (performance governor and EPP, turbo off, every core at
2.9 GHz), `scx_lavd` still on, desktop mostly idle (load 0.4). Median (range) of 5 interleaved runs per shell. Raw results
in `bench-results/fixed/`, the profile of the menu in `bench-results/fixed/profile/`.

| | mandra | angerspren |
|---|---|---|
| Start until the bar is mapped | 1366 ms (1333-1410) | 67 ms (67-92) |
| Memory of the shell (PSS) | 262 MB (255-270) | 26.5 MB (26.4-26.6) |
| Video memory, after use | 107 MiB | 0 |
| CPU per idle minute | 37.5 ms (35.0-88.7) | 1.51 ms (1.38-1.78) |
| Wakeups per idle minute | 347 (337-755) | 62 (7-62) |
| CPU to open and close the menu | 12.6 ms (12.5-12.8) | 8.7 ms (8.3-8.8) |
| CPU per page switch | 69.5 ms (68.9-70.4) | 29.9 ms (29.9-30.4) |
| CPU for 10 volume changes | 112 ms (107-113) | 39.1 ms (39.0-39.5) |
| CPU for 3 notifications | 138 ms (107-141) | 38.8 ms (38.7-40.4) |
| Compositor CPU to open and close the menu | 5.1 ms (5.0-5.2) | 5.0 ms (5.0-5.3) |
| Compositor CPU per page switch | 7.1 ms (6.6-7.3) | 8.4 ms (8.3-8.4) |
| Core energy for 10 volume changes | 11.3 J (10.9-11.6) | 9.0 J (8.8-9.0) |
| Core energy for 3 notifications | 11.5 J (11.0-11.6) | 8.3 J (8.2-8.4) |

With a fixed clock angerspren is cheaper at the menu too (8.7 against 12.6 ms); the 12.8 ms of the first pass came with the
desktop busy and the clock free, and isn't explained. angerspren's idle wakeups are two groups, 7-9 in two runs and 62 in
three: something ticks about once a second in some sessions. RAPL counts the whole machine; its package figures for blocks
of a few seconds are not usable (mandra's volume block came out below the idle floor of the same machine), the core figures
are steadier and are the ones given.

Per opening and closing of the menu (perf, 40 toggles): 8.5 ms, 24.5 M cycles, 34.8 M instructions, 344 page faults. 52% of
it is angerspren's code, 37% the kernel, 10% libc. The menu is a full-screen surface whose canvas and buffers are dropped
when it closes, so every opening rebuilds 1920x1080 pixels: `Canvas.resize` filling the new canvas one `Vec.push` at a time
(25%), zeroing it again in `Display.paint` (5.5%) and in `resize` (3.2%), and `pwrite` into fresh shared memory pages (7.4%
copying plus the kernel's page allocation).
