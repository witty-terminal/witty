{
  lib,
  clangStdenv,
  pkg-config,
  vlang,
  gnumake,
  gettext,
  ncurses,
  fontconfig,
  freetype,
  glib,
  harfbuzz,
  libGL,
  libpng,
  libx11,
  libxcursor,
  libxi,
  libxkbcommon,
  libxrandr,
  oniguruma,
  wayland,
  wayland-protocols,
  zlib,
  versionCheckHook,
  src ? ../.,
  vlangUi,
  uiRev ? "ff934e46656379ee41b37729865597fbbf00c8fe",
}:

let
  version = lib.strings.trim (builtins.readFile "${src}/VERSION");
in
# Build with Clang because GCC -flto drops file-scope .incbin rodata symbols
# in font/embedded_rodata.h (tracked in witty-terminal/witty#140).
clangStdenv.mkDerivation (finalAttrs: {
  pname = "witty";
  inherit version src;

  strictDeps = true;

  nativeBuildInputs = [
    gettext
    gnumake
    ncurses
    pkg-config
    vlang
    wayland-protocols
  ];

  buildInputs = [
    fontconfig
    freetype
    glib
    harfbuzz
    libGL
    libpng
    libx11
    libxcursor
    libxi
    libxkbcommon
    libxrandr
    oniguruma
    wayland
    zlib
  ];

  preBuild = ''
    export HOME="$(mktemp -d)"

    # Stage pinned vlang/ui checkout with its marker file so
    # .github/scripts/install_ui.vsh skips git/network access.
    mkdir -p .witty-build/ui-modules
    cp -r ${vlangUi} .witty-build/ui-modules/ui
    chmod -R u+w .witty-build/ui-modules/ui
    printf '%s\n' '${uiRev}' > .witty-build/ui-modules/ui/.witty-ui
  '';

  buildPhase = ''
    runHook preBuild

    # Use the unwrapped compiler path so @vlib resolves to ${vlang}/lib/vlib
    # instead of failing through nixpkgs' makeWrapper script at bin/v.
    export VEXE="${vlang}/lib/v"
    export VFLAGS='-cc clang'
    export CC=clang
    export CXX=clang++
    export WITTY_BACKEND=c
    # Prevent downloads of prebuilt glslang/spirv-cross/harfbuzz archives.
    export WITTY_SHADERS_SOURCE=1
    export WITTY_HARFBUZZ_SOURCE=1

    # --system uses pkg-config for freetype, harfbuzz, fontconfig, libpng,
    # zlib, libxml2, and oniguruma instead of curling source archives.
    "$VEXE" -b c -path "$PWD/modules|${vlang}/lib/vlib|@vmodules" run tools/build install \
      --system \
      -Dwayland=true \
      -Dcc=clang \
      -Dversion-string="${finalAttrs.version}" \
      -Doptimize=ReleaseFast \
      -Dstrip=true \
      -Demit-docs=false \
      --prefix "$out"

    runHook postBuild
  '';

  # tools/build install writes directly to $out.
  dontInstall = true;

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  versionCheckProgramArg = "--version";

  meta = {
    description = "Fast, feature-rich, cross-platform terminal emulator written in V";
    homepage = "https://witty-terminal.github.io/";
    changelog = "https://github.com/witty-terminal/witty/releases/tag/${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "witty";
    platforms = lib.platforms.linux;
  };
})
