;;; compile-targets-pre-commit.el --- pre-commit targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for pre-commit.
;;
;; `pre-commit' has no subcommand that lists hooks, so the hook ids are
;; read from `.pre-commit-config.yaml': with `yaml.el' when it happens
;; to be installed, and with a line-based scan otherwise, so the
;; package never depends on a YAML parser.  The scan only collects
;; `id:' entries inside `hooks:' blocks, so hook targets found that way
;; carry no description; with `yaml.el' the hook's `name:' becomes one.
;;
;; Two aggregate targets are always offered -- `pre-commit run' for
;; staged files and `pre-commit run --all-files' -- plus one target per
;; hook id.  Unlike `nix' and `task', pre-commit only ever reads the
;; configuration in the current directory, which is why the target's
;; directory is the one holding the config file.

;;; Code:

(require 'compile-targets)
(require 'dash)
(require 'subr-x)

(declare-function yaml-parse-string "yaml" (string &rest args))

(defconst compile-targets-pre-commit--executable "pre-commit"
  "pre-commit executable used by the pre-commit provider.")

(defconst compile-targets-pre-commit--markers '(".pre-commit-config.yaml")
  "Configuration file names recognised by the pre-commit provider.")

;;; Reading the configuration

(defun compile-targets-pre-commit--config-file (directory)
  "Return the pre-commit configuration file in DIRECTORY."
  (expand-file-name (car compile-targets-pre-commit--markers) directory))

(defun compile-targets-pre-commit--file-contents (file)
  "Return the contents of FILE as a string."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(defun compile-targets-pre-commit--unique (hooks)
  "Return HOOKS with any later hook sharing an earlier `:id' dropped.
The same hook id may be configured by several repositories, but a
duplicated target would only be a duplicate completion candidate."
  (let (ids result)
    (dolist (hook hooks)
      (let ((id (plist-get hook :id)))
        (unless (member id ids)
          (push id ids)
          (push hook result))))
    (nreverse result)))

(defun compile-targets-pre-commit--hooks-from-yaml (text)
  "Return the hook plists described by the YAML configuration TEXT.
Each value has `:id' and, when the configuration names one, `:name'.
Returns nil when `yaml.el' is unavailable, cannot parse TEXT, or parses
it into something that is not the shape expected here, so the
line-based scan takes over instead of the provider failing."
  (condition-case nil
      (let ((config (yaml-parse-string text :object-type 'alist)))
        (when (listp config)
          (let (hooks)
            (dolist (repo (append (alist-get 'repos config) nil))
              (when (consp repo)
                (dolist (hook (append (alist-get 'hooks repo) nil))
                  (when (consp hook)
                    (when-let* ((id (alist-get 'id hook)))
                      (push (list :id (format "%s" id)
                                  :name (when-let* ((name (alist-get 'name hook)))
                                          (format "%s" name)))
                            hooks))))))
            (nreverse hooks))))
    (error nil)))

(defun compile-targets-pre-commit--unquote (value)
  "Return VALUE without the quotes a YAML scalar may be wrapped in."
  (string-trim value "[\"']" "[\"']"))

(defun compile-targets-pre-commit--hooks-from-text (text)
  "Return the hook plists found by scanning the YAML TEXT.
This is the fallback used when `yaml.el' is not installed or cannot
parse the file, so it stays deliberately simple: it collects `id:'
entries inside `hooks:' blocks and ignores everything else.  Hook names
are not read, which is why targets found this way carry no annotation.
Ids come back as the file lists them, so a hook configured by two
repositories appears twice; `compile-targets-pre-commit--hooks' is what
removes the repetition."
  (let (hooks
        (hooks-indent nil))
    (dolist (line (split-string text "\n"))
      (let ((indent (- (length line) (length (string-trim-left line)))))
        (cond
         ((string-match-p "\\`[ \t]*\\(?:#.*\\)?\\'" line)
          ;; Blank lines and comments do not end the block.
          nil)
         ((string-match "\\`\\([ \t]*\\)hooks:[ \t]*\\'" line)
          (setq hooks-indent (length (match-string 1 line))))
         ((and hooks-indent (> indent hooks-indent)
               (string-match "\\`[ \t]*-?[ \t]*id:[ \t]*\\([^ \t#]+\\)" line))
          (push (list :id (compile-targets-pre-commit--unquote
                           (match-string 1 line))
                      :name nil)
                hooks)))))
    (nreverse hooks)))

(defun compile-targets-pre-commit--hooks (directory)
  "Return the hooks configured in DIRECTORY as plists.
Each value has `:id' and, when the configuration names one, `:name'.
Reads the file with `yaml.el' when it is installed and with a
line-based scan otherwise; neither path starts a subprocess."
  (let ((file (compile-targets-pre-commit--config-file directory)))
    (when (file-readable-p file)
      (let ((text (compile-targets-pre-commit--file-contents file)))
        (compile-targets-pre-commit--unique
         (or (when (require 'yaml nil t)
               (compile-targets-pre-commit--hooks-from-yaml text))
             (compile-targets-pre-commit--hooks-from-text text)))))))

;;; Targets

(defun compile-targets-pre-commit--target (directory key command description)
  "Return a pre-commit target running in DIRECTORY.
KEY is the candidate string without the provider prefix, COMMAND the
argv list and DESCRIPTION the annotation."
  (compile-targets-target-create
   :key (concat "pre-commit: " key)
   :command command
   :directory directory
   :provider 'pre-commit
   :description description))

(defun compile-targets-pre-commit--description (hook)
  "Return an annotation for HOOK, or the empty string.
The configuration's `name:' is only useful when it says more than the
id already does."
  (let ((id (plist-get hook :id))
        (name (plist-get hook :name)))
    (if (and name (not (string-empty-p name)) (not (equal name id)))
        name
      "")))

(defun compile-targets-pre-commit--targets (directory)
  "Return the pre-commit targets for DIRECTORY.
DIRECTORY is the directory holding the `.pre-commit-config.yaml'
marker.  The two aggregate runs come first, then one target per
configured hook."
  (append
   (list (compile-targets-pre-commit--target
          directory "run"
          (list compile-targets-pre-commit--executable "run")
          "Run hooks on the staged files")
         (compile-targets-pre-commit--target
          directory "run --all-files"
          (list compile-targets-pre-commit--executable "run" "--all-files")
          "Run hooks on all files"))
   (--map (compile-targets-pre-commit--target
           directory
           (plist-get it :id)
           (list compile-targets-pre-commit--executable "run"
                 (plist-get it :id))
           (compile-targets-pre-commit--description it))
          (compile-targets-pre-commit--hooks directory))))

(compile-targets-register-provider
 'pre-commit
 :markers compile-targets-pre-commit--markers
 :documentation "pre-commit hooks (all files, staged files, one per hook)"
 :discover #'compile-targets-pre-commit--targets)

(provide 'compile-targets-pre-commit)
;;; compile-targets-pre-commit.el ends here
