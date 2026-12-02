;;; compile-targets-embark.el --- Embark actions for compile targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, convenience

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Embark collects and exports the targets without any cooperation, since
;; they are ordinary completion candidates in the `compile-target'
;; category.  What this file adds is the part that needs the category:
;; a target type with actions that *use* a target without running it, and
;; an exporter that produces the same buffer `M-x compile-targets-list'
;; does.
;;
;; The actions are why a candidate has to resolve back to its
;; `compile-targets-target' struct: `i' inserts the command without
;; running it, `e' edits it before running, `w' copies it, `d' visits
;; the directory it runs in, and `D' describes it.  Candidates carry
;; the struct in a text property, so that works in an Embark collect
;; buffer too, where the session alist bound around `completing-read'
;; is long gone.
;;
;; This file is loaded by `compile-targets' when Embark is available, and
;; registers everything through `compile-targets-embark-setup', which is
;; idempotent and can be called again from a configuration that loads
;; Embark later.  It deliberately requires nothing: being loaded from the
;; core, a `require' of the core would be recursive, and the list buffer
;; is therefore required where the exporter uses it.

;;; Code:

(declare-function compile-targets--candidate "compile-targets")
(declare-function compile-targets--command-string "compile-targets")
(declare-function compile-targets--execute "compile-targets")
(declare-function compile-targets--session-target "compile-targets")
(declare-function compile-targets-describe-target "compile-targets")
(declare-function compile-targets-target-create "compile-targets")
(declare-function compile-targets-target-description "compile-targets")
(declare-function compile-targets-target-directory "compile-targets")
(declare-function compile-targets-target-key "compile-targets")
(declare-function compile-targets-target-metadata "compile-targets")
(declare-function compile-targets-target-provider "compile-targets")
(declare-function compile-targets-list--display "compile-targets-list")
(declare-function compile-targets-list--target-at "compile-targets-list")

;; Embark is optional, so what this file uses from it is declared rather
;; than required.  The declarations keep the file byte-compilable
;; without Embark installed and let `compile-targets-embark-setup' load
;; Embark at the point where it is actually needed.
(defvar embark-general-map)
(defvar embark-keymap-alist)
(defvar embark-exporters-alist)
(defvar embark-default-action-overrides)
(defvar embark-target-finders)

;;; Actions

(defun compile-targets-embark--target (candidate)
  "Return the `compile-targets-target' that CANDIDATE stands for.
Signals a `user-error' when CANDIDATE cannot be resolved, which is what
a collect buffer whose text properties were stripped looks like."
  (or (compile-targets--session-target candidate)
      (user-error "No compile target for %s" candidate)))

(defun compile-targets-embark-run (candidate)
  "Run the compile target CANDIDATE with `compile'."
  (interactive "sCompile target: ")
  (compile-targets--execute (compile-targets-embark--target candidate)))

(defun compile-targets-embark-insert (candidate)
  "Insert the shell command of the compile target CANDIDATE at point."
  (interactive "sCompile target: ")
  (insert (compile-targets--command-string
           (compile-targets-embark--target candidate))))

(defun compile-targets-embark-edit-and-run (candidate)
  "Edit the shell command of the compile target CANDIDATE, then run it.
Prompts with the command pre-filled, so a flag or argument can be
changed before `compile' runs it; the target itself, and any other
candidate derived from it, is left untouched."
  (interactive "sCompile target: ")
  (let* ((target (compile-targets-embark--target candidate))
         (command (read-string "Compile command: "
                               (compile-targets--command-string target)
                               'compile-history)))
    (compile-targets--execute
     (compile-targets-target-create
      :key (compile-targets-target-key target)
      :command command
      :directory (compile-targets-target-directory target)
      :provider (compile-targets-target-provider target)
      :description (compile-targets-target-description target)
      :metadata (compile-targets-target-metadata target)))))

(defun compile-targets-embark-copy (candidate)
  "Copy the shell command of the compile target CANDIDATE to the kill ring."
  (interactive "sCompile target: ")
  (kill-new (compile-targets--command-string
             (compile-targets-embark--target candidate))))

(defun compile-targets-embark-dired (candidate)
  "Visit the directory the compile target CANDIDATE runs in with Dired."
  (interactive "sCompile target: ")
  (dired (compile-targets-target-directory
          (compile-targets-embark--target candidate))))

(defun compile-targets-embark-describe (candidate)
  "Describe the compile target CANDIDATE.
Shows what `compile-targets-describe-target' shows: the provider, the
command, the directory and the provider's metadata."
  (interactive "sCompile target: ")
  (compile-targets-describe-target (compile-targets-embark--target candidate)))

;;; Export

(defun compile-targets-embark-export (candidates)
  "Export CANDIDATES to a `compile-targets-list-mode' buffer.
Embark calls this with the candidate strings of a `compile-target'
completion session.  Any candidate that no longer resolves to a target
is dropped, so an export never shows a line it cannot run."
  (require 'compile-targets-list)
  (let ((directory default-directory)
        targets)
    (dolist (candidate candidates)
      (when-let* ((target (compile-targets--session-target candidate)))
        (push target targets)))
    (compile-targets-list--display (nreverse targets) directory)))

;;; Targets at point

(defun compile-targets-embark-target-at-point ()
  "Return the `compile-target' on the current list line, or nil.
This is what makes `embark-act' work in a `compile-targets-list-mode'
buffer, where the candidate is not in a completion session at all."
  (when (derived-mode-p 'compile-targets-list-mode)
    (when-let* ((target (compile-targets-list--target-at)))
      (cons 'compile-target (compile-targets--candidate target)))))

;;; Setup

(defvar compile-targets-embark-keymap nil
  "Keymap of Embark actions for `compile-target' candidates.
Built by `compile-targets-embark-setup', because it is parented to
`embark-general-map', which only exists once Embark is loaded.")

;;;###autoload
(defun compile-targets-embark-setup ()
  "Register the `compile-target' type with Embark.
That is: its action keymap, its exporter, the default action that makes
`RET' run a target, and the finder that finds one in the list buffer.
Does nothing when Embark is not installed, and is idempotent, so calling
it after loading Embark is safe."
  (interactive)
  (when (require 'embark nil t)
    (unless compile-targets-embark-keymap
      (setq compile-targets-embark-keymap
            (let ((map (make-sparse-keymap)))
              (set-keymap-parent map embark-general-map)
              (keymap-set map "RET" #'compile-targets-embark-run)
              (keymap-set map "i" #'compile-targets-embark-insert)
              (keymap-set map "e" #'compile-targets-embark-edit-and-run)
              (keymap-set map "w" #'compile-targets-embark-copy)
              (keymap-set map "d" #'compile-targets-embark-dired)
              (keymap-set map "D" #'compile-targets-embark-describe)
              map)))
    (add-to-list 'embark-keymap-alist
                 '(compile-target compile-targets-embark-keymap))
    (add-to-list 'embark-exporters-alist
                 '(compile-target . compile-targets-embark-export))
    ;; Running the target is the only thing RET can sensibly do with it,
    ;; so it wins over Embark's default of replaying the command that
    ;; opened the minibuffer.
    (add-to-list 'embark-default-action-overrides
                 '(compile-target . compile-targets-embark-run))
    (add-to-list 'embark-target-finders
                 #'compile-targets-embark-target-at-point)))

(provide 'compile-targets-embark)
;;; compile-targets-embark.el ends here
