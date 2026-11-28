{
  description = "Discover and run compile targets in a directory or project";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ nixpkgs, flake-parts, ... }:
    let
      inherit (nixpkgs) lib;

      # The whole checkout; `trivialBuild' only byte-compiles and installs
      # the `*.el' files in the root, which is the MELPA layout this
      # package keeps so it can be lifted into its own repository.
      src = ./.;

      # Expressed as a function of an Emacs package set so the flake's own
      # outputs and the overlay build the exact same derivation.
      mkCompileTargets =
        epkgs:
        epkgs.trivialBuild {
          pname = "compile-targets";
          version = "0.1.0";
          inherit src;
          packageRequires = [
            epkgs.dash
            epkgs.s
          ];
          meta = {
            description = "Discover and run compile targets in a directory or project";
            homepage = "https://github.com/four-leaf-clover-uk/compile-targets";
            license = lib.licenses.mit;
          };
        };

      packageFiles = [
        "compile-targets.el"
        "compile-targets-nix.el"
        "compile-targets-pre-commit.el"
        "compile-targets-go-task.el"
      ];
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      imports = [ inputs.git-hooks.flakeModule ];

      # `emacsPackages.overrideScope' is how a package joins the package
      # set without replacing `emacs' itself, which would break
      # `emacsPackagesFor' and everything nixpkgs derives from it.
      flake.overlays.default = _final: prev: {
        emacsPackages = prev.emacsPackages.overrideScope (
          eself: _: {
            compile-targets = mkCompileTargets eself;
          }
        );
      };

      perSystem =
        { system, config, ... }:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          # One Emacs carrying the package's runtime dependencies and the
          # linting tooling, so checks, hooks and `task' all agree.
          emacs = pkgs.emacsPackages.withPackages (
            epkgs: with epkgs; [
              dash
              package-lint
              s
            ]
          );

          package = mkCompileTargets pkgs.emacsPackages;
        in
        {
          packages.default = package;
          packages.compile-targets = package;

          formatter = pkgs.nixfmt;

          checks = {
            tests = pkgs.runCommand "compile-targets-tests" { nativeBuildInputs = [ emacs ]; } ''
              cp -r ${src} source
              chmod -R u+w source
              cd source
              emacs -Q --batch -L . -L test \
                --eval '(setq native-comp-jit-compilation nil)' \
                -l ert -l test/compile-targets-test.el \
                -f ert-run-tests-batch-and-exit
              touch $out
            '';

            # package-lint understands one package per file, so only the
            # main file is linted; the providers are covered by the
            # byte-compile check.
            package-lint = pkgs.runCommand "compile-targets-package-lint" { nativeBuildInputs = [ emacs ]; } ''
              cd ${src}
              emacs -Q --batch -L . \
                -l package-lint -f package-lint-batch-and-exit \
                compile-targets.el
              touch $out
            '';

            byte-compile = pkgs.runCommand "compile-targets-byte-compile" { nativeBuildInputs = [ emacs ]; } ''
              cp -r ${src} source
              chmod -R u+w source
              cd source
              emacs -Q --batch -L . \
                --eval '(setq byte-compile-error-on-warn t)' \
                -f batch-byte-compile ${lib.escapeShellArgs packageFiles}
              touch $out
            '';
          };

          devShells.default = pkgs.mkShell {
            packages = [
              emacs
              pkgs.go-task
              pkgs.nixfmt
              pkgs.prek
            ];
            shellHook = config.pre-commit.installationScript;
          };

          pre-commit.settings = {
            package = pkgs.prek;
            hooks = {
              # Nix
              nixfmt.enable = true;
              statix.enable = true;
              deadnix.enable = true;

              # Emacs Lisp
              package-lint = {
                enable = true;
                name = "package-lint";
                description = "Check package headers and API usage";
                entry = "${emacs}/bin/emacs -Q --batch -L . -l package-lint -f package-lint-batch-and-exit";
                files = "^compile-targets\\.el$";
                language = "system";
                pass_filenames = true;
              };
              ert = {
                enable = true;
                name = "ert";
                description = "Run the ERT test suite";
                entry = "${emacs}/bin/emacs -Q --batch -L . -L test -l ert -l test/compile-targets-test.el -f ert-run-tests-batch-and-exit";
                files = "\\.el$";
                language = "system";
                pass_filenames = false;
              };

              # Hygiene
              trim-trailing-whitespace.enable = true;
              end-of-file-fixer.enable = true;
              check-merge-conflicts.enable = true;
              check-added-large-files.enable = true;
              check-case-conflicts.enable = true;
              check-executables-have-shebangs.enable = true;
              check-shebang-scripts-are-executable.enable = true;
              fix-byte-order-marker.enable = true;
              typos.enable = true;
              no-commit-to-branch.enable = true;
              mixed-line-endings = {
                enable = true;
                args = [ "--fix=lf" ];
              };
            };
          };
        };
    };
}
