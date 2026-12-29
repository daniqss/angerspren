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
three: the shell redialling a missing Hyprland event socket once a second, see "Idle wakeups" below. RAPL counts the whole machine; its package figures for blocks
of a few seconds are not usable (mandra's volume block came out below the idle floor of the same machine), the core figures
are steadier and are the ones given.

Per opening and closing of the menu (perf, 40 toggles): 8.5 ms, 24.5 M cycles, 34.8 M instructions, 344 page faults. 52% of
it is angerspren's code, 37% the kernel, 10% libc. The menu is a full-screen surface whose canvas and buffers are dropped
when it closes, so every opening rebuilds 1920x1080 pixels: `Canvas.resize` filling the new canvas one `Vec.push` at a time
(25%), zeroing it again in `Display.paint` (5.5%) and in `resize` (3.2%), and `pwrite` into fresh shared memory pages (7.4%
copying plus the kernel's page allocation).

### Idle wakeups, explained (2026-12-29)

The 62 of the second pass came from the shell dialling Hyprland's event socket once a second in sessions where the socket
doesn't exist. `tests/host-session.sh` made the runtime dir `/run/user/1000/angb.XXXXXX`. When the last part of
Hyprland's instance signature has ten digits, which happened in about half the sessions, `.socket2.sock` would be 108
bytes. That leaves no room for the nul in `sun_path`, so Hyprland logs `[Socket2::UnixImpl] path is too long` and makes
no socket. The shell now backs off, from 1 s up to one dial a minute (`Backoff`, `pkg/shell/host.blood`). It also no
longer asks `ip` about wireguard for every `ip monitor link` message of a scanning wifi card
(`desk.vpn_may_have_changed`). The harness now makes `ag.XXXXX`, three bytes shorter, and stops when Hyprland has no
event socket, so the benchmarks before this date measured that bug in about half of angerspren's idle minutes.

Wakeups of the shell's tree in an idle minute, `tests/host-session.sh` sessions, CPU not fixed:

| | sessions | median | range | without the event socket |
|---|---|---|---|---|
| before | 12 | 8.5 | 2-77 | 66, 67, 77 |
| after | 14 | 7 | 4-35 | 4, 4, 7, 7, 7, 25, 35 |

The sources of what's left, from strace of the idle shell:
- the clock once a minute: a poll timeout, a frame and its done event (2-3)
- SIGCHLD on the signal fd after a child ends
- a dial a minute while a peer stays away
- the host's own events: the nested session shares the host's system bus and network, so NetworkManager signals and
  `ip monitor link` messages from a scanning wifi card reach the shell

The runs above 9 had 3-13 of those host link messages.

## Comparing implementations

`tests/compare-all.sh` builds angerspren with the CPU painter (`../optimize-cpu-painter-angerspren`), angerspren on
Blood's GPU `ui` (`../use-blood-wgpu-ui-angerspren`; either falls back to `../main-angerspren` when missing, and
`machine` says so) and mandra (`../mandra`), runs `tests/bench-host.sh` on the three interleaved and `tests/loc.sh` on
the three trees, and writes `bench-results/compare-DATE/{table.md,loc.md,machine}` next to the raw runs. Other trees:
`-c`, `-g`, `-m`; `-r RUNS` (default 5, about 9 minutes per run and shell), `-o DIR`, `-s SETTINGS_JSON` (default
`~/.config/mandra/settings.json`, only read). It prints the commands for a pass with the clock fixed and never runs them:

```sh
sudo bench-cpu fixed
nix develop -c tests/compare-all.sh -r 5
sudo bench-cpu auto
```

The pieces on their own:

```sh
# any number of shells, NAME=COMMAND=BAR_NAMESPACE; flake:REF builds REF and runs its main program
tests/bench-host.sh -r 5 -o bench-results/x \
  cpu=flake:../optimize-cpu-painter-angerspren#angerspren=quickshell:bar \
  mandra=/nix/store/kfpn53vyklnswhmq66v4vm891p4jc7w8-mandra-0.1.0/bin/mandra=quickshell
tests/bench-table.sh bench-results/x            # the table again, from the raw runs
tests/loc.sh ../main-angerspren ../mandra       # code size, one column per tree
```

The first shell is the reference: the table's last columns are each other shell divided by it. Cells are the median
over runs and the range when runs differ. A second table gives the idle wakeups per process of each shell's tree;
`NAME-N/out/idle-threads` has them per thread (pid, process, tid, thread, wakeups, cpu ms).

What `tests/bench.sh` measures beyond CPU time, where the machine allows it (neither exists in the test VM, and those
rows are left out):

- **Cycles and instructions** per block, of the shell's tree and of the compositor: `perf stat -e cycles,instructions
  -p PIDS` around each block, attached 0.3 s before it starts. Needs `perf` and `perf_event_paranoid` at 1 or lower;
  `BENCH_PERF=0` turns it off. They don't depend on the clock, so they compare runs with the clock free.
- **First opening of the menu**, open and close once after the start, kept apart from the 20 warm ones.
- **Energy** from RAPL, package and cores, over blocks of 30 s (`BENCH_ENERGY_S`) that repeat one action (toggling the
  menu, switching pages, 10 volume changes and a pause, a notification a second) with an idle block of the same length
  just before, the shell running. The table gives the extra energy over the action block, its energy minus the idle
  block's power times its length, in J, and the extra mean power in W. RAPL counts the whole machine: anything else
  that runs lands in it, so read it over several runs. They add about 4 minutes per run.

`tests/loc.sh` counts what git tracks (and untracked files it doesn't ignore), without blank and comment-only lines,
Blood's package cache `.blood/`, `build/`, `research_notes/`, `reports/`, `node_modules/`, `vendor/`, `third_party/`,
directories holding a `VENDORED` file and whatever `-x GLOB` names. A port that copies a third-party package into its
tree needs one of the last two to be counted fairly.
