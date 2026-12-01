;;; compile-targets.el --- Run compile targets discovered in a project  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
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
;; DESIGN.org for the protocol.  The bundled providers live in
;; `compile-targets-nix', `compile-targets-pre-commit',
;; `compile-targets-go-task' and `compile-targets-make', and are loaded
;; on demand when `compile-targets-enabled-providers' is consulted.
;;
;; The entry points are `compile-targets-run' and
;; `compile-targets-rerun-last'.  Targets are executed through `compile'
;; in the directory their marker file was found in, so `next-error',
;; `recompile' and the compilation hooks all apply.
;;
;; `compile-targets-list' browses the same targets in a
;; `tabulated-list-mode' buffer, which is also where `embark-export'
;; puts them.
;;
;; Marginalia is integrated when it is loaded: the `compile-target'
;; completion category maps to `compile-targets-annotate', and
;; `marginalia-cycle' can additionally show the raw shell command.
;;
;; Embark is integrated from `compile-targets-embark', which is loaded
;; when Embark is available: the category gets actions that use a target
;; without running it, and an exporter into the list buffer.
;;
;; Discovery asks each enabled provider about the directories its
;; marker files were found in: it walks up from the directory of the
;; current file (or `default-directory') to the project root, nearest
;; first, and stops there.  The directory holding the marker is the
;; directory the target runs in, which is what makes up-tree tools
;; (`nix', `task') and current-directory tools (`pre-commit', `make')
;; behave the same from here.
;;
;; See DESIGN.org for the reasoning behind that rule and for the
;; tool behaviours the providers depend on.

;;; Code:

(require 'cl-lib)
(require 'compile)
(require 'dash)
(require 'project)
(require 's)
(require 'seq)
(require 'subr-x)

(declare-function vc-root-dir "vc")
(declare-function compile-targets-embark-setup "compile-targets-embark")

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

(defcustom compile-targets-enabled-providers '(nix pre-commit go-task make)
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
`projectile-project-root'.  A nil root is not a failure: discovery
then looks in the start directory only, because there is no project
above it to claim."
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
  "Alist of candidate string to `compile-targets-target' for the last read.
This is deliberately a global set by `compile-targets-read' rather than
a binding around `completing-read'.  Embark quits the minibuffer before
it runs an action -- `embark-quit-after-action' defaults to t, and
`embark--quit-and-run' calls `minibuffer-quit-recursive-edit' first --
so by the time `i', `w' or an action of our own resolves its candidate
a dynamic binding would already be gone.  A completion UI is also free
to hand the action a plain string without the candidate's text
property, which is the other half of the reason this exists.

The list is replaced by every `compile-targets-read', so it only ever
describes the most recent prompt.")

(defun compile-targets--candidate (target)
  "Return TARGET's completion candidate.
The candidate is the target's `key' carrying TARGET in the
`compile-targets-target' text property, so the target survives in
buffers that outlive the completion session -- an Embark collect or
export buffer -- while still comparing `equal' to the plain key, which
is what `compile-targets-history' and the session alist look up."
  (propertize (compile-targets-target-key target)
              'compile-targets-target target))

(defun compile-targets--session-target (candidate)
  "Return the target CANDIDATE stands for, if any.
CANDIDATE is a completion candidate: `compile-targets--candidate' puts
the target on its text property, and the session alist
\(`compile-targets--session') maps a bare string back to the target when
the property did not survive."
  (when (stringp candidate)
    (or (and (> (length candidate) 0)
             (get-text-property 0 'compile-targets-target candidate))
        (cdr (assoc candidate compile-targets--session)))))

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

(defun compile-targets-describe-target (target)
  "Display the details of TARGET in a temporary buffer.
The buffer shows the provider the target came from, the command exactly
as `compile' receives it, the directory it runs in, and the metadata the
provider attached to it.
Used by the list buffer and by the Embark action that describes a
target; it is the only place the whole target is spelled out."
  (let ((metadata (compile-targets-target-metadata target))
        (description (compile-targets-target-description target)))
    (with-output-to-temp-buffer "*Compile Target*"
      (with-current-buffer standard-output
        (insert (propertize (compile-targets-target-key target) 'face 'bold)
                "\n\n")
        (insert (format "  %-12s %s\n" "Provider:"
                        (compile-targets-target-provider target)))
        (insert (format "  %-12s %s\n" "Command:"
                        (compile-targets--command-string target)))
        (insert (format "  %-12s %s\n" "Directory:"
                        (compile-targets-target-directory target)))
        (unless (s-blank? description)
          (insert (format "  %-12s %s\n" "Description:" description)))
        (while metadata
          (let ((value (cadr metadata)))
            (insert (format "  %-12s %s\n"
                            (concat (string-remove-prefix
                                     ":" (symbol-name (car metadata)))
                                    ":")
                            (if (stringp value) value (format "%S" value)))))
          (setq metadata (cddr metadata)))
        ;; The mode makes the buffer read-only, so it is set last.
        (special-mode)))))

;;; Reading and running

(defvar compile-targets-history nil
  "Minibuffer history for `compile-targets-read'.")

(defvar compile-targets--last-target nil
  "The target most recently run by `compile-targets-run'.")

(defun compile-targets-read (targets)
  "Prompt for one of TARGETS and return it.
TARGETS is a list of `compile-targets-target' structs; the completion
candidates are their `key' slots, carrying the target itself so
annotators and Embark can resolve them back.

The candidates are recorded in `compile-targets--session' first, so they
still resolve after the prompt is gone -- which is when Embark runs an
action on one of them."
  (setq compile-targets--session
        (-map (lambda (target)
                (cons (compile-targets--candidate target) target))
              targets))
  (let* ((completion-extra-properties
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

;;; Processes

(defcustom compile-targets-process-timeout 10
  "Seconds to wait for a discovery helper process before giving up.
Discovery runs commands such as `nix flake show --json'; this keeps a
slow or wedged one from hanging `compile-targets-run'."
  :type 'number)

(defun compile-targets--process-output (program args &optional directory)
  "Run PROGRAM with ARGS in DIRECTORY and return its exit code and output.
The value is a cons cell of the exit code and the command's standard
output as a string, or nil when PROGRAM could not be started, was
killed, or ran longer than `compile-targets-process-timeout'.
Standard error is discarded, so the output can be parsed.

DIRECTORY defaults to `default-directory' and may be remote.  This is
the only place in the package that starts a process, which is what
makes provider discovery testable without running the real tools."
  (let* ((default-directory
          (file-name-as-directory
           (expand-file-name (or directory default-directory))))
         (buffer (generate-new-buffer " *compile-targets-process*"))
         ;; `make-process' mixes standard error into standard output
         ;; unless it is given somewhere else to put it; warnings from
         ;; the tools would break JSON and YAML parsing.
         (errors (generate-new-buffer " *compile-targets-process-errors*"))
         (deadline (+ (float-time) compile-targets-process-timeout))
         (process (condition-case nil
                      (make-process :name "compile-targets"
                                    :buffer buffer
                                    :stderr errors
                                    :command (cons program args)
                                    :connection-type 'pipe
                                    ;; The default sentinel inserts its
                                    ;; status line into the buffer, which
                                    ;; would end up in the parsed output.
                                    :sentinel #'ignore
                                    :noquery t
                                    :file-handler t)
                    (file-error nil)))
         result)
    (unwind-protect
        (when process
          (while (and (process-live-p process) (< (float-time) deadline))
            (accept-process-output
             process (max 0.01 (min 0.1 (- deadline (float-time))))))
          (if (process-live-p process)
              (delete-process process)
            ;; Collect output that was still in flight when it exited.
            (accept-process-output process 0.01)
            (setq result (cons (process-exit-status process)
                               (with-current-buffer buffer
                                 (buffer-string))))))
      (kill-buffer buffer)
      (kill-buffer errors))
    result))

;;; Discovery

(defun compile-targets--start-directory (&optional directory)
  "Return the directory discovery should start from.
DIRECTORY wins when it is given.  Otherwise this is the directory of
the current buffer's file, so that discovery follows the file being
edited, and `default-directory' for buffers that visit no file -- a
magit status buffer or a compilation buffer -- where it is already the
project root."
  (file-name-as-directory
   (expand-file-name
    (or directory
        (when-let* ((file (buffer-file-name)))
          (file-name-directory file))
        default-directory))))

(defun compile-targets--at-or-below-p (directory root)
  "Return non-nil when DIRECTORY is ROOT or a subdirectory of it.
The comparison is textual and assumes both names are absolute, which
keeps it cheap enough to run on every invocation; a project function
that returns an unrelated root therefore gets no bound."
  (string-prefix-p (file-name-as-directory (expand-file-name root))
                   (file-name-as-directory (expand-file-name directory))))

(defun compile-targets--marker-directory (directory root markers)
  "Return the nearest directory holding any of MARKERS.
The search starts at DIRECTORY and walks up until it finds one, so the
closest marker wins: a Taskfile beside you shadows the ones above it.
ROOT bounds the walk and is included when the walk reaches it, so a
marker at the project root is found from a file deep inside it.

Without a project root there is nothing above to claim: the start
directory is the whole scope, and a marker further up does not apply.
A ROOT that is not an ancestor of DIRECTORY is treated the same way.

Returns an absolute directory name with a trailing slash, or nil when
no directory in scope holds one of MARKERS."
  (let* ((start (file-name-as-directory (expand-file-name directory)))
         (root (and root (file-name-as-directory (expand-file-name root))))
         (root (if (and root (compile-targets--at-or-below-p start root))
                   root
                 start))
         (dir start)
         result)
    (while (and dir (not result))
      (when (--any? (file-exists-p (expand-file-name it dir)) markers)
        (setq result dir))
      (setq dir (unless (equal dir root)
                  (file-name-parent-directory dir))))
    result))

(defun compile-targets--discover-in (directory provider)
  "Return PROVIDER's targets for DIRECTORY, tolerating failures.
A provider that signals contributes no targets instead of breaking the
whole discovery, and a target that leaves its directory nil is pinned
to DIRECTORY, because a target with no directory could run anywhere."
  (condition-case err
      (let ((targets (seq-filter
                      #'compile-targets-target-p
                      (funcall (compile-targets-provider-discover provider)
                               directory))))
        ;; Providers may leave gaps in what they return, and a target
        ;; with no directory could run anywhere, so it is pinned here.
        (dolist (target targets)
          (unless (compile-targets-target-directory target)
            (setf (compile-targets-target-directory target) directory)))
        targets)
    (error
     (message "compile-targets: %s provider failed in %s: %s"
              (compile-targets-provider-name provider)
              directory
              (error-message-string err))
     nil)))

(defun compile-targets--provider-targets (directory root provider)
  "Return PROVIDER's targets for the nearest directory holding its markers.
ROOT bounds the walk up from DIRECTORY.  Only that one directory is
asked, so per provider you get the targets of where you are rather
than every copy in the repository.  Providers that declare no markers
take over discovery entirely and are asked about DIRECTORY itself."
  (when (compile-targets-provider-discover provider)
    (let ((markers (compile-targets-provider-markers provider)))
      (if (null markers)
          (compile-targets--discover-in directory provider)
        (when-let* ((marker-directory
                     (compile-targets--marker-directory directory root markers)))
          (compile-targets--discover-in marker-directory provider))))))

(defun compile-targets-discover (&optional directory)
  "Return the compile targets discoverable from DIRECTORY.
DIRECTORY defaults to the directory of the current buffer's file when
it has one, and to `default-directory' otherwise.

Each enabled provider is asked about the nearest directory at or below
the project root that holds one of its marker files, so the answer
describes where you are rather than everything the repository
contains.  Providers that are not installed contribute nothing, and
the targets come back sorted by `key', which is also the completion
candidate."
  (let* ((dir (compile-targets--start-directory directory))
         (root (funcall compile-targets-project-root-function dir))
         (targets (--mapcat (compile-targets--provider-targets dir root it)
                            (compile-targets--enabled-providers))))
    (sort targets
          (lambda (a b)
            (string< (compile-targets-target-key a)
                     (compile-targets-target-key b))))))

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

;; The same for Embark, whose integration has actions and an exporter of
;; its own and therefore lives in `compile-targets-embark'.  That file
;; requires neither this one nor the list buffer up front: it is loaded
;; from here, so a `require' back would be recursive.
(when (require 'embark nil t)
  (require 'compile-targets-embark nil t)
  (compile-targets-embark-setup))

(provide 'compile-targets)
;;; compile-targets.el ends here
