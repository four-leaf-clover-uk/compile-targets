;;; compile-targets-go-task.el --- go-task targets for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

;; Author: four-leaf-clover-uk
;; URL: https://github.com/four-leaf-clover-uk/compile-targets
;; Keywords: tools, processes

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; Provider for the go-task runner (https://taskfile.dev).
;;
;; Tasks are read with `task --list-all --json', falling back to
;; parsing the human-readable `task --list-all' output when the
;; installed go-task version predates the JSON flag.  `--list-all'
;; rather than `--list' so tasks without a description are offered
;; too: hiding them would hide exactly the tasks nobody documents.
;; Namespaced tasks (`ns:sub') appear as their own targets, and
;; aliases are kept as metadata rather than as extra candidates.
;;
;; The key prefix is `task:', not `go-task:', so a candidate reads like
;; the command it runs while the provider keeps its own name.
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

;;; Code:

(require 'compile-targets)
(require 'dash)
(require 'json)
(require 'subr-x)

(defconst compile-targets-go-task--executable "task"
  "go-task executable used by the go-task provider.")

(defconst compile-targets-go-task--markers
  '("Taskfile.yml" "taskfile.yml" "Taskfile.yaml" "taskfile.yaml"
    "Taskfile.dist.yml" "taskfile.dist.yml"
    "Taskfile.dist.yaml" "taskfile.dist.yaml")
  "Configuration file names recognised by the go-task provider.
Listed in go-task's own precedence order, so a local file comes before
the `.dist' default it overrides.")

(defconst compile-targets-go-task--json-arguments '("--list-all" "--json")
  "Arguments asking go-task for every task as JSON.")

(defconst compile-targets-go-task--text-arguments '("--list-all")
  "Arguments asking go-task for every task as text.
Used when the installed version has no `--json' flag.")

;;; Reading the task list

(defun compile-targets-go-task--run (directory arguments)
  "Run go-task with ARGUMENTS in DIRECTORY and return its output.
Returns nil when the tool is missing or exits non-zero, which is how
`task --list --json' fails on versions that do not know the flag."
  (let ((result (compile-targets--process-output
                 compile-targets-go-task--executable
                 arguments
                 directory)))
    (when (and result (eql (car result) 0))
      (cdr result))))

(defun compile-targets-go-task--task-plist (task)
  "Return the plist describing TASK, one entry of the JSON task list.
TASK is a hash table of strings to values, as `json-parse-string'
returns.  The task's `task' field is the name that can be run; its
`name' field is the display label, which a Taskfile may set with
`label:'."
  (when (hash-table-p task)
    (when-let* ((name (or (gethash "task" task) (gethash "name" task))))
      (let ((description (gethash "desc" task)))
        (list :name (format "%s" name)
              :description (if (stringp description) description "")
              :aliases (append (gethash "aliases" task) nil))))))

(defun compile-targets-go-task--tasks-from-json (output)
  "Return the tasks parsed from the `task --list --json' OUTPUT.
Returns nil when OUTPUT is empty or is not the expected JSON, so the
text parser can take over."
  (when (and (stringp output)
             (not (string-empty-p (string-trim output))))
    (let ((config (condition-case nil
                      (json-parse-string output)
                    (error nil))))
      (when (hash-table-p config)
        (let ((tasks (gethash "tasks" config)))
          (when (vectorp tasks)
            (-keep #'compile-targets-go-task--task-plist
                   (append tasks nil))))))))

(defun compile-targets-go-task--task-from-line (line)
  "Return the plist describing the task on LINE, or nil.
LINE is one line of `task --list' output: `* name:' padded with at
least two spaces, then an optional description and an optional
`(aliases: a, b)' suffix.  A task name may itself contain colons, so
the name and the description are separated by the padding rather than
by the first colon."
  (when (string-match "\\`\\* \\(.*\\)\\'" line)
    (let* ((body (string-trim-right (match-string 1 line)))
           (aliases nil)
           (columns (and (string-match "\\`\\(\\S-+\\)\\s-\\{2,\\}\\(.*\\)\\'" body)
                         (cons (match-string 1 body) (match-string 2 body))))
           (name (string-remove-suffix ":" (if columns (car columns) body)))
           (description (if columns (cdr columns) "")))
      ;; go-task prints the aliases after the description.  The match
      ;; data is read before `split-string', which would clobber it.
      (when (string-match "\\s-+(aliases: \\(.*\\))\\'" description)
        (let ((end (match-beginning 0))
              (alias-text (match-string 1 description)))
          (setq aliases (split-string alias-text ",\\s-*" t))
          (setq description (string-trim-right (substring description 0 end)))))
      (unless (string-empty-p name)
        (list :name name :description description :aliases aliases)))))

(defun compile-targets-go-task--tasks-from-text (output)
  "Return the tasks parsed from the `task --list' OUTPUT.
Lines that do not describe a task -- the `Available tasks' header and
anything the tool prints around the list -- are ignored."
  (when (stringp output)
    (-keep #'compile-targets-go-task--task-from-line
           (split-string output "\n"))))

(defun compile-targets-go-task--tasks (directory)
  "Return the tasks configured in DIRECTORY as plists.
Each value has `:name', `:description' and `:aliases'.
Prefers `task --list-all --json', falling back to the human-readable
`task --list-all' output of go-task versions without the JSON flag."
  (or (compile-targets-go-task--tasks-from-json
       (compile-targets-go-task--run directory
                                     compile-targets-go-task--json-arguments))
      (compile-targets-go-task--tasks-from-text
       (compile-targets-go-task--run directory
                                     compile-targets-go-task--text-arguments))))

;;; Targets

(defun compile-targets-go-task--targets (directory)
  "Return the go-task targets for DIRECTORY.
DIRECTORY is the directory holding the Taskfile marker, which is where
each task runs: `task' searches upwards on its own, but the target
still says which Taskfile it belongs to."
  (--map (compile-targets-target-create
          :key (concat "task: " (plist-get it :name))
          :command (list compile-targets-go-task--executable
                         (plist-get it :name))
          :directory directory
          :provider 'go-task
          :description (plist-get it :description)
          :metadata (list :aliases (plist-get it :aliases)))
         (compile-targets-go-task--tasks directory)))

(compile-targets-register-provider
 'go-task
 :markers compile-targets-go-task--markers
 :documentation "go-task tasks from a Taskfile"
 :discover #'compile-targets-go-task--targets)

(provide 'compile-targets-go-task)
;;; compile-targets-go-task.el ends here
