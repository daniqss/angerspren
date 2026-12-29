# angerspren

A desktop shell for [Hyprland](https://hyprland.org) written in [Blood](https://blood-lang.org): bar, launcher,
clipboard, emoji picker, mixer, bluetooth, power menu, OSD, notifications, tray and wallpaper. It is a rewrite of
[mandra](https://github.com/daniqss/mandra), which runs on Quickshell, and talks Wayland, D-Bus, PipeWire and
Hyprland IPC itself, drawing in software.

```sh
nix run .                                # run it (stop mandra first)
angerspren ipc call menu runWith toggle launcher
angerspren ipc call bar run toggle
```

With home-manager:

```nix
{
  imports = [ inputs.angerspren.homeManagerModules.default ];
  programs.angerspren = {
    enable = true;
    settings.wallpaper = ./wallpaper.png;
  };
}
```

It reads `~/.config/angerspren/settings.json`, or mandra's `~/.config/mandra/settings.json` when there is none, and
registers the same global shortcuts (`quickshell:menu-toggle-<page>`, `quickshell:bar-toggle`), so an existing setup keeps
working. For the same reason both can't run at once.

## Development

`AGENTS.md` has the rules and a Blood cheat sheet, `docs/ARCHITECTURE.md` the design.

```sh
nix develop
blood test                               # unit, property and model tests
blood build shell.main -o build/angerspren
vm-run -o out script.sh build/angerspren # run a script in a microVM with a real Hyprland
nix flake check -L                       # everything CI runs
```

The end to end tests boot a [microVM](https://github.com/microvm-nix/microvm.nix) with Hyprland on a virtual display, real
input devices through uinput, and fake sound cards, batteries and bluetooth. They need `/dev/kvm` and no GPU, and never touch
the session they're started from.

Blood is pre-alpha, and its `requires`/`ensures` are runtime checks. What is exhaustively checked here are finite models
(`verify`) of the menu, the slides and morphs, the buffer pool, the mixer and the battery warnings; codecs have round-trip and
random-input property tests.
