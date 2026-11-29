;;; compile-targets-test.el --- Tests for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 fourleafclover

;; This file is not part of GNU Emacs.

;; Distributed under the MIT license; see the LICENSE file.

;;; Commentary:

;; ERT suite for compile-targets.
;;
;; Run it from the package root with `task test', or directly:
;;
;;   emacs -Q --batch -L . -L test -l ert \
;;     -l test/compile-targets-test.el -f ert-run-tests-batch-and-exit
;;
;; Tests must never invoke a real tool: providers are exercised through
;; fixtures and by stubbing `compile-targets--process-output'.

;;; Code:

(require 'ert)
(require 'compile-targets)

(defmacro compile-targets-test--with-temp-project (files &rest body)
  "Create a temporary directory containing FILES and evaluate BODY in it.
FILES is an alist of relative file name to file contents, given as a
literal (it is quoted by the macro).
BODY runs with `default-directory' set to the temporary directory."
  (declare (indent 1) (debug t))
  `(let ((dir (make-temp-file "compile-targets-test-" t))
         (files (quote ,files)))
     (unwind-protect
         (progn
           (dolist (file files)
             (let ((path (expand-file-name (car file) dir)))
               (make-directory (file-name-directory path) t)
               (with-temp-file path
                 (insert (cdr file)))))
           (let ((default-directory (file-name-as-directory dir)))
             ,@body))
       (delete-directory dir t))))

;;; Command strings

(ert-deftest compile-targets-command-string-passes-strings-through ()
  "A string command is used verbatim, shell syntax included."
  (let ((target (compile-targets-target-create
                 :command "nix flake check && echo done")))
    (should (equal (compile-targets--command-string target)
                   "nix flake check && echo done"))))

(ert-deftest compile-targets-command-string-keeps-safe-arguments-readable ()
  "Arguments that are safe for a POSIX shell are not escaped."
  (let ((target (compile-targets-target-create
                 :command '("nix" "build" ".#emacs" "--all-files" "ns:sub"))))
    (should (equal (compile-targets--command-string target)
                   "nix build .#emacs --all-files ns:sub"))))

(ert-deftest compile-targets-command-string-escapes-when-needed ()
  "Arguments with spaces, quotes or shell syntax are escaped."
  (let ((target (compile-targets-target-create
                 :command '("task" "my task" "" "#comment" "$HOME"))))
    (should (equal (compile-targets--command-string target)
                   "task my\\ task '' \\#comment \\$HOME"))))

;;; Provider registry

(ert-deftest compile-targets-register-provider-replaces-an-existing-one ()
  "Registering the same name twice keeps only the latest provider."
  (let ((compile-targets-providers nil))
    (compile-targets-register-provider 'demo :markers '("old") :discover #'ignore)
    (compile-targets-register-provider 'demo :markers '("new") :discover #'ignore)
    (should (= 1 (length compile-targets-providers)))
    (should (equal (compile-targets-provider-markers
                    (alist-get 'demo compile-targets-providers))
                   '("new")))))

(ert-deftest compile-targets-enabled-providers-omit-unavailable-and-unknown ()
  "Providers that are unknown or not installed are skipped."
  (let ((compile-targets-providers nil)
        (compile-targets-enabled-providers '(ghost real)))
    (compile-targets-register-provider 'real :markers '("M") :discover #'ignore)
    (cl-letf (((symbol-function 'executable-find)
               (lambda (command &rest _)
                 (and (equal command "real") "/bin/real"))))
      (should (equal (mapcar #'compile-targets-provider-name
                             (compile-targets--enabled-providers))
                     '(real))))))

(ert-deftest compile-targets-provider-files-register-themselves ()
  "Requiring a bundled provider registers it with its markers."
  (let ((compile-targets-providers nil))
    (require 'compile-targets-nix)
    (require 'compile-targets-pre-commit)
    (require 'compile-targets-go-task)
    (dolist (name '(nix pre-commit go-task))
      (should (alist-get name compile-targets-providers)))
    (should (equal (compile-targets-provider-markers
                    (alist-get 'nix compile-targets-providers))
                   '("flake.nix")))
    (let ((markers (compile-targets-provider-markers
                    (alist-get 'go-task compile-targets-providers))))
      (should (member "Taskfile.yml" markers))
      (should (member "taskfile.yaml" markers))
      (should (member "taskfile.dist.yaml" markers)))))

;;; Reading

(ert-deftest compile-targets-read-returns-the-chosen-target ()
  "The reader maps the chosen candidate back to its target struct."
  (let* ((target (compile-targets-target-create
                  :key "nix: build .#emacs"
                  :command '("nix" "build" ".#emacs")
                  :directory "/tmp/"
                  :provider 'nix
                  :description "Editor"))
         (candidate nil))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt collection &rest _)
                 (setq candidate (caar collection))
                 (caar collection))))
      (should (eq (compile-targets-read (list target)) target))
      (should (equal candidate "nix: build .#emacs")))))

;;; Annotations

(ert-deftest compile-targets-annotate-describes-known-candidates ()
  "Annotations resolve the session alist and stay quiet when unknown."
  (let* ((target (compile-targets-target-create
                  :key "task: test"
                  :command '("task" "test")
                  :directory "/tmp/"
                  :provider 'go-task
                  :description "Run the test suite"))
         (compile-targets--session (list (cons "task: test" target))))
    (should (equal (substring-no-properties
                    (compile-targets-annotate "task: test"))
                   "  Run the test suite"))
    (should (equal (substring-no-properties
                    (compile-targets-annotate-command "task: test"))
                   "  task test"))
    (should-not (compile-targets-annotate "unknown: candidate"))))

;;; Project root and discovery

(ert-deftest compile-targets-default-project-root-detects-git-directory ()
  "A directory containing .git is its own project root."
  (compile-targets-test--with-temp-project
      ((".git/HEAD" . "ref: refs/heads/main\n"))
    (should (equal (compile-targets-default-project-root)
                   default-directory))))

(ert-deftest compile-targets-discover-is-not-implemented-yet ()
  "P0: discovery returns no targets."
  (should-not (compile-targets-discover temporary-file-directory)))

(provide 'compile-targets-test)
;;; compile-targets-test.el ends here
