;;; compile-targets-make.el --- GNU Make targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for GNU Make.
;;
;; Make has no subcommand that lists targets, so they are read from the
;; Makefile itself.  `make -qp' was considered and rejected: it runs
;; `$(shell ...)' functions at discovery time, exits non-zero as soon as
;; a prerequisite is missing, and prints a debugging dump (1623 lines
;; for a 40-line Makefile) without the comments, so no target would get
;; a description.  Reading the file is smaller, quieter and executes
;; nothing, which is what the provider protocol asks for.
;;
;; What a target looks like here: a name in rule position
;; (`name: prerequisites'), annotated by a `## description' on the same
;; line.  Dot-targets (`.PHONY', `.SUFFIXES', ...), pattern rules
;; (`%.o: %.c') and rules whose target is a variable reference are
;; skipped, because none of them can be run by name.
;;
;; The price of not running make is that targets make would only see
;; after evaluation are invisible: rules from `include'd makefiles,
;; from `$(eval $(call ...))' templates, and the branch of a conditional
;; that does not apply are all read as plain text, so included and
;; generated targets are missing and both branches of a conditional are
;; offered.  See DESIGN.org §9.
;;
;; The target's directory is the one holding the Makefile, which is the
;; only place `make' looks for one.

;;; Code:

(require 'compile-targets)
(require 'dash)
(require 'subr-x)

(defconst compile-targets-make--executable "make"
  "Make executable used by the make provider.")

(defconst compile-targets-make--markers '("GNUmakefile" "Makefile" "makefile")
  "File names the make provider recognises, in make's own order.
The discovery walk stops at the directory holding any of them, and
`compile-targets-make--makefile' picks the one make itself would read.")

;;; Reading the Makefile

(defun compile-targets-make--makefile (directory)
  "Return the name of the Makefile in DIRECTORY that make would read.
Returns nil when DIRECTORY holds none of the names in
`compile-targets-make--markers'."
  (-first (lambda (name)
            (file-readable-p (expand-file-name name directory)))
          compile-targets-make--markers))

(defun compile-targets-make--file-contents (file)
  "Return the contents of FILE as a string, or nil when it is unreadable."
  (when (file-readable-p file)
    (with-temp-buffer
      (insert-file-contents file)
      (buffer-string))))

(defun compile-targets-make--logical-lines (text)
  "Return the logical lines of the Makefile held in TEXT.
A line continued with a backslash is joined to the one after it, the
way make reads them.  Recipe lines are dropped whole -- they start with
a tab and may contain anything, including colons that would otherwise
look like a rule -- together with the lines they continue onto."
  (let ((lines (split-string text "\n"))
        (result nil)
        (partial nil)
        (in-recipe nil))
    (dolist (line lines)
      (cond
       (in-recipe
        (setq in-recipe (string-suffix-p "\\" line)))
       ((string-prefix-p "\t" line)
        (when partial
          (push partial result)
          (setq partial nil))
        (setq in-recipe (string-suffix-p "\\" line)))
       (t
        (let ((continued (string-suffix-p "\\" line)))
          (setq partial (concat (or partial "")
                                (if continued (substring line 0 -1) line)))
          (unless continued
            (push partial result)
            (setq partial nil))))))
    (when partial
      (push partial result))
    (nreverse result)))

(defconst compile-targets-make--assignment-operator
  "\\(::=\\|:=\\|\\?=\\|\\+=\\|!=\\|=\\)"
  "The assignment operators make accepts, as a regexp alternative.
Longest first, so `::=' is not read as `:='.  A bare `:' is
deliberately absent: that is what separates a rule from an
assignment.")

(defun compile-targets-make--assignment-p (line)
  "Return non-nil when LINE assigns to a variable.
The discriminating detail is that an assignment reaches its operator
without passing a colon, which is what separates
`PATH = /bin:/usr/bin' from the rule `build: deps'."
  (string-match-p
   (concat "\\`[ \t]*"
           "\\(?:\\(?:export\\|override\\|private\\|unexport\\)[ \t]+\\)?"
           "[^:=\t]+[ \t]*" compile-targets-make--assignment-operator)
   line))

(defun compile-targets-make--runnable-p (name)
  "Return non-nil when NAME is a target that can be run by name.
Dot-targets are make's own instructions (`.PHONY', `.SUFFIXES',
`.DEFAULT'), a `%' means a pattern rule, and `$', `*' and `?' mean the
name is a reference or a wildcard rather than a literal."
  (and (not (string-empty-p name))
       (not (string-prefix-p "." name))
       (not (string-match-p "[%$*?=]" name))))

(defun compile-targets-make--targets-from-line (line)
  "Return (NAME . DESCRIPTION) pairs for the targets LINE declares.
The description is the text after `##', the convention Makefile
authors use to document their targets."
  (unless (compile-targets-make--assignment-p line)
    (let* ((hash (string-search "##" line))
           (description (if hash
                            (string-trim (substring line (+ hash 2)))
                          ""))
           (rule (if hash (substring line 0 hash) line))
           (comment (string-search "#" rule))
           (rule (if comment (substring rule 0 comment) rule))
           (recipe (string-search ";" rule))
           (rule (if recipe (substring rule 0 recipe) rule)))
      (when-let* ((colon (string-search ":" rule)))
        (let (targets)
          (dolist (name (split-string (substring rule 0 colon) "[ \t]+" t))
            (when (compile-targets-make--runnable-p name)
              (push (cons name description) targets)))
          (nreverse targets))))))

(defun compile-targets-make--targets-from-text (text)
  "Return (NAME . DESCRIPTION) pairs for the targets declared in TEXT.
A target declared by several rules -- a double-colon rule, or the same
name in both branches of a conditional -- appears once, keeping the
first description found for it."
  (let (targets)
    (dolist (line (compile-targets-make--logical-lines text))
      (dolist (target (compile-targets-make--targets-from-line line))
        (let ((existing (assoc (car target) targets)))
          (cond
           ((null existing) (push target targets))
           ((and (string-empty-p (cdr existing))
                 (not (string-empty-p (cdr target))))
            (setcdr existing (cdr target)))))))
    (nreverse targets)))

;;; Targets

(defun compile-targets-make--targets (directory)
  "Return the make targets for DIRECTORY.
DIRECTORY is the directory holding the Makefile marker, which is where
the targets run: make never looks for a Makefile above its own
directory."
  (when-let* ((name (compile-targets-make--makefile directory))
              (text (compile-targets-make--file-contents
                     (expand-file-name name directory))))
    (--map (compile-targets-target-create
            :key (concat "make: " (car it))
            :command (list compile-targets-make--executable (car it))
            :directory directory
            :provider 'make
            :description (cdr it))
           (compile-targets-make--targets-from-text text))))

(compile-targets-register-provider
 'make
 :markers compile-targets-make--markers
 :documentation "GNU Make targets from the nearest Makefile"
 :discover #'compile-targets-make--targets)

(provide 'compile-targets-make)
;;; compile-targets-make.el ends here
