;;; compile-targets-nix.el --- Nix flake targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 fourleafclover

;; Author: fourleafclover
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for Nix flakes.
;;
;; Targets are derived from a single `nix flake show --json' call per
;; flake: packages become `nix build .#<name>', apps become `nix run
;; .#<name>', devShells become `nix develop .#<name> --command true',
;; checks become `nix build .#checks.<system>.<name>',
;; `nixosConfigurations.<name>' becomes a build of
;; `.config.system.build.toplevel' and `homeConfigurations.<name>' a
;; build of `.activationPackage'.  Every flake also gets `nix flake
;; check'.
;;
;; `nix develop' spawns an interactive shell, which a compilation
;; buffer cannot provide, hence the `--command true' validation form.
;;
;; P0: discovery is a stub.  See PROGRESS.md.

;;; Code:

(require 'compile-targets)

(defconst compile-targets-nix--executable "nix"
  "Nix executable used by the nix provider.")

(defun compile-targets-nix--targets (_directory)
  "Return the Nix targets for DIRECTORY.
DIRECTORY is the directory holding the `flake.nix' marker.
P0: stub; the `nix flake show --json' parsing lands in P2."
  nil)

(compile-targets-register-provider
 'nix
 :markers '("flake.nix")
 :documentation "Nix flake outputs (packages, apps, devShells, checks, configurations)"
 :discover #'compile-targets-nix--targets)

(provide 'compile-targets-nix)
;;; compile-targets-nix.el ends here
