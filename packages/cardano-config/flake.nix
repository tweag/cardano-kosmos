{
  nixConfig = {
    extra-substituters = [
      "https://cache.iog.io"
    ];
    extra-trusted-public-keys = [
      "cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA="
    ];
    allow-import-from-derivation = true;
  };

  inputs = {
    haskellNix = {
      url = "github:ican-group/haskell.nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.hackage.follows = "hackageNix";
    };
    hackageNix = {
      url = "github:ican-group/hackage.nix";
      flake = false;
    };
    nixpkgs.follows = "haskellNix/nixpkgs-unstable";
    iohkNix.url = "github:input-output-hk/iohk-nix";
    flake-parts.url = "github:hercules-ci/flake-parts";
    CHaP = {
      url = "github:intersectmbo/cardano-haskell-packages?ref=index-only";
      flake = false;
    };
  };

  outputs =
    inputs:
    let
      inherit ((import ./flake/lib.nix { inherit inputs; }).flake.lib) recursiveImports;
    in
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = recursiveImports [ ./perSystem ];
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      perSystem = { system, ... }: {
        _module.args.pkgs = import inputs.nixpkgs {
          inherit system;
          config = inputs.haskellNix.config // {
            allowUnfreePredicate =
              pkg:
              builtins.elem (inputs.nixpkgs.lib.getName pkg) [
                # Pulled in by haskell-language-server in the dev shell.
                # 0.4.0.0 declares `license: OtherLicense` (the LICENSE is
                # BSD-style plus a public-domain dedication; 0.4.0.1 declares
                # BSD-3-Clause).
                "dependent-map-lib-dependent-map"
              ];
          };
          overlays = [
            # Crypto needs to come before haskell.nix.
            inputs.iohkNix.overlays.crypto
            inputs.haskellNix.overlay
            inputs.iohkNix.overlays.haskell-nix-extra
            inputs.iohkNix.overlays.haskell-nix-crypto
          ];
        };
      };
    };
}
