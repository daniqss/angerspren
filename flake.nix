{
  description = "angerspren, a desktop shell for Hyprland written in Blood";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    microvm,
  }: let
    eachSystem = f:
      nixpkgs.lib.genAttrs ["x86_64-linux"]
      (system:
        f {
          inherit self;
          pkgs = import nixpkgs {inherit system;};
        });
  in {
    packages = eachSystem (import ./nix/packages.nix);
    devShells = eachSystem (import ./nix/devshell.nix);
    checks = eachSystem (import ./nix/checks.nix);
    homeManagerModules.default = import ./nix/hm-module.nix self;

    # the machine every end to end test runs in
    nixosConfigurations.vm = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit self;};
      modules = [microvm.nixosModules.microvm ./nix/vm.nix];
    };
  };
}
