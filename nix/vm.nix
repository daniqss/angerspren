# The test machine: a microVM with a virtual KMS device, real Hyprland on it, PipeWire with fake devices
# and uinput, so shells can be exercised end to end without a GPU and without touching the host session.
#
# It mounts /job from the host (see vm-run.sh), runs /job/cmd as `tester` inside the session, writes
# /job/status and powers off.
{
  self,
  pkgs,
  modulesPath,
  ...
}: let
  session = pkgs.writeShellApplication {
    name = "vm-session";
    bashOptions = [];
    text = builtins.readFile ./vm-session.sh;
  };
  # vm-in: drives the machine's own input devices
  input = pkgs.writeShellApplication {
    name = "vm-in";
    text = builtins.readFile ./vm-in.sh;
  };
in {
  microvm = {
    hypervisor = "qemu";
    vcpu = 4;
    mem = 3000;
    interfaces = [];
    shares = [
      {
        proto = "9p";
        tag = "ro-store";
        source = "/nix/store";
        mountPoint = "/nix/.ro-store";
      }
      {
        proto = "9p";
        tag = "job";
        source = "job";
        mountPoint = "/job";
        # files belong to whoever runs the vm, and builds run as an unprivileged user
        securityModel = "none";
      }
    ];
  };

  networking = {
    hostName = "angerspren-vm";
    firewall.enable = false;
    useDHCP = false;
  };
  systemd.network.wait-online.enable = false;
  console.enable = false;
  system.stateVersion = "26.11";
  documentation.enable = false;
  boot = {
    kernelModules = ["vkms" "uinput" "snd-dummy"];
    # one fake sound card with a mixer, for the volume path real cards take
    extraModprobeConfig = "options snd-dummy index=0 id=Dummy pcm_devs=1";
    consoleLogLevel = 3;
  };

  users.users.tester = {
    isNormalUser = true;
    uid = 1000;
    extraGroups = ["video" "render" "input" "audio" "seat"];
  };
  services.udev.extraRules = ''KERNEL=="uinput", MODE="0660", GROUP="input"'';
  services.seatd.enable = true;
  security.rtkit.enable = false;
  hardware.graphics.enable = true;
  programs.hyprland.enable = true;
  xdg.portal.enable = pkgs.lib.mkForce false;
  services.dbus.enable = true;
  # tests own mocks of these names on the system bus (python-dbusmock)
  services.dbus.packages = [
    (pkgs.writeTextDir "share/dbus-1/system.d/mocks.conf" ''
      <!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
      <busconfig><policy context="default">
        <allow own="*"/><allow send_type="method_call"/><allow send_destination="*"/><allow receive_sender="*"/>
      </policy></busconfig>
    '')
  ];

  fonts = {
    packages = with pkgs; [nerd-fonts.caskaydia-cove noto-fonts-cjk-sans noto-fonts-color-emoji material-symbols dejavu_fonts];
    fontconfig.enable = true;
  };

  environment.systemPackages = with pkgs; [
    session
    input
    alsa-utils
    cava
    cliphist
    dotool
    foot
    grim
    hicolor-icon-theme
    imagemagick
    jq
    libnotify
    papirus-icon-theme
    pipewire
    playerctl
    procps
    (python3.withPackages (p: [p.python-dbusmock p.dbus-python p.pygobject3 p.pillow]))
    strace
    wireplumber
    wl-clipboard
  ];

  systemd.services.job = {
    wantedBy = ["multi-user.target"];
    after = ["seatd.service" "dbus.service" "systemd-udev-settle.service"];
    wants = ["systemd-udev-settle.service"];
    path = ["/run/current-system/sw"];
    unitConfig = {
      SuccessAction = "reboot-force";
      FailureAction = "reboot-force";
    };
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "infinity";
      StandardOutput = "journal+console";
    };
    script = ''
      . /job/env
      # root setup a test asks for, such as system bus mocks
      [ ! -e /job/root ] || (cd /job && bash ./root > /job/out/root.log 2>&1) &
      install -d -m 700 -o tester -g users /run/user/1000
      # the share keeps host ownership, so tester works on a copy
      cp -r /job/in /home/tester/in && chown -R tester:users /home/tester/in
      install -d -o tester -g users /home/tester/out
      status=0
      timeout "''${VM_TIMEOUT:-300}" runuser -u tester -- env HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000 \
        VM_MODE="''${VM_MODE:-}" VM_SCALE="''${VM_SCALE:-}" bash -lc 'cd ~/in && dbus-run-session -- vm-session bash ./cmd' > /job/out/log 2>&1 || status=$?
      cp -r /home/tester/out/. /job/out/ || true
      echo $status > /job/status
      # leave at once: an orderly shutdown has nothing to save and sometimes panics
      sync
      echo 1 > /proc/sys/kernel/sysrq
      echo b > /proc/sysrq-trigger
    '';
  };
}
