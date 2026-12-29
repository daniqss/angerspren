# The Blood toolchain, from the official release archive.
#
# `blood` finds its precompiled `std-store` next to the executable and calls
# clang (`$BLOOD_CC`) to link, so both are wired up here.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
}: let
  version = "0.0.25";
  hosts = {
    x86_64-linux = {
      name = "linux-x86_64";
      hash = "sha256-DF6Qh37aKhdFANvgLzezWwxedxp+YJGbPrQstRf9foQ=";
    };
  };
  host = hosts.${stdenv.hostPlatform.system} or (throw "blood: no release for ${stdenv.hostPlatform.system}");
in
  stdenv.mkDerivation {
    pname = "blood";
    inherit version;

    src = fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-${host.name}.tar.gz";
      inherit (host) hash;
    };

    sourceRoot = ".";
    nativeBuildInputs = [autoPatchelfHook makeWrapper];
    buildInputs = [stdenv.cc.cc.lib];

    dontConfigure = true;
    dontBuild = true;
    dontStrip = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/libexec/blood $out/bin
      cp -r blood blood-dev std-store $out/libexec/blood/
      ln -s $out/libexec/blood/blood $out/bin/blood
      runHook postInstall
    '';

    meta = {
      description = "The Blood programming language";
      homepage = "https://blood-lang.org";
      license = lib.licenses.mit;
      platforms = builtins.attrNames hosts;
      mainProgram = "blood";
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  }
