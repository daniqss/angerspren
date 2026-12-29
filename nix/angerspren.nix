{
  lib,
  llvmPackages_latest,
  stdenvNoCC,
  makeWrapper,
  gitMinimal,
  cacert,
  symlinkJoin,
  blood,
  # linked
  fontconfig,
  freetype,
  harfbuzz,
  libxkbcommon,
  # fonts the shell draws with. icons come from the session's icon theme
  material-symbols,
  unicode-emoji,
  # only for the tests, which draw with real fonts
  makeFontsConf,
  nerd-fonts,
  noto-fonts-cjk-sans,
  noto-fonts-color-emoji,
  # programs the shell runs
  bottom,
  cava,
  cliphist,
  curlMinimal,
  iproute2,
  networkmanager,
  wl-clipboard,
}: let
  inherit (llvmPackages_latest) stdenv clang bintools;
  root = ../.;
  src = lib.fileset.toSource {
    inherit root;
    fileset = lib.fileset.unions [../pkg ../workspace.blood ../package.lock];
  };

  # blood's own packages, exactly as package.lock pins them, so the build itself runs offline
  packages = stdenvNoCC.mkDerivation {
    name = "angerspren-blood-packages";
    src = lib.fileset.toSource {
      inherit root;
      fileset = lib.fileset.unions [(lib.fileset.fileFilter (f: f.name == "package.blood") ../pkg) ../workspace.blood ../package.lock];
    };
    nativeBuildInputs = [blood gitMinimal cacert];
    dontConfigure = true;
    buildPhase = ''
      export HOME=$TMPDIR BLOOD_PKG_CACHE=$out
      mkdir -p $out
      blood pkg fetch < /dev/null
      rm -rf $out/git
    '';
    dontInstall = true;
    dontFixup = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "sha256-ZKdSzNTyDXq5o+F415um0PnLu/yWX4ji3DWEULmb4BE=";
  };

  common = {
    inherit src;
    nativeBuildInputs = [blood bintools makeWrapper];
    buildInputs = [fontconfig freetype harfbuzz libxkbcommon];
    env = {
      BLOOD_CC = "${clang}/bin/clang";
      BLOOD_OFFLINE = "1";
      NIX_CFLAGS_COMPILE = "-isystem ${freetype.dev}/include/freetype2 -isystem ${harfbuzz.dev}/include/harfbuzz";
    };
    # blood builds the C of test binaries at -O0, where fortify is an error
    hardeningDisable = ["fortify"];
    # blood only trusts a package cache of its own user
    configurePhase = ''
      export HOME=$TMPDIR BLOOD_PKG_CACHE=$TMPDIR/packages
      cp -r --no-preserve=ownership ${packages} $BLOOD_PKG_CACHE
      chmod -R u+w $BLOOD_PKG_CACHE
    '';
  };

  runtimePrograms = [bottom cava cliphist curlMinimal iproute2 networkmanager wl-clipboard];
in
  stdenv.mkDerivation (common
    // {
      pname = "angerspren";
      version = "0.1.0";

      buildPhase = ''
        runHook preBuild
        blood --frozen build shell.main -o angerspren < /dev/null
        runHook postBuild
      '';

      installPhase = ''
        runHook preInstall
        install -Dm755 angerspren $out/bin/angerspren
        mkdir -p $out/share
        ln -s ${material-symbols}/share/fonts $out/share/fonts
        wrapProgram $out/bin/angerspren \
          --set-default QS_EMOJI_DATA ${unicode-emoji}/share/unicode/emoji/emoji-test.txt \
          --suffix XDG_DATA_DIRS : ${material-symbols}/share \
          --suffix PATH : ${lib.makeBinPath runtimePrograms}
        runHook postInstall
      '';

      passthru = {
        inherit packages;
        # the programs that try each protocol for real, used by the live checks
        probes = stdenv.mkDerivation (common
          // {
            name = "angerspren-probes";
            buildPhase = ''
              for p in wayland pipewire services; do blood --frozen build $p.probe.main -o $p.probe < /dev/null; done
            '';
            installPhase = ''
              for p in wayland pipewire services; do install -Dm755 $p.probe $out/$p; done
            '';
          });
        # blood check, lint and every unit, property and model test
        tests = stdenv.mkDerivation (common
          // {
            name = "angerspren-tests";
            env =
              common.env
              // {
                FONTCONFIG_FILE = makeFontsConf {fontDirectories = [material-symbols nerd-fonts.caskaydia-cove noto-fonts-cjk-sans noto-fonts-color-emoji];};
              };
            buildPhase = ''
              blood --frozen check < /dev/null
              blood --frozen lint < /dev/null
              blood --frozen test < /dev/null
              touch $out
            '';
            dontInstall = true;
          });
      };

      meta = {
        description = "A desktop shell for Hyprland, written in Blood";
        platforms = ["x86_64-linux"];
        mainProgram = "angerspren";
      };
    })
