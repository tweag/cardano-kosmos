{
  description = "Cardano Kosmos";

  nixConfig = {
    extra-substituters = ["https://cache.iog.io"];
    extra-trusted-public-keys = ["cache.iog.io:WRJe6Seo/cztEAe2f1vTQw26eX+7A37tnps9jdUsgJA="];
  };

  inputs = {
    # Custom user config (default: empty), eg:
    # { outputs = {...}: {
    #   # Customize listening port of node scripts:
    #   nixosModules.cardano-node.services.cardano-node.port = 3002;
    # };
    customConfig.url = "github:input-output-hk/empty-flake";

    ouroboros-consensus-src = {
      url = "github:input-output-hk/empty-flake";
      flake = false;
    };

    # cabal-buck2 is built from this source rather than from Hackage. The
    # package's data files are a copy of the haskell-buck2 rules, which are a
    # git submodule of the repository, so the submodules are fetched too.
    cabal-buck2-src = {
      url = "git+https://github.com/simonmar/cabal-buck2?ref=master&submodules=1";
      flake = false;
    };

    CHaP = {
      url = "github:intersectmbo/cardano-haskell-packages?ref=index-only";
      flake = false;
    };

    cardano-dev.url = "github:input-output-hk/cardano-dev";

    empty-flake.url = "github:input-output-hk/empty-flake";

    flake-compat = {
      url = "github:input-output-hk/flake-compat/fixes";
      flake = false;
    };

    hackageNix = {
      url = "github:input-output-hk/hackage.nix";
      flake = false;
    };

    haskellNix = {
      url = "github:input-output-hk/haskell.nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.hackage.follows = "hackageNix";
    };

    incl.url = "github:divnix/incl";

    iohkNix = {
      url = "github:input-output-hk/iohk-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixpkgs.follows = "haskellNix/nixpkgs-unstable";

    freshNixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    utils.url = "github:numtide/flake-utils";
  };

  outputs = {
    cardano-dev,
    CHaP,
    haskellNix,
    incl,
    iohkNix,
    nixpkgs,
    self,
    utils,
    freshNixpkgs,
    ...
  } @ input: let
    inherit (builtins) elem match;
    inherit (nixpkgs) lib;
    inherit (lib) collect getAttr genAttrs filterAttrs hasPrefix head isDerivation mapAttrs optionalAttrs optional optionals recursiveUpdate;
    inherit (utils.lib) eachSystem flattenTree;
    inherit (iohkNix.lib) prefixNamesWith;
    removeRecurse = lib.filterAttrsRecursive (n: _: n != "recurseForDerivations");

    macOS-security = pkgs:
    # Make `/usr/bin/security` available in `PATH`, which is needed for stack
    # on darwin which calls this binary to find certificates
      pkgs.writeScriptBin "security" ''exec /usr/bin/security "$@"'';

    windowsCompilerNixName = "ghc9122";

    supportedSystems = import ./nix/supported-systems.nix;
    defaultSystem = head supportedSystems;
    customConfig =
      recursiveUpdate
      (import ./nix/custom-config.nix customConfig)
      input.customConfig;

    overlays = [
      # Crypto needs to come before haskell.nix.
      # FIXME: _THIS_IS_BAD_
      iohkNix.overlays.crypto
      haskellNix.overlay
      iohkNix.overlays.haskell-nix-extra
      iohkNix.overlays.haskell-nix-crypto
      iohkNix.overlays.cardano-lib
      iohkNix.overlays.utils
      (final: prev: {
        inherit customConfig;
        gitrev = final.customConfig.gitrev or self.rev or "0000000000000000000000000000000000000000";
        commonLib =
          lib
          // iohkNix.lib
          // final.cardanoLib
          // import ./nix/svclib.nix {inherit (final) pkgs;};
      })
      (final: prev: {
        # For musl builds, make sure the static `liburing.a` file is not deleted in `postInstall`
        # ex: https://github.com/NixOS/nixpkgs/blob/f84a9816b2d5f7caade4b2fab16a66486abb7038/pkgs/by-name/li/liburing/package.nix#L43-L45
        liburing = prev.liburing.overrideAttrs (attrs:
          final.lib.optionalAttrs final.stdenv.hostPlatform.isMusl {
            postInstall = builtins.replaceStrings ["rm $out/lib/liburing*.a"] [""] attrs.postInstall;
          });
      })
      (import ./nix/pkgs.nix)
      self.overlay
    ];

    collectExes = project: let
      set-git-rev = import ./nix/set-git-rev.nix {inherit (project) pkgs;};
    in
      # Take all executables from the project local packages
      project.exes
      // (with project.hsPkgs;
        {
          # Add some executables from other relevant packages
          inherit (bech32.components.exes) bech32;
          inherit (dmq-node.components.exes) dmq-node;
          inherit (ouroboros-consensus.components.exes) db-analyser db-synthesizer db-truncater snapshot-converter;
          inherit (kes-agent.components.exes) kes-agent kes-agent-control;
          # Add cardano-node, cardano-cli and tx-generator with their git revision stamp.
          # Keep available an alternative without the git revision, like the other
          # passthru (profiled and asserted in nix/haskell.nix) that
          # have no git revision but for the same compilation alternative.
          cardano-node = let
            node = project.exes.cardano-node;
          in
            recursiveUpdate
            (set-git-rev node)
            {passthru = {noGitRev = node;};};
          cardano-cli = let
            cli = cardano-cli.components.exes.cardano-cli;
          in
            recursiveUpdate
            (set-git-rev cli)
            {passthru = {noGitRev = cli;};};
          cardano-submit-api = let
            submit-api = project.exes.cardano-submit-api;
          in
            recursiveUpdate
            (set-git-rev submit-api)
            {passthru = {noGitRev = submit-api;};};
        });

    mkCardanoNodePackages = project:
      (collectExes project)
      // {
        inherit (project.pkgs) cardanoLib;
      };

    mkFlakeAttrs = pkgs: freshPkgs: rec {
      system = pkgs.stdenv.hostPlatform.system;
      inherit (pkgs.haskell-nix) haskellLib;
      inherit (pkgs.commonLib) eachEnv environments;
      inherit (pkgs.stdenv) hostPlatform;
      project = pkgs.cardanoNodeProject;

      macOS-security =
        utils.writeScriptBin "security" ''exec /usr/bin/security "$@"'';

      # This is used by `nix develop .` to open a devShell
      devShells = let
        shell = import ./shell.nix {inherit pkgs customConfig;};
        grafanaPlugins =
          freshPkgs.linkFarm "grafana-plugins"
          (map (p: {
            name = p.pname;
            path = p;
          }) (with freshPkgs.grafanaPlugins; [prometheus loki frser-sqlite-datasource]));
        # Runs scripts/dude from the current checkout, so it always matches
        # the checked-out branch.
        dude = pkgs.writeShellScriptBin "dude" ''
          top=$(${pkgs.git}/bin/git rev-parse --show-toplevel) || exit 1
          exec "$top/scripts/dude" "$@"
        '';
        extendedShell = shell.dev.overrideAttrs (attrs: {
          GRAFANA_CORE_PLUGINS = grafanaPlugins;
          nativeBuildInputs = (attrs.nativeBuildInputs or []) ++ [
            pkgs.process-compose
            pkgs.curl
            pkgs.bash
            pkgs.git
            pkgs.which
            pkgs.xxd
            pkgs.jq
            pkgs.gnused
            pkgs.moreutils
            pkgs.python3
            pkgs.ripgrep
            dude
            freshPkgs.victoriametrics
            freshPkgs.victorialogs
            freshPkgs.vlagent
            freshPkgs.grafana
            freshPkgs.nickel
            freshPkgs.sqlite
            freshPkgs.envoy-bin
          ];
        });
        # The haskell-buck2 rules that scripts/prepare-buck2-env.sh checks out
        # need the buck2 release that BUCK2_RELEASE in buck2/version.bzl
        # names. An older buck2 fails while it loads the prelude. That
        # release can be newer than the one in nixpkgs, so the nixpkgs
        # package is overridden to download it instead. When the rules move
        # to another buck2 release, update the version and the hashes here.
        # `nix store prefetch-file <url>` prints the hash of a binary.
        buck2 = let
          version = "2026-12-01";
          hashes = {
            aarch64-unknown-linux-gnu = {
              buck2 = "sha256-Zaymrfrm1WZC6rWe7x9c1p8Ujo+L7y62AaCWNnR4Kh8=";
              rust-project = "sha256-5tFAHbDBNG3AKqxaRF/SkC29SDHkR969YDPpVjApDrA=";
              starlark_fmt = "sha256-bCKCCiMJHe4yQNr3aM4A2jSWMrne+qFdpov0vtRZvb8=";
            };
            x86_64-unknown-linux-gnu = {
              buck2 = "sha256-vugRe3kLa/OfbJSuLE46EQXblAwv1O3i6GJLNKyw2Og=";
              rust-project = "sha256-5UVQi7nYj2FLQHhEEumv+YQEhpcDvL69XK9/LyEm48E=";
              starlark_fmt = "sha256-wu88gItm2nK+hbhopos9J8/W0/1z330UEIIuPA32T7g=";
            };
            aarch64-apple-darwin = {
              buck2 = "sha256-S8XMu5u1NiORtQCXNeavsw9Zs7IkB92vWBm1ZtZ4+Tc=";
              rust-project = "sha256-TfEIqTpZUVmEaBxMW5H/D4ZozWenwqpmmSaHTzmogD8=";
              starlark_fmt = "sha256-bW4n3P2n/BaemOjiXEj1ZqHvJj6///V4OGMZkgf5QMM=";
            };
          };
          # buck2 publishes binaries for these platforms only.
          platform = {
            aarch64-linux = "aarch64-unknown-linux-gnu";
            x86_64-linux = "x86_64-unknown-linux-gnu";
            aarch64-darwin = "aarch64-apple-darwin";
          }.${system};
        in
          freshPkgs.buck2.overrideAttrs (old: {
            inherit version;
            srcs = map (binary:
              freshPkgs.fetchurl {
                url = "https://github.com/facebook/buck2/releases/download/${version}/${binary}-${platform}.zst";
                hash = hashes.${platform}.${binary};
              }) ["buck2" "rust-project" "starlark_fmt"];
          });
        with-buck2 = extendedShell.overrideAttrs (attrs: {
          nativeBuildInputs = (attrs.nativeBuildInputs or []) ++ [
            buck2
          ];

          shellHook = ''
            bash ${./scripts/prepare-buck2-env.sh} ${pkgs.zlib.static}
          '';
        });
        devOnlyTools = [
          "haskell-language-server-exe-haskell-language-server"
          "hlint-exe-hlint"
          "ghcid-exe-ghcid"
          "stylish-haskell"
          "alejandra"
          "actionlint"
          "shellcheck"
          "herald"
          "nix-prefetch-git"
          "git-subrepo"
          "ripgrep"
          "envoy-bin"
        ];
        ci = with-buck2.overrideAttrs (attrs: {
          nativeBuildInputs =
            lib.filter (d: !(lib.elem (lib.getName d) devOnlyTools))
            attrs.nativeBuildInputs;
        });
      in
        {
          default = extendedShell;
          inherit with-buck2;
          inherit ci;
          # For CI jobs that run a testnet with binaries another job built
          # (CARDANO_BINARIES_DIR): the same tools, so that the Nix store cache
          # of `ci` has them all, but without preparing a Buck2 build.
          ci-testnet = ci.overrideAttrs (_: {shellHook = "";});
          profiled = project.profiled.shell;
        };

      projectExes = collectExes project;

      exes =
        projectExes
        // {
          inherit (pkgs) checkCabalProject;
        }
        // flattenTree (pkgs.scripts
          // {
            # `tests` are the test suites which have been built.
            inherit (project) tests;
            # `benchmarks` (only built, not run).
            inherit (project) benchmarks;
          });

      packages = exes;
    };

    flake = eachSystem supportedSystems (
      system: let
        inherit (haskellNix) config;
        pkgs = import nixpkgs {
          inherit config system overlays;
        };
        freshPkgs = import freshNixpkgs {
          inherit config system overlays;
        };
        inherit (mkFlakeAttrs pkgs freshPkgs) environments packages project devShells;
      in {
        inherit environments project devShells;
      }
    );
  in
    flake 
    // {
      # Allows precise paths (avoid fallbacks) with nix build/eval:
      outputs = self;

      overlay = final: prev: {
        cardanoNodeProject =
          (import ./nix/haskell.nix {
            inherit (final) haskell-nix;
            inherit CHaP incl windowsCompilerNixName;
            ouroboros-consensus-src = input.ouroboros-consensus-src;
            cabal-buck2-src = input.cabal-buck2-src;
            macOS-security = macOS-security (final.pkgs);
            # buildPlatform, not hostPlatform: herald is a developer tool that
            # runs on the machine, so cross shells (e.g. windows) must not try
            # to resolve it for a system cardano-dev does not build for.
            herald = cardano-dev.packages.${final.stdenv.buildPlatform.system}.herald;
          })
          .appendModule [
            customConfig.haskellNix
          ];
        cardanoNodePackages = mkCardanoNodePackages final.cardanoNodeProject;
        inherit
          (final.cardanoNodePackages)
          cardano-cli
          cardano-node
          cardano-tracer
          ;
      };
    };
}
