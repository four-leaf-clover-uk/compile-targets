;;; compile-targets-list.el --- Browse compile targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, convenience, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; The browsable half of `compile-targets': `M-x compile-targets-list'
;; discovers the targets that apply to the current buffer and shows them
;; in a `tabulated-list-mode' buffer, one row per target, with the
;; command and the directory it runs in.
;;
;; The buffer is an ordinary tabulated list: it sorts by column, RET runs
;; the target at point through `compile', D describes it and g
;; rediscovers.  It is also what `embark-export' produces for the
;; `compile-target' completion category, so an export and an explicit
;; listing are the same buffer with the same bindings.
;;
;; Refreshing rediscovers instead of reprinting.  Discovery is cheap for
;; the file-based providers and is meant to describe the project as it is
;; now, so the buffer follows edits to a Makefile or a flake rather than
;; freezing the moment it was opened.

;;; Code:

(require 'compile-targets)
(require 'tabulated-list)

(defvar compile-targets-list-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (keymap-set map "RET" #'compile-targets-list-run)
    (keymap-set map "D" #'compile-targets-list-describe)
    (keymap-set map "g" #'compile-targets-list-refresh)
    map)
  "Keymap for `compile-targets-list-mode'.")

(defconst compile-targets-list--column-width 32
  "Width reserved for the bounded columns of the target list.
`tabulated-list-mode' pads a cell to its column's width but does not
cut it, so a long value would push the columns to its right out of
line; the cells are truncated to this width instead.  The directory is
the last column and is therefore left whole, and `D' shows every value
in full.")

(defun compile-targets-list--cell (string width)
  "Return STRING cut to WIDTH columns, for use as a list cell."
  (if (<= (string-width string) width)
      string
    (truncate-string-to-width string width nil nil "…")))

(defun compile-targets-list--entries (targets)
  "Return `tabulated-list-entries' for TARGETS.
Each entry's id is the target struct itself, so the commands below find
the target at point without a side table to keep in sync."
  (let ((width compile-targets-list--column-width))
    (mapcar (lambda (target)
              (list target
                    (vector (compile-targets-list--cell
                             (compile-targets-target-key target) width)
                            (compile-targets-list--cell
                             (or (compile-targets-target-description target)
                                 "")
                             width)
                            (compile-targets-list--cell
                             (compile-targets--command-string target) width)
                            (abbreviate-file-name
                             (compile-targets-target-directory target)))))
            targets)))

(defun compile-targets-list--print (targets)
  "Fill the current list buffer with TARGETS."
  (setq tabulated-list-entries (compile-targets-list--entries targets))
  (tabulated-list-print t))

(defun compile-targets-list--revert ()
  "Rediscover the targets for the buffer being reverted.
Discovery starts at the buffer's `default-directory', which
`compile-targets-list--display' pins to the directory the listing was
made from, since the buffer itself visits no file."
  (compile-targets-list--print (compile-targets-discover default-directory)))

(defun compile-targets-list--target-at (&optional position)
  "Return the target on the line at POSITION, or nil.
POSITION defaults to point.  Anywhere that holds no entry -- the empty
listing, a blank line below the last one -- yields nil."
  (let ((target (tabulated-list-get-id position)))
    (when (compile-targets-target-p target)
      target)))

(defun compile-targets-list--require-target (&optional position)
  "Return the target on the line at POSITION, or signal a `user-error'."
  (or (compile-targets-list--target-at position)
      (user-error "No compile target on this line")))

;;;###autoload
(defun compile-targets-list-run (&optional position)
  "Run the compile target on the line at POSITION with `compile'.
POSITION defaults to point.  The command runs in the target's own
directory, exactly as it would from `compile-targets-run'."
  (interactive "d")
  (compile-targets--execute (compile-targets-list--require-target position)))

;;;###autoload
(defun compile-targets-list-describe (&optional position)
  "Describe the compile target on the line at POSITION.
POSITION defaults to point."
  (interactive "d")
  (compile-targets-describe-target
   (compile-targets-list--require-target position)))

;;;###autoload
(defun compile-targets-list-refresh ()
  "Redisplay the list, rediscovering the targets."
  (interactive)
  ;; Not `revert-buffer': Embark remaps that in a buffer it exported,
  ;; and a listing should show the project as it is now either way.
  (tabulated-list-revert))

(define-derived-mode compile-targets-list-mode tabulated-list-mode
  "Compile-Targets"
  "Major mode for browsing the compile targets of a project.
\\<compile-targets-list-mode-map>
Each line is one target, with the description its provider gave it, the
command as `compile' would receive it, and the directory it runs in.
\\[compile-targets-list-run] runs the target at point,
\\[compile-targets-list-refresh] rediscovers the targets, and
\\[compile-targets-list-describe] shows a target's full details."
  (setq tabulated-list-format
        (vector
         (list "Target" compile-targets-list--column-width t)
         (list "Description" compile-targets-list--column-width t)
         (list "Command" compile-targets-list--column-width t)
         (list "Directory" 0 t)))
  (setq tabulated-list-padding 2)
  (add-hook 'tabulated-list-revert-hook #'compile-targets-list--revert nil t)
  (tabulated-list-init-header))

(defun compile-targets-list--display (targets &optional directory)
  "Display TARGETS in a `compile-targets-list-mode' buffer.
DIRECTORY, which defaults to the caller's `default-directory', is where
refreshing rediscovers from; the targets themselves run in their own
directories, which the listing shows.  This is the entry point Embark's
exporter uses, and `compile-targets-list' is the interactive wrapper
around it."
  (let ((directory (file-name-as-directory
                    (expand-file-name (or directory default-directory))))
        (buffer (get-buffer-create "*Compile Targets*")))
    (with-current-buffer buffer
      (compile-targets-list-mode)
      (setq default-directory directory)
      (compile-targets-list--print targets))
    (pop-to-buffer buffer)))

;;;###autoload
(defun compile-targets-list ()
  "List the compile targets discoverable from the current buffer.
The listing follows the same discovery rule as `compile-targets-run',
and refreshing it rediscovers from the same directory."
  (interactive)
  (let* ((directory (compile-targets--start-directory))
         (targets (compile-targets-discover directory)))
    (unless targets
      (user-error "No compile targets found in %s" directory))
    (compile-targets-list--display targets directory)))

(provide 'compile-targets-list)
;;; compile-targets-list.el ends here
