{
  description = "Sync Templates Cleanly";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    template-nix = {
      url = "github:Malix-Labs/Template-Nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };
  };

  nixConfig = {
    extra-experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operators"
    ];
    lint-url-literals = "warn";
    log-lines = 50;
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.template-nix.flakeModules.default
        inputs.template-nix.flakeModules.github-actions
        inputs.template-nix.flakeModules.nushell
      ];

      perSystem =
        {
          config,
          pkgs,
          ...
        }:
        let
          inherit (pkgs) lib;

          remplate = pkgs.writers.writeNuBin "remplate" {
            makeWrapperArgs = [
              "--prefix"
              "PATH"
              ":"
              (lib.makeBinPath [
                pkgs.coreutils
                pkgs.git
              ])
            ];
          } (lib.readFile ./scripts/main.nu);
        in
        {
          templateNix.zizmor.policies."Malix-Labs/*" = "ref-pin";

          packages = {
            inherit remplate;
            default = remplate;
          };

          checks.unit-tests =
            pkgs.runCommand "remplate-unit-tests"
              {
                nativeBuildInputs = [
                  pkgs.coreutils
                  pkgs.git
                  pkgs.nushell
                ];
              }
              ''
                cd ${./.}
                HOME=$TMPDIR nu tests/main.nu
                touch $out
              '';

          devShells.default = pkgs.mkShell {
            inputsFrom = [ config.pre-commit.devShell ];
            packages = with pkgs; [
              gh
              git
              nushell
            ];
          };
        };
    };
}
