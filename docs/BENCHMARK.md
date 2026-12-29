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
