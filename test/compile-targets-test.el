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

;;; Processes

(defconst compile-targets-test--emacs
  (expand-file-name invocation-name invocation-directory)
  "The Emacs binary running these tests, used as a harmless subprocess.
Tests may not invoke real tools, but the process helper itself is the
seam every provider relies on, so it is exercised against the one
executable that is guaranteed to be here.")

(ert-deftest compile-targets-process-output-returns-output-and-exit-status ()
  "A successful command yields its standard output and a zero exit code."
  (let ((result (compile-targets--process-output
                 compile-targets-test--emacs
                 '("-Q" "--batch" "--eval" "(princ \"hello\")"))))
    (should (consp result))
    (should (eql (car result) 0))
    (should (equal (cdr result) "hello"))))

(ert-deftest compile-targets-process-output-reports-a-non-zero-exit-status ()
  "A failing command is reported through the exit code, not signalled."
  (let ((result (compile-targets--process-output
                 compile-targets-test--emacs
                 '("-Q" "--batch" "--eval" "(kill-emacs 3)"))))
    (should (eql (car result) 3))))

(ert-deftest compile-targets-process-output-discards-standard-error ()
  "Only standard output is returned, so it stays parseable."
  (let ((result (compile-targets--process-output
                 compile-targets-test--emacs
                 '("-Q" "--batch" "--eval"
                   "(progn (message \"noise\") (princ \"out\"))"))))
    (should (equal (cdr result) "out"))))

(ert-deftest compile-targets-process-output-gives-up-on-a-timeout ()
  "A command that outlives the timeout returns nil instead of blocking."
  (let* ((compile-targets-process-timeout 0.3)
         (started (float-time))
         (result (compile-targets--process-output
                  compile-targets-test--emacs
                  '("-Q" "--batch" "--eval" "(sleep-for 30)"))))
    (should-not result)
    (should (< (- (float-time) started) 5))))

(ert-deftest compile-targets-process-output-returns-nil-for-a-missing-program ()
  "A tool that is not installed is not an error."
  (should-not (compile-targets--process-output
               "compile-targets-no-such-program" nil)))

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

;;; Project root

(ert-deftest compile-targets-default-project-root-detects-git-directory ()
  "A directory containing .git is its own project root."
  (compile-targets-test--with-temp-project
      ((".git/HEAD" . "ref: refs/heads/main\n"))
    (should (equal (compile-targets-default-project-root)
                   default-directory))))

;;; The discovery walk

(ert-deftest compile-targets-marker-directory-prefers-the-nearest-marker ()
  "A marker beside you shadows the one further up."
  (compile-targets-test--with-temp-project
      (("Taskfile.yml" . "version: '3'\n")
       ("sub/Taskfile.yml" . "version: '3'\n")
       ("sub/deep/notes.txt" . ""))
    (should (equal (compile-targets--marker-directory
                    (expand-file-name "sub/deep/" default-directory)
                    default-directory
                    '("Taskfile.yml"))
                   (expand-file-name "sub/" default-directory)))))

(ert-deftest compile-targets-marker-directory-walks-up-to-the-project-root ()
  "A marker at the project root is found from a nested directory, and the
project root itself counts as in scope."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n")
       ("sub/deep/notes.txt" . ""))
    (let ((root default-directory))
      (should (equal (compile-targets--marker-directory
                      (expand-file-name "sub/deep/" root)
                      root
                      '("flake.nix"))
                     root))
      (should (equal (compile-targets--marker-directory root root '("flake.nix"))
                     root)))))

(ert-deftest compile-targets-marker-directory-ignores-markers-above-the-root ()
  "A marker above the project root is not offered."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n")
       ("project/.git/HEAD" . "ref: refs/heads/main\n")
       ("project/deep/notes.txt" . ""))
    (let ((root (expand-file-name "project/" default-directory)))
      (should-not (compile-targets--marker-directory
                   (expand-file-name "deep/" root)
                   root
                   '("flake.nix"))))))

(ert-deftest compile-targets-marker-directory-searches-only-the-start-without-a-root ()
  "Without a project root the start directory is the whole scope."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n")
       ("scratch/notes.txt" . ""))
    (let ((scratch (expand-file-name "scratch/" default-directory)))
      (should-not (compile-targets--marker-directory
                   scratch nil '("flake.nix")))
      (should (equal (compile-targets--marker-directory
                      default-directory nil '("flake.nix"))
                     default-directory)))))

(ert-deftest compile-targets-start-directory-follows-the-buffer-file ()
  "Discovery starts at the file's directory, not at `default-directory'."
  (compile-targets-test--with-temp-project
      (("sub/notes.txt" . ""))
    (let ((file (expand-file-name "sub/notes.txt" default-directory))
          (default-directory temporary-file-directory))
      (with-temp-buffer
        (setq buffer-file-name file)
        (should (equal (compile-targets--start-directory)
                       (file-name-directory file))))
      (should (equal (compile-targets--start-directory)
                     (file-name-as-directory temporary-file-directory))))))

;;; Discovery

(ert-deftest compile-targets-discover-asks-one-directory-per-provider ()
  "Each provider is asked about its own nearest marker directory only."
  (compile-targets-test--with-temp-project
      ((".git/HEAD" . "ref: refs/heads/main\n")
       ("flake.nix" . "{}\n")
       ("prog1/taskfile.yaml" . "version: '3'\n")
       ("prog1/subprog1/taskfile.yaml" . "version: '3'\n")
       ("prog2/taskfile.yaml" . "version: '3'\n"))
    (let ((root default-directory)
          (compile-targets-providers nil)
          (asked nil))
      (compile-targets-register-provider
       'fake-nix
       :markers '("flake.nix")
       :discover (lambda (directory)
                   (push (cons 'fake-nix directory) asked)
                   (list (compile-targets-target-create
                          :key "fake-nix: flake check"
                          :command '("nix" "flake" "check")
                          :directory directory))))
      (compile-targets-register-provider
       'fake-task
       :markers '("taskfile.yaml")
       :discover (lambda (directory)
                   (push (cons 'fake-task directory) asked)
                   (list (compile-targets-target-create
                          :key "fake-task: test"
                          :command '("task" "test")
                          :directory directory))))
      (let ((compile-targets-enabled-providers '(fake-nix fake-task))
            (compile-targets-project-root-function (lambda (_directory) root)))
        (cl-letf (((symbol-function 'executable-find)
                   (lambda (&rest _) "/bin/fake")))
          (let ((targets (compile-targets-discover
                          (expand-file-name "prog1/subprog1/" root))))
            (should (equal (mapcar #'compile-targets-target-key targets)
                           '("fake-nix: flake check" "fake-task: test")))
            (should (= (length asked) 2))
            (should (member (cons 'fake-nix root) asked))
            (should (member (cons 'fake-task
                                  (expand-file-name "prog1/subprog1/" root))
                            asked))))))))

(ert-deftest compile-targets-discover-survives-a-failing-provider ()
  "A signalling provider contributes nothing, and a target without a
directory is pinned to the marker directory."
  (compile-targets-test--with-temp-project
      (("marker.txt" . ""))
    (let ((compile-targets-providers nil)
          (buffer-file-name nil))
      (compile-targets-register-provider
       'broken
       :markers '("marker.txt")
       :discover (lambda (_directory) (error "Provider exploded")))
      (compile-targets-register-provider
       'fine
       :markers '("marker.txt")
       :discover (lambda (_directory)
                   (list (compile-targets-target-create
                          :key "fine: run"
                          :command '("fine"))
                         nil)))
      (let ((compile-targets-enabled-providers '(broken fine)))
        (cl-letf (((symbol-function 'executable-find)
                   (lambda (&rest _) "/bin/fine")))
          (let ((targets (compile-targets-discover)))
            (should (equal (mapcar #'compile-targets-target-key targets)
                           '("fine: run")))
            (should (equal (compile-targets-target-directory (car targets))
                           default-directory))))))))

;;; Execution

(ert-deftest compile-targets-execute-compiles-in-the-target-directory ()
  "Execution binds the target's directory and records the command."
  (let* ((directory (file-name-as-directory
                     (make-temp-file "compile-targets-execute-" t)))
         (target (compile-targets-target-create
                  :key "nix: build .#emacs"
                  :command '("nix" "build" ".#emacs")
                  :directory directory
                  :provider 'nix))
         (compile-history nil)
         (compile-targets--last-target nil)
         recorded)
    (unwind-protect
        (cl-letf (((symbol-function 'compile)
                   (lambda (command &rest _)
                     (setq recorded (cons command default-directory)))))
          (compile-targets--execute target)
          (should (equal recorded (cons "nix build .#emacs" directory)))
          (should (equal compile-history '("nix build .#emacs")))
          (should (eq compile-targets--last-target target)))
      (delete-directory directory t))))

(ert-deftest compile-targets-rerun-last-reuses-the-original-directory ()
  "Re-running uses the directory the target was discovered in."
  (let* ((directory (file-name-as-directory
                     (make-temp-file "compile-targets-rerun-" t)))
         (target (compile-targets-target-create
                  :key "task: test"
                  :command '("task" "test")
                  :directory directory
                  :provider 'go-task))
         (compile-targets--last-target target)
         (compile-history nil)
         recorded)
    (unwind-protect
        (cl-letf (((symbol-function 'compile)
                   (lambda (command &rest _)
                     (setq recorded (cons command default-directory)))))
          (compile-targets-rerun-last)
          (should (equal recorded (cons "task test" directory))))
      (delete-directory directory t))))

(ert-deftest compile-targets-rerun-last-complains-before-anything-has-run ()
  "There is nothing to re-run until a target has been run once."
  (let ((compile-targets--last-target nil))
    (should-error (compile-targets-rerun-last) :type 'user-error)))

(provide 'compile-targets-test)
;;; compile-targets-test.el ends here
