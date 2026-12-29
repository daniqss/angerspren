{
  self,
  pkgs,
  ...
}: rec {
  blood = pkgs.callPackage ./blood.nix {};
  angerspren = pkgs.callPackage ./angerspren.nix {inherit blood;};
  default = angerspren;

  vm-run = pkgs.writeShellApplication {
    name = "vm-run";
    runtimeInputs = [self.nixosConfigurations.vm.config.microvm.declaredRunner];
    text = builtins.readFile ./vm-run.sh;
  };
}
