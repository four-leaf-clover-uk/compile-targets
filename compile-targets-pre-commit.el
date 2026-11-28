;;; compile-targets-pre-commit.el --- pre-commit targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 fourleafclover

;; Author: fourleafclover
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for pre-commit.
;;
;; `pre-commit' has no subcommand that lists hooks, so the hook ids are
;; read from `.pre-commit-config.yaml': with `yaml.el' when it happens
;; to be installed, and with a line-based fallback otherwise, so the
;; package never depends on a YAML parser.
;;
;; Two aggregate targets are always offered -- `pre-commit run' for
;; staged files and `pre-commit run --all-files' -- plus one target per
;; hook id.  Unlike `nix' and `task', pre-commit only ever reads the
;; configuration in the current directory, which is why the target's
;; directory is the one holding the config file.
;;
;; P0: discovery is a stub.  See PROGRESS.md.

;;; Code:

(require 'compile-targets)

(defconst compile-targets-pre-commit--executable "pre-commit"
  "pre-commit executable used by the pre-commit provider.")

(defconst compile-targets-pre-commit--markers '(".pre-commit-config.yaml")
  "Configuration file names recognised by the pre-commit provider.")

(defun compile-targets-pre-commit--hooks (_directory)
  "Return the hook ids configured in DIRECTORY, in file order.
Uses `yaml.el' when available and a line-based scan otherwise.
P0: stub; lands in P2."
  nil)

(defun compile-targets-pre-commit--targets (_directory)
  "Return the pre-commit targets for DIRECTORY.
P0: stub; lands in P2."
  nil)

(compile-targets-register-provider
 'pre-commit
 :markers compile-targets-pre-commit--markers
 :documentation "pre-commit hooks (all files, staged files, one per hook)"
 :discover #'compile-targets-pre-commit--targets)

(provide 'compile-targets-pre-commit)
;;; compile-targets-pre-commit.el ends here
