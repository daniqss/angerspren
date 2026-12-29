{
  self,
  pkgs,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) system;
  llvm = pkgs.llvmPackages_latest;
in {
  default = pkgs.mkShell.override {inherit (llvm) stdenv;} {
    packages = [
      self.packages.${system}.blood
      llvm.bintools
      pkgs.pkg-config
      self.packages.${system}.vm-run
      pkgs.python3
      # tests/bench-host.sh
      pkgs.jq
      pkgs.libnotify
    ];
    buildInputs = [pkgs.freetype pkgs.harfbuzz pkgs.fontconfig pkgs.libxkbcommon];
    BLOOD_CC = "${llvm.clang}/bin/clang";
    # freetype and harfbuzz headers live one directory down
    NIX_CFLAGS_COMPILE = "-isystem ${pkgs.freetype.dev}/include/freetype2 -isystem ${pkgs.harfbuzz.dev}/include/harfbuzz";
    # `blood test` builds C at -O0, where fortify is an error
    hardeningDisable = ["fortify"];
  };
}
