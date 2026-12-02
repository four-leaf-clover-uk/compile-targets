;;; compile-targets-nix.el --- Nix flake targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for Nix flakes.
;;
;; Targets are derived from a single `nix flake show --json' call per
;; flake: packages become `nix build .#<name>' and `nix run .#<name>',
;; apps become `nix run .#<name>', devShells become `nix develop
;; .#<name> --command true', checks become `nix build
;; .#checks.<system>.<name>', `nixosConfigurations.<name>' becomes a
;; build of `.config.system.build.toplevel' and
;; `homeConfigurations.<name>' a build of `.activationPackage'.  Every
;; flake also gets `nix flake check', which is offered even when the
;; flake cannot be evaluated -- that is exactly when you want to run it.
;;
;; `nix develop' spawns an interactive shell, which a compilation
;; buffer cannot provide, hence the `--command true' validation form.
;;
;; `nix flake show' cannot describe an output it does not know: it
;; reports `homeConfigurations' as one untyped entry instead of a set of
;; configurations, so those names come from a single
;; `nix eval --apply builtins.attrNames' call, made only when that
;; output is present.
;;
;; `nix flake show --json' lists every system but only evaluates the
;; current one, leaving the others out.  Those entries carry no `type'
;; and are skipped, which is also why the system level of `packages',
;; `apps' and `devShells' can be dropped: `.#<name>' resolves against
;; the current system, and the keys stay unique.
;;
;; The output is parsed with `json-parse-string' in its default
;; hash-table mode rather than as an alist: alist mode interns the
;; attribute names as symbols, and a flake's attribute names are
;; project data, not something to add to the obarray for good.

;;; Code:

(require 'compile-targets)
(require 'dash)
(require 'json)
(require 'subr-x)

(defconst compile-targets-nix--executable "nix"
  "Nix executable used by the nix provider.")

(defconst compile-targets-nix--show-arguments '("flake" "show" "--json")
  "Arguments for listing a flake's outputs as JSON.
`--all-systems' is deliberately not passed: the other systems would be
evaluated too, and their installables do not build on this machine
without remote builders.")

;;; Parsing

(defun compile-targets-nix--parse (text)
  "Return the flake outputs parsed from the `nix flake show' output TEXT.
The value is a hash table of output name to JSON object, or nil when
TEXT is empty or is not the JSON object `nix flake show --json' emits."
  (when (and (stringp text)
             (not (string-empty-p (string-trim text))))
    (let ((outputs (condition-case nil
                       (json-parse-string text)
                     (error nil))))
      (and (hash-table-p outputs) outputs))))

(defun compile-targets-nix--path (prefix name)
  "Return NAME appended to the attribute path PREFIX.
Either may be empty, in which case the other is the whole path."
  (if (string-empty-p prefix) name (concat prefix "." name)))

(defun compile-targets-nix--leaves (node &optional prefix)
  "Return the output leaves under NODE as (PATH . LEAF) pairs.
PREFIX is NODE's own attribute path and is empty at the top.
A leaf is a JSON object carrying a `type'; any other object is a
namespace that is descended into.  An object without entries is an
entry nix left out, so it contributes nothing."
  (let ((prefix (or prefix "")))
    (cond
     ((not (hash-table-p node)) nil)
     ((gethash "type" node) (list (cons prefix node)))
     (t
      (let (children)
        (maphash (lambda (name child)
                   (push (compile-targets-nix--leaves
                          child
                          (compile-targets-nix--path prefix name))
                         children))
                 node)
        ;; `-flatten-n' rather than `apply #'append', which would hand
        ;; the whole attribute set to `apply' as arguments.
        (-flatten-n 1 (nreverse children)))))))

(defun compile-targets-nix--output-leaves (outputs output)
  "Return the leaves of flake OUTPUT in OUTPUTS as (PATH . LEAF) pairs.
An output nix could not classify comes back as a single leaf at the
top, with an empty path and the type \"unknown\"; those are dropped,
because there is no attribute path to build."
  (when (hash-table-p outputs)
    (--remove (string-empty-p (car it))
              (compile-targets-nix--leaves (gethash output outputs)))))

(defun compile-targets-nix--attribute-names (directory output)
  "Return the attribute names of flake OUTPUT in DIRECTORY, or nil.
`nix flake show' cannot describe an output it does not know, so the
names are asked for with `nix eval --apply builtins.attrNames', which
only forces the names and not the configurations behind them.  The
command is worth its 40ms only for such an output, which is why it is
not the way every output is listed."
  (let ((result (compile-targets--process-output
                 compile-targets-nix--executable
                 (list "eval" "--json" (concat ".#" output)
                       "--apply" "builtins.attrNames")
                 directory)))
    (when (and result (eql (car result) 0))
      (let ((names (condition-case nil
                       (json-parse-string (cdr result))
                     (error nil))))
        (when (vectorp names)
          (append names nil))))))

(defun compile-targets-nix--output-paths (directory outputs output)
  "Return the attribute paths of flake OUTPUT in OUTPUTS.
`nix flake show' reports an output it cannot classify -- nix does not
know `homeConfigurations' -- as one untyped entry instead of a
namespace of configurations, so those names are asked for separately."
  (let ((node (and (hash-table-p outputs) (gethash output outputs))))
    (if (and (hash-table-p node)
             (equal (gethash "type" node) "unknown"))
        (compile-targets-nix--attribute-names directory output)
      (--map (car it) (compile-targets-nix--output-leaves outputs output)))))

(defun compile-targets-nix--description (leaf)
  "Return the description LEAF carries, or the empty string.
Nix reports an empty description for most outputs, so this is only an
annotation when the flake provides one."
  (let ((description (gethash "description" leaf)))
    (if (and (stringp description) (not (string-empty-p description)))
        description
      "")))

(defun compile-targets-nix--relative-path (path)
  "Return PATH without its leading system component.
System-keyed outputs such as \"packages\" are one level deeper than
the installable that resolves against the current system."
  (if-let* ((dot (string-search "." path)))
      (substring path (1+ dot))
    path))

;;; Targets

(defun compile-targets-nix--target (directory key command description)
  "Return a nix target running in DIRECTORY.
KEY is the candidate string without the provider prefix, COMMAND the
argv list and DESCRIPTION the annotation."
  (compile-targets-target-create
   :key (concat "nix: " key)
   :command command
   :directory directory
   :provider 'nix
   :description description))

(defun compile-targets-nix--system-output-targets (directory outputs spec)
  "Return the targets for one system-keyed flake output of OUTPUTS.
SPEC is a list of the output's name, the `nix' verb that consumes it
and extra arguments for the command, for example
\(\"devShells\" \"develop\" (\"--command\" \"true\")).  The system level
of the attribute path is dropped, because the installable resolves
against the current system."
  (let ((verb (nth 1 spec)))
    (mapcar (lambda (leaf)
              (let ((installable
                     (concat ".#" (compile-targets-nix--relative-path
                                   (car leaf)))))
                (compile-targets-nix--target
                 directory
                 (concat verb " " installable)
                 (append (list compile-targets-nix--executable verb installable)
                         (nth 2 spec))
                 (compile-targets-nix--description (cdr leaf)))))
            (compile-targets-nix--output-leaves outputs (car spec)))))

(defun compile-targets-nix--attributed-targets (directory outputs spec)
  "Return the targets for whole-system output SPEC of OUTPUTS.
SPEC is a list of the output's name and the attribute that turns it
into something installable, for example
\(\"nixosConfigurations\" \"config.system.build.toplevel\").
Nix reports no description for a configuration, so these targets carry
none."
  (mapcar (lambda (path)
            (let ((installable (concat ".#" (car spec) "." path)))
              (compile-targets-nix--target
               directory
               (concat "build " installable)
               (list compile-targets-nix--executable "build"
                     (concat installable "." (nth 1 spec)))
               "")))
          (compile-targets-nix--output-paths directory outputs (car spec))))

(defun compile-targets-nix--output-targets (directory outputs)
  "Return the targets described by the flake OUTPUTS of DIRECTORY."
  (append
   ;; Checks keep their system in the installable, so the command says
   ;; which one it builds.
   (mapcar (lambda (leaf)
             (let ((installable (concat ".#checks." (car leaf))))
               (compile-targets-nix--target
                directory
                (concat "build " installable)
                (list compile-targets-nix--executable "build" installable)
                (compile-targets-nix--description (cdr leaf)))))
           (compile-targets-nix--output-leaves outputs "checks"))
   (compile-targets-nix--system-output-targets
    directory outputs '("packages" "build" nil))
   ;; Packages are runnable too, not only buildable, so each one also
   ;; gets a `nix run' target alongside its `nix build' target.
   (compile-targets-nix--system-output-targets
    directory outputs '("packages" "run" nil))
   (compile-targets-nix--system-output-targets
    directory outputs '("apps" "run" nil))
   (compile-targets-nix--system-output-targets
    directory outputs '("devShells" "develop" ("--command" "true")))
   (compile-targets-nix--attributed-targets
    directory outputs '("nixosConfigurations" "config.system.build.toplevel"))
   (compile-targets-nix--attributed-targets
    directory outputs '("homeConfigurations" "activationPackage"))))

(defun compile-targets-nix--dedupe (targets)
  "Return TARGETS with any later target sharing an earlier key dropped.
Two systems with the same package would otherwise collide once the
system level is dropped from the key."
  (let (seen result)
    (dolist (target targets)
      (let ((key (compile-targets-target-key target)))
        (unless (member key seen)
          (push key seen)
          (push target result))))
    (nreverse result)))

(defun compile-targets-nix--outputs (directory)
  "Return the outputs of the flake in DIRECTORY, or nil when unreadable.
DIRECTORY is the directory holding the `flake.nix' marker."
  (let ((result (compile-targets--process-output
                 compile-targets-nix--executable
                 compile-targets-nix--show-arguments
                 directory)))
    (when (and result (eql (car result) 0))
      (compile-targets-nix--parse (cdr result)))))

(defun compile-targets-nix--targets (directory)
  "Return the Nix targets for DIRECTORY.
DIRECTORY is the directory holding the `flake.nix' marker.
`nix flake check' is always offered; the remaining targets come from a
single `nix flake show --json' call and are absent when the flake
cannot be evaluated."
  (let ((outputs (compile-targets-nix--outputs directory)))
    (compile-targets-nix--dedupe
     (cons (compile-targets-nix--target
            directory "flake check"
            (list compile-targets-nix--executable "flake" "check")
            "Run all flake checks")
           (when outputs
             (compile-targets-nix--output-targets directory outputs))))))

(compile-targets-register-provider
 'nix
 :markers '("flake.nix")
 :documentation "Nix flake outputs (packages, apps, devShells, checks, configurations)"
 :discover #'compile-targets-nix--targets)

(provide 'compile-targets-nix)
;;; compile-targets-nix.el ends here
