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

      # Single source of truth for the version: the package header, so the
      # derivation cannot drift from the `Version:' line `package-lint'
      # checks and MELPA reads.
      version =
        let
          header = lib.splitString "\n" (builtins.readFile ./compile-targets.el);
          line = lib.findFirst (lib.hasPrefix ";; Version: ") null header;
        in
        if line == null then
          throw "compile-targets.el has no `;; Version:' header"
        else
          lib.removePrefix ";; Version: " line;

      # The whole checkout.  `melpaBuild' byte-compiles and installs the
      # `*.el' files at the root, which is where MELPA expects them, and
      # the check below picks the ERT suite up from `test/'.
      src = ./.;

      # Expressed as a function of an Emacs package set so the flake's own
      # outputs and the overlay build the exact same derivation.
      #
      # `melpaBuild' (rather than `trivialBuild') is required so that
      # `package-build' generates `compile-targets-autoloads.el': without it
      # the `;;;###autoload' cookies in `compile-targets.el' are inert in a
      # Nix install, since nothing ever evaluates the forms they mark.
      # `emacsWithPackages'-style wrappers (including `nix-wrapper-modules')
      # load `*-autoloads.el' automatically, so this is enough on its own;
      # no explicit `:files' recipe is needed because the default MELPA file
      # spec already matches the package's flat `*.el' layout.
      mkCompileTargets =
        epkgs:
        epkgs.melpaBuild {
          pname = "compile-targets";
          inherit version src;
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
        "compile-targets-make.el"
        "compile-targets-list.el"
        "compile-targets-embark.el"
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

          # The Emacs that `Package-Requires' declares support for, rather
          # than whatever nixpkgs currently defaults to: when the default
          # moves on, these checks should still build and lint against the
          # version the package claims to support.
          emacsPackages = pkgs.emacsPackagesFor pkgs.emacs31;

          # One Emacs carrying the package's runtime dependencies and the
          # linting tooling, so checks, hooks and `task' all agree.
          # `embark' is not a package dependency: it is here so that the
          # optional integration in `compile-targets-embark.el' is
          # byte-compiled and its tests run instead of skipped.
          emacs = emacsPackages.withPackages (
            epkgs: with epkgs; [
              dash
              embark
              package-lint
              s
            ]
          );

          package = mkCompileTargets emacsPackages;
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
                entry = "${emacs}/bin/emacs -Q --batch -L . -L test --eval '(setq load-prefer-newer t)' -l ert -l test/compile-targets-test.el -f ert-run-tests-batch-and-exit";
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
