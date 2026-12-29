# `nix flake check` runs all of these; only the live ones need /dev/kvm. `nix build .#checks.x86_64-linux.menu -o out`
# leaves the logs and screenshots of one in out/.
{
  self,
  pkgs,
  ...
}: let

  inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) angerspren vm-run;
  inherit (angerspren) probes;

  # runs `script` inside the microVM with `files` (name = path) beside it
  live = name: script: files:
    pkgs.runCommand "angerspren-live-${name}" {
      nativeBuildInputs = [vm-run];
      requiredSystemFeatures = ["kvm"];
    } ''
      vm-run -o $out -t 600 ${script} ${pkgs.linkFarm "files" files}/* || { echo "$out failed with $?"; exit 1; }
    '';

  shell = "${angerspren}/bin/angerspren";
  views = ../pkg/shell/testdata;
  services = ../pkg/services/testdata;
in {
  inherit (angerspren) tests;

  # the protocols against the real thing
  wayland = live "wayland" ../pkg/wayland/live_test.sh {probe = "${probes}/wayland";};
  pipewire = live "pipewire" ../pkg/pipewire/live.sh {probe = "${probes}/pipewire";};
  services = live "services" "${services}/live.sh" {
    probe = "${probes}/services";
    "live.py" = "${services}/live.py";
    "fake_tray.py" = "${services}/fake_tray.py";
    "fake_player.py" = "${services}/fake_player.py";
  };

  # the shell as it is installed, with real input
  bar = live "bar" "${views}/bar.sh" {
    angerspren = shell;
    wprobe = "${probes}/wayland";
    "bar_mocks.py" = "${views}/bar_mocks.py";
    "bar_tray.py" = "${views}/bar_tray.py";
  };
  menu = live "menu" "${views}/menu.sh" {angerspren = shell;};
  osd = live "osd" "${views}/osd.sh" {
    angerspren = shell;
    "fake_player.py" = "${services}/fake_player.py";
  };
  pages = live "pages" "${views}/pages.sh" {
    angerspren = shell;
    "fake_system.py" = "${views}/fake_system.py";
  };
  wallpaper = live "wallpaper" "${views}/wallpaper.sh" {angerspren = shell;};
}
