;;; compile-targets.el --- Run compile targets discovered in a project  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 fourleafclover

;; Author: fourleafclover
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Version: 0.1.0
;; Package-Requires: ((emacs "31.1") (dash "2.19") (s "1.13"))
;; Keywords: tools, convenience, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; `compile-targets' discovers the things you can run in a directory or
;; project -- Nix flake outputs, pre-commit hooks, go-task tasks, Make
;; targets -- and offers them through `completing-read' instead of a menu
;; that has to fit on screen.
;;
;; Targets come from "providers": see `compile-targets-provider' and
;; DESIGN.md for the protocol.  The bundled providers live in
;; `compile-targets-nix', `compile-targets-pre-commit' and
;; `compile-targets-go-task', and are loaded on demand when
;; `compile-targets-enabled-providers' is consulted.
;;
;; The entry points are `compile-targets-run' and
;; `compile-targets-rerun-last'.  Targets are executed through `compile'
;; in the directory their marker file was found in, so `next-error',
;; `recompile' and the compilation hooks all apply.
;;
;; Marginalia is integrated when it is loaded: the `compile-target'
;; completion category maps to `compile-targets-annotate', and
;; `marginalia-cycle' can additionally show the raw shell command.
;;
;; This is the P0 skeleton: data model, provider registry, presentation
;; and the reader work; discovery and execution are not implemented
;; yet.  See PROGRESS.md.

;;; Code:

(require 'cl-lib)
(require 'compile)
(require 'dash)
(require 'project)
(require 's)
(require 'seq)
(require 'subr-x)

(declare-function vc-root-dir "vc")

(defgroup compile-targets nil
  "Discover and run compile targets in a directory or project."
  :group 'compilation
  :group 'tools
  :prefix "compile-targets-")

;;; Data model

(cl-defstruct (compile-targets-target (:constructor compile-targets-target-create)
                                      (:copier nil))
  "A single command that can be run with `compile'."
  key
  command
  directory
  provider
  description
  metadata)

(cl-defstruct (compile-targets-provider (:constructor compile-targets-provider-create)
                                        (:copier nil))
  "A source of `compile-targets-target' structs."
  name
  markers
  discover
  available-p
  documentation)

;;; Project root

(defun compile-targets-default-project-root (&optional directory)
  "Return the project root of DIRECTORY, or nil when there is none.
DIRECTORY defaults to `default-directory'.
Tries `project.el', then plain VC, then a `.git' directory, so any of
those project solutions works without configuration."
  (let ((dir (file-name-as-directory
              (expand-file-name (or directory default-directory)))))
    (or (when-let* ((project (project-current nil dir)))
          (file-name-as-directory (expand-file-name (project-root project))))
        (let ((default-directory dir))
          (vc-root-dir))
        (when-let* ((git (locate-dominating-file dir ".git")))
          (file-name-as-directory (expand-file-name git))))))

;;; Provider registry

(defvar compile-targets-providers nil
  "Alist mapping provider symbols to `compile-targets-provider' structs.
Populated by `compile-targets-register-provider'; do not set it by
hand.")

(defcustom compile-targets-enabled-providers '(nix pre-commit go-task)
  "Providers consulted by `compile-targets-discover', in order.
Each entry is a provider symbol.
If no provider is registered for a symbol yet, its file
\"compile-targets-NAME.el\" is loaded on demand."
  :type '(repeat symbol))

(defcustom compile-targets-project-root-function
  #'compile-targets-default-project-root
  "Function returning the project root for a directory.
It is called with one argument, the directory to inspect, and should
return that directory's project root, or nil when there is none.
The default understands `project.el', plain VC and a `.git' directory;
setting this is how other project solutions are supported, e.g.
`projectile-project-root'."
  :type 'function)

(defun compile-targets-register-provider (name &rest args)
  "Register a provider under NAME, built from ARGS.
ARGS are keyword arguments for `compile-targets-provider-create', for
example `:markers', `:discover', `:available-p' and
`:documentation'.  Returns the registered provider, replacing any
previous provider of the same name.

Providers normally call this at load time, from their own file."
  (let ((provider (apply #'compile-targets-provider-create :name name args)))
    (setf (alist-get name compile-targets-providers) provider)
    provider))

(defun compile-targets--provider (name)
  "Return the provider registered under NAME, loading it if needed.
Returns nil when NAME has no provider, even after trying to load
\"compile-targets-NAME.el\"."
  (or (alist-get name compile-targets-providers)
      (progn
        (require (intern (concat "compile-targets-" (symbol-name name))) nil t)
        (alist-get name compile-targets-providers))))

(defun compile-targets--available-p (provider)
  "Return non-nil when PROVIDER can report targets.
Uses the provider's `available-p' slot, which defaults to looking up
the provider's `name' on `exec-path'."
  (let ((predicate (compile-targets-provider-available-p provider)))
    (if predicate
        (and (funcall predicate) t)
      (and (executable-find (symbol-name (compile-targets-provider-name provider)))
           t))))

(defun compile-targets--enabled-providers ()
  "Return the usable providers as `compile-targets-provider' structs.
Providers that are not registered, cannot be loaded or are not
available are omitted."
  (seq-keep (lambda (name)
              (when-let* ((provider (compile-targets--provider name)))
                (and (compile-targets--available-p provider)
                     provider)))
            compile-targets-enabled-providers))

;;; Commands and presentation

(defun compile-targets--quote-argument (argument)
  "Return ARGUMENT quoted for a POSIX shell.
Arguments made only of shell-safe characters are returned unchanged,
so common targets such as \"--all-files\", \"ns:sub\" and \".#emacs\"
stay readable in annotations and in `compile-history'."
  (if (or (string-empty-p argument)
          (string-match-p "\\`[#~]" argument)
          (string-match-p "[^[:alnum:]_./:@%+=,#-]" argument))
      (shell-quote-argument argument)
    argument))

(defun compile-targets--command-string (target)
  "Return TARGET's command as a string suitable for `compile'.
A string command is returned unchanged.
A list is treated as argv and shell-quoted."
  (let ((command (compile-targets-target-command target)))
    (if (stringp command)
        command
      (s-join " " (--map (compile-targets--quote-argument it) command)))))

(defvar compile-targets--session nil
  "Alist of candidate string to `compile-targets-target'.
Bound around the active `completing-read' so annotators can resolve a
candidate back to its target.")

(defun compile-targets--session-target (candidate)
  "Return the target for CANDIDATE in the current session, if any."
  (cdr (assoc candidate compile-targets--session)))

(defun compile-targets-annotate (candidate)
  "Return a completion annotation for CANDIDATE.
Shows the target's description, or nil when there is nothing to say.
Used both as the `:annotation-function' of the completions and as the
Marginalia annotator for the `compile-target' category."
  (when-let* ((target (compile-targets--session-target candidate))
              (description (compile-targets-target-description target)))
    (unless (s-blank? description)
      (concat "  " (propertize (s-truncate 60 description) 'face 'shadow)))))

(defun compile-targets-annotate-command (candidate)
  "Return CANDIDATE's shell command as an annotation."
  (when-let* ((target (compile-targets--session-target candidate)))
    (concat "  " (propertize (compile-targets--command-string target)
                             'face 'font-lock-string-face))))

;;; Reading and running

(defvar compile-targets-history nil
  "Minibuffer history for `compile-targets-read'.")

(defvar compile-targets--last-target nil
  "The target most recently run by `compile-targets-run'.")

(defun compile-targets-read (targets)
  "Prompt for one of TARGETS and return it.
TARGETS is a list of `compile-targets-target' structs; the completion
candidates are their `key' slots."
  (let* ((compile-targets--session
          (-map (lambda (target)
                  (cons (compile-targets-target-key target) target))
                targets))
         (completion-extra-properties
          '(:category compile-target
            :annotation-function compile-targets-annotate
            :display-sort-function identity))
         (choice (completing-read "Compile target: "
                                  compile-targets--session nil t nil
                                  'compile-targets-history)))
    (or (compile-targets--session-target choice)
        (user-error "No such compile target: %s" choice))))

(defun compile-targets--execute (target)
  "Run TARGET with `compile' in its own directory."
  (let ((default-directory (compile-targets-target-directory target))
        (command (compile-targets--command-string target)))
    (setq compile-targets--last-target target)
    (push command compile-history)
    (compile command)))

;;;###autoload
(defun compile-targets-run (&optional arg)
  "Read a compile target and run it with `compile'.
With prefix ARG, rediscover targets instead of reusing any cached
result.
There is no cache at present, so ARG currently has no effect."
  (interactive "P")
  (ignore arg)
  (let ((targets (compile-targets-discover)))
    (unless targets
      (user-error "No compile targets found in %s" default-directory))
    (compile-targets--execute (compile-targets-read targets))))

;;;###autoload
(defun compile-targets-rerun-last ()
  "Run the target most recently chosen with `compile-targets-run'.
The command runs in the directory it was originally discovered in,
which is the reason this exists instead of plain `recompile'."
  (interactive)
  (unless compile-targets--last-target
    (user-error "No compile target has been run yet"))
  (compile-targets--execute compile-targets--last-target))

;;; Discovery

(defun compile-targets-discover (&optional directory)
  "Return compile targets discoverable from DIRECTORY.
DIRECTORY defaults to `default-directory'.

Not implemented yet: the marker walk and the provider dispatch land in
P1, so this currently returns nil.  See PROGRESS.md."
  (let ((dir (file-name-as-directory
              (expand-file-name (or directory default-directory)))))
    (ignore dir)
    nil))

;;; Marginalia

;; Declared, not defined: Marginalia is an optional dependency, and a
;; `defvar' without a value keeps the variable special without binding
;; it, so Marginalia's own `defcustom' still installs its default when it
;; loads later.
(defvar marginalia-annotators)

;;;###autoload
(defun compile-targets-marginalia-setup ()
  "Register the `compile-target' annotators with Marginalia.
This runs automatically when `compile-targets' is loaded and Marginalia
is already present.
Call it yourself when Marginalia is loaded afterwards."
  (interactive)
  (add-to-list 'marginalia-annotators
               '(compile-target compile-targets-annotate
                                 compile-targets-annotate-command
                                 builtin none)))

;; An optional `require': package-lint forbids `eval-after-load' and
;; `with-eval-after-load' in packages, and this is the pattern it
;; documents as acceptable instead.
(when (require 'marginalia nil t)
  (compile-targets-marginalia-setup))

(provide 'compile-targets)
;;; compile-targets.el ends here
