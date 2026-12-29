# Status

Every feature of mandra is implemented. `nix flake check` runs the unit, property and model tests and eight live
suites in a microVM with Hyprland. What is different from mandra on purpose, and what is known to be missing:

- Virtual microphones are listed as inputs; mandra hides them.
- Tray submenus unfold in place; in mandra they do nothing.
- Missing notification icons show nothing instead of a checkerboard.
- The clock wakes the shell once a minute, and cava only runs while its bars are visible.
- There's no text cursor blinking, no undo in search fields, no flicking lists by dragging, and no bidirectional text.
- `ctrl` and `alt` shortcuts go by the letter typed, so they need a latin keyboard layout. Menu pages by number go by key.
- SVG icons that contain `<text>` or `<pattern>` lose those parts.
- Large pictures of the clipboard and album covers are decoded in the event loop, which stalls it for as long as that takes.
  The wallpaper is decoded in a child process (`wallpaper_painter.blood`), which could do these too.
- Never tried: real bluetooth, wifi and battery hardware, Spotify itself (a fake player with its name is), touchscreens,
  and compositors other than Hyprland.
