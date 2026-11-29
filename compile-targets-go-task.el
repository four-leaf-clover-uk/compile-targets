;;; compile-targets-go-task.el --- go-task targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 fourleafclover

;; Author: fourleafclover
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for the go-task runner (https://taskfile.dev).
;;
;; Tasks are read with `task --list --json', falling back to parsing
;; the human-readable `task --list' output when the installed go-task
;; version predates the JSON flag.  Namespaced tasks (`ns:sub') appear
;; as their own targets; aliases and descriptions become annotations.
;;
;; `task' searches parent directories for a Taskfile, but the target is
;; still pinned to the directory the marker was found in.  Discovery
;; uses the nearest Taskfile only, so a subproject's tasks do not get
;; mixed with those of the project above it.
;;
;; A `Taskfile.dist.*' is a committed default a user may override with
;; a local Taskfile, so the `.dist' spellings are markers too: a
;; repository whose only task file is the default must still be
;; discovered.
;;
;; P0: discovery is a stub.  See PROGRESS.md.

;;; Code:

(require 'compile-targets)

(defconst compile-targets-go-task--executable "task"
  "go-task executable used by the go-task provider.")

(defconst compile-targets-go-task--markers
  '("Taskfile.yml" "taskfile.yml" "Taskfile.yaml" "taskfile.yaml"
    "Taskfile.dist.yml" "taskfile.dist.yml"
    "Taskfile.dist.yaml" "taskfile.dist.yaml")
  "Configuration file names recognised by the go-task provider.
Listed in go-task's own precedence order, so a local file comes before
the `.dist' default it overrides.")

(defun compile-targets-go-task--tasks (_directory)
  "Return the task names and descriptions configured in DIRECTORY.
Prefers `task --list --json'; falls back to `task --list' text.
P0: stub; lands in P2."
  nil)

(defun compile-targets-go-task--targets (_directory)
  "Return the go-task targets for DIRECTORY.
P0: stub; lands in P2."
  nil)

(compile-targets-register-provider
 'go-task
 :markers compile-targets-go-task--markers
 :documentation "go-task tasks from a Taskfile"
 :discover #'compile-targets-go-task--targets)

(provide 'compile-targets-go-task)
;;; compile-targets-go-task.el ends here
