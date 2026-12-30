{
  description = "Witty terminal emulator written in V";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Exact V 0.5.3 and vc commits from the upstream 0.0.14 release SBOM
    # (nixpkgs currently ships vlang 0.5.2, which cannot compile witty 0.0.14+).
    vlang-src = {
      url = "github:vlang/v/3b18e429c26c075f6fb6fdc8c316c656bb85dbfa";
      flake = false;
    };
    vc-src = {
      url = "github:vlang/vc/34ff2b419e67e69a01ccb4832aefad2c2d72e017";
      flake = false;
    };
    vlang-ui = {
      url = "github:vlang/ui/ff934e46656379ee41b37729865597fbbf00c8fe";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      vlang-src,
      vc-src,
      vlang-ui,
    }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      mkVlang =
        pkgs:
        let
          vcPinned = pkgs.stdenv.mkDerivation {
            pname = "v.c";
            version = "0.5.3-witty";
            src = vc-src;
            installPhase = ''
              mkdir -p $out
              cp v.c $out/
            '';
          };
        in
        pkgs.vlang.overrideAttrs (old: {
          version = "0.5.3-witty";
          src = vlang-src;
          env = (old.env or { }) // {
            VC = vcPinned;
          };
          # Skip vdoc/tools build whose markdown dependency rev tracks vlang 0.5.2.
          installPhase = ''
            runHook preInstall
            mkdir -p $out/{bin,lib,share}
            cp -r examples $out/share
            cp -r {cmd,vlib,thirdparty} $out/lib
            cp v v.mod $out/lib
            ln -s $out/lib/v $out/bin/v
            runHook postInstall
          '';
        });

      mkWitty =
        pkgs:
        pkgs.callPackage ./nix/package.nix {
          vlang = mkVlang pkgs;
          src = self;
          vlangUi = vlang-ui;
          uiRev = vlang-ui.rev;
        };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          witty = mkWitty pkgs;
        in
        {
          default = witty;
          inherit witty;
        }
      );

      apps = forAllSystems (
        system:
        let
          witty = self.packages.${system}.witty;
        in
        {
          default = {
            type = "app";
            program = "${witty}/bin/witty";
            meta.description = "Witty terminal emulator";
          };
        }
      );

      overlays.default = final: _prev: {
        witty = mkWitty final;
      };

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          witty = self.packages.${system}.witty;
          vlang = mkVlang pkgs;
        in
        {
          default = pkgs.mkShell.override { stdenv = pkgs.clangStdenv; } {
            inputsFrom = [ witty ];
            packages = [
              vlang
              pkgs.pkg-config
            ];
            shellHook = ''
              export VEXE="${vlang}/lib/v"
              export VFLAGS='-cc clang'
              export CC=clang
              export CXX=clang++
              export WITTY_BACKEND=c
              export WITTY_SHADERS_SOURCE=1
              export WITTY_HARFBUZZ_SOURCE=1
            '';
          };
        }
      );
    };
}
