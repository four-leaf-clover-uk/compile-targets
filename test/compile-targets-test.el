;;; compile-targets-test.el --- Tests for compile-targets  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 four-leaf-clover-uk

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
(require 'cl-lib)
(require 'compile-targets)
;; The providers are loaded on demand in normal use; the tests exercise
;; their functions directly.
(require 'compile-targets-nix)
(require 'compile-targets-pre-commit)
(require 'compile-targets-go-task)
(require 'compile-targets-make)
;; Likewise the list buffer, which is an autoloaded entry point, and the
;; Embark integration, which the core loads only when Embark is present.
(require 'compile-targets-list)
(require 'compile-targets-embark)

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
  "Loading a bundled provider registers it with its markers.
The files are loaded again rather than required, so the test does not
depend on no other test having loaded them already."
  (let ((compile-targets-providers nil))
    (dolist (file '("compile-targets-nix" "compile-targets-pre-commit"
                    "compile-targets-go-task" "compile-targets-make"))
      (load file nil t))
    (dolist (name '(nix pre-commit go-task make))
      (should (alist-get name compile-targets-providers)))
    (should (equal (compile-targets-provider-markers
                    (alist-get 'nix compile-targets-providers))
                   '("flake.nix")))
    (should (equal (compile-targets-provider-markers
                    (alist-get 'make compile-targets-providers))
                   '("GNUmakefile" "Makefile" "makefile")))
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

(ert-deftest compile-targets-candidate-carries-its-target ()
  "A candidate is the target's key with the target on its text property.
That property is what keeps a target resolvable in an Embark collect
buffer, long after the session that produced it is gone."
  (let* ((target (compile-targets-target-create
                  :key "nix: build .#emacs"
                  :command '("nix" "build" ".#emacs")
                  :directory "/tmp/"
                  :provider 'nix))
         (candidate (compile-targets--candidate target)))
    (should (equal candidate "nix: build .#emacs"))
    (should (eq (compile-targets--session-target candidate) target))
    (should-not (compile-targets--session-target
                 (substring-no-properties candidate)))))

(ert-deftest compile-targets-read-resolves-a-candidate-the-user-typed ()
  "A candidate that came back without its property still resolves.
A completion UI that returns what the user typed hands back a bare
string, which is what the session alist is for."
  (let ((target (compile-targets-target-create
                 :key "nix: build .#emacs"
                 :command '("nix" "build" ".#emacs")
                 :directory "/tmp/"
                 :provider 'nix)))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _) "nix: build .#emacs")))
      (should (eq (compile-targets-read (list target)) target)))))

(ert-deftest compile-targets-session-outlives-the-prompt ()
  "Candidates still resolve after `completing-read' has returned.
Embark quits the minibuffer before it runs an action
\(`embark-quit-after-action' defaults to t), so a session bound around
the prompt would already be gone when the action resolves its
candidate."
  (let ((target (compile-targets-target-create
                 :key "nix: build .#emacs"
                 :command '("nix" "build" ".#emacs")
                 :directory "/tmp/"
                 :provider 'nix)))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _) "nix: build .#emacs")))
      (should (eq (compile-targets-read (list target)) target)))
    (should (eq (compile-targets--session-target "nix: build .#emacs")
                target))))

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

;;; Describing

(ert-deftest compile-targets-describe-target-spells-everything-out ()
  "The describe buffer shows the command, the directory and the metadata."
  (let ((target (compile-targets-target-create
                 :key "go-task: test"
                 :command '("task" "test")
                 :directory "/tmp/"
                 :provider 'go-task
                 :description "Run the test suite"
                 :metadata '(:aliases ("t")))))
    (unwind-protect
        (progn
          (compile-targets-describe-target target)
          (with-current-buffer "*Compile Target*"
            (let ((text (buffer-string)))
              (should (string-match-p "go-task: test" text))
              (should (string-match-p "task test" text))
              (should (string-match-p "/tmp/" text))
              (should (string-match-p "Run the test suite" text))
              (should (string-match-p "aliases: +(\"t\")" text)))))
      (when (get-buffer "*Compile Target*")
        (kill-buffer "*Compile Target*")))))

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

;;; The list buffer

(defun compile-targets-test--make-target (key command &optional directory)
  "Return a target with KEY, COMMAND and DIRECTORY.
DIRECTORY defaults to \"/tmp/\", a directory no test writes to.  The
provider is `demo' and the description matches the key, so a listing
test can tell the columns apart."
  (compile-targets-target-create
   :key key
   :command command
   :directory (or directory "/tmp/")
   :provider 'demo
   :description (concat "About " key)))

(defun compile-targets-test--list-buffer (targets &optional directory)
  "Return a `compile-targets-list-mode' buffer showing TARGETS.
DIRECTORY, when given, becomes the buffer's `default-directory', which
is where refreshing rediscovers from."
  (let ((buffer (generate-new-buffer " *compile-targets-test-list*")))
    (with-current-buffer buffer
      (compile-targets-list-mode)
      (when directory
        (setq default-directory directory))
      (compile-targets-list--print targets))
    buffer))

(ert-deftest compile-targets-list-shows-each-targets-own-data ()
  "A row carries the key, the description, the command and the directory.
The entry id is the target struct, which is what the commands on the row
act on."
  (let* ((directory (file-name-as-directory
                     (make-temp-file "compile-targets-list-" t)))
         (target (compile-targets-test--make-target
                  "make: check" '("make" "check") directory))
         buffer)
    (unwind-protect
        (progn
          (setq buffer (compile-targets-test--list-buffer (list target)))
          (with-current-buffer buffer
            (should (derived-mode-p 'compile-targets-list-mode))
            (should (equal (mapcar #'car tabulated-list-entries)
                           (list target)))
            (let ((cells (cadr (car tabulated-list-entries))))
              (should (equal (aref cells 0) "make: check"))
              (should (equal (aref cells 1) "About make: check"))
              (should (equal (aref cells 2) "make check"))
              (should (equal (aref cells 3)
                             (abbreviate-file-name directory))))))
      (when (buffer-live-p buffer)
        (kill-buffer buffer))
      (delete-directory directory t))))

(ert-deftest compile-targets-list-truncates-long-cells ()
  "A long value is cut to its column, so the columns stay lined up.
The full value is still one `D' away."
  (let* ((target (compile-targets-target-create
                  :key (make-string 80 ?k)
                  :command (list (make-string 80 ?c))
                  :directory "/tmp/"
                  :provider 'demo
                  :description (make-string 80 ?d)))
         (cells (cadr (car (compile-targets-list--entries (list target))))))
    (dolist (index '(0 1 2))
      (should (= (string-width (aref cells index))
                 compile-targets-list--column-width))
      (should (string-suffix-p "…" (aref cells index))))
    (should (equal (aref cells 3) "/tmp/"))))

(ert-deftest compile-targets-list-run-runs-the-target-at-point ()
  "The row under point is handed to the ordinary execution path."
  (let* ((target (compile-targets-test--make-target
                  "demo: test" '("demo" "test")))
         (buffer (compile-targets-test--list-buffer (list target)))
         executed)
    (unwind-protect
        (with-current-buffer buffer
          (goto-char (point-min))
          (search-forward "demo: test")
          (cl-letf (((symbol-function 'compile-targets--execute)
                     (lambda (target) (setq executed target))))
            (compile-targets-list-run))
          (should (eq executed target)))
      (kill-buffer buffer))))

(ert-deftest compile-targets-list-run-complains-when-the-line-has-no-target ()
  "A listing with nothing in it says so instead of compiling nil."
  (let ((buffer (compile-targets-test--list-buffer nil)))
    (unwind-protect
        (with-current-buffer buffer
          (goto-char (point-min))
          (should-error (compile-targets-list-run) :type 'user-error))
      (kill-buffer buffer))))

(ert-deftest compile-targets-list-refresh-rediscovers-from-its-directory ()
  "Refreshing asks discovery about the directory the listing came from,
not about the buffer, which visits no file."
  (compile-targets-test--with-temp-project
      (("notes.txt" . ""))
    (let* ((stale (compile-targets-test--make-target
                   "demo: old" '("demo" "old")))
           (fresh (compile-targets-test--make-target
                   "demo: new" '("demo" "new")))
           (buffer (compile-targets-test--list-buffer
                    (list stale) default-directory))
           asked)
      (unwind-protect
          (with-current-buffer buffer
            (cl-letf (((symbol-function 'compile-targets-discover)
                       (lambda (&optional directory)
                         (setq asked directory)
                         (list fresh))))
              (compile-targets-list-refresh))
            (should (equal asked default-directory))
            (should (equal (mapcar #'car tabulated-list-entries)
                           (list fresh))))
        (kill-buffer buffer)))))

(ert-deftest compile-targets-list-shows-what-discovery-found ()
  "The command lists the targets of the current context."
  (let ((target (compile-targets-test--make-target
                 "demo: test" '("demo" "test"))))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'compile-targets-discover)
                     (lambda (&optional _directory) (list target))))
            (compile-targets-list))
          (with-current-buffer "*Compile Targets*"
            (should (equal (mapcar #'car tabulated-list-entries)
                           (list target)))))
      (when (get-buffer "*Compile Targets*")
        (kill-buffer "*Compile Targets*")))))

(ert-deftest compile-targets-list-complains-when-nothing-is-found ()
  "An empty discovery is a `user-error', as it is for `compile-targets-run'."
  (cl-letf (((symbol-function 'compile-targets-discover)
             (lambda (&optional _directory) nil)))
    (should-error (compile-targets-list) :type 'user-error)))

;;; Embark

(ert-deftest compile-targets-embark-setup-registers-the-target-type ()
  "Setup adds the actions, the exporter, the default action and the finder.
It is idempotent, so it does not matter whether Embark was loaded before
`compile-targets' or after it."
  (skip-unless (require 'embark nil t))
  (compile-targets-embark-setup)
  (compile-targets-embark-setup)
  (should (equal (alist-get 'compile-target embark-keymap-alist)
                 '(compile-targets-embark-keymap)))
  (should (eq (alist-get 'compile-target embark-exporters-alist)
              'compile-targets-embark-export))
  (should (eq (alist-get 'compile-target embark-default-action-overrides)
              'compile-targets-embark-run))
  (should (= 1 (cl-count 'compile-targets-embark-target-at-point
                         embark-target-finders)))
  (should (eq (keymap-lookup compile-targets-embark-keymap "RET")
              'compile-targets-embark-run))
  (should (eq (keymap-lookup compile-targets-embark-keymap "e")
              'compile-targets-embark-edit-and-run))
  (should (eq (keymap-parent compile-targets-embark-keymap)
              embark-general-map)))

(ert-deftest compile-targets-embark-export-produces-the-list-buffer ()
  "Exporting candidates yields the same buffer the list command does.
Candidates that no longer resolve to a target are dropped instead of
producing a line that cannot be run."
  (skip-unless (require 'embark nil t))
  (let ((target (compile-targets-test--make-target
                 "demo: build" '("demo" "build"))))
    (unwind-protect
        (progn
          (compile-targets-embark-export
           (list (compile-targets--candidate target) "gone: no such target"))
          (with-current-buffer "*Compile Targets*"
            (should (derived-mode-p 'compile-targets-list-mode))
            (should (equal (mapcar #'car tabulated-list-entries)
                           (list target)))))
      (when (get-buffer "*Compile Targets*")
        (kill-buffer "*Compile Targets*")))))

(ert-deftest compile-targets-embark-finds-the-target-on-a-list-line ()
  "The finder turns the row under point back into a `compile-target'."
  (let* ((target (compile-targets-test--make-target
                  "demo: test" '("demo" "test")))
         (buffer (compile-targets-test--list-buffer (list target))))
    (unwind-protect
        (with-current-buffer buffer
          (goto-char (point-min))
          (search-forward "demo: test")
          (let ((found (compile-targets-embark-target-at-point)))
            (should (eq (car found) 'compile-target))
            (should (eq (compile-targets--session-target (cdr found)) target))))
      (kill-buffer buffer))))

(ert-deftest compile-targets-embark-actions-use-a-target-without-running-it ()
  "Insert and copy work off the candidate's property alone.
No completion session is bound here, which is the collect-buffer case."
  (let ((compile-targets--session nil)
        (candidate (compile-targets--candidate
                    (compile-targets-test--make-target
                     "demo: test" '("demo" "test")))))
    (with-temp-buffer
      (compile-targets-embark-insert candidate)
      (should (equal (buffer-string) "demo test")))
    (let ((kill-ring nil))
      (compile-targets-embark-copy candidate)
      (should (equal (car kill-ring) "demo test")))))

(ert-deftest compile-targets-embark-actions-work-after-the-prompt-is-gone ()
  "Embark quits the minibuffer before it runs an action.
What the action receives is a bare candidate string, so the session has
to outlive the prompt for `i', `w' and the rest to find the target."
  (let ((target (compile-targets-test--make-target
                 "demo: test" '("demo" "test"))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _) "demo: test")))
      (compile-targets-read (list target)))
    (with-temp-buffer
      (compile-targets-embark-insert "demo: test")
      (should (equal (buffer-string) "demo test")))))

(ert-deftest compile-targets-embark-edit-and-run-runs-the-edited-command ()
  "Editing the command changes what runs, not the target it came from."
  (let* ((directory (file-name-as-directory
                     (make-temp-file "compile-targets-embark-edit-" t)))
         (target (compile-targets-target-create
                  :key "demo: test" :command '("demo" "test")
                  :directory directory :provider 'demo
                  :description "A demo target" :metadata '(:foo "bar")))
         (candidate (compile-targets--candidate target))
         (compile-history nil)
         recorded)
    (unwind-protect
        (cl-letf (((symbol-function 'read-string)
                   (lambda (&rest _) "demo test --extra"))
                  ((symbol-function 'compile)
                   (lambda (command &rest _)
                     (setq recorded (cons command default-directory)))))
          (compile-targets-embark-edit-and-run candidate)
          (should (equal recorded (cons "demo test --extra" directory)))
          ;; The original target is untouched.
          (should (equal (compile-targets-target-command target)
                         '("demo" "test"))))
      (delete-directory directory t))))

;;; Provider test helpers

(defvar compile-targets-test--calls nil
  "Calls the stubbed `compile-targets--process-output' received, newest first.")

(defvar compile-targets-test--output nil
  "The (EXIT-CODE . STDOUT) pair the stubbed process helper returns.")

(defmacro compile-targets-test--with-process-output (output &rest body)
  "Evaluate BODY with the process helper stubbed to return OUTPUT.
OUTPUT is either an (EXIT-CODE . STDOUT) pair that every call returns,
or a function called with (PROGRAM ARGS DIRECTORY) for calls that
differ.  Each call is recorded in `compile-targets-test--calls' as
\(PROGRAM ARGS DIRECTORY), newest first."
  (declare (indent 1) (debug t))
  `(let ((compile-targets-test--calls nil)
         (compile-targets-test--output ,output))
     (cl-letf (((symbol-function 'compile-targets--process-output)
                (lambda (program args &optional directory)
                  (push (list program args directory) compile-targets-test--calls)
                  (if (functionp compile-targets-test--output)
                      (funcall compile-targets-test--output
                               program args directory)
                    compile-targets-test--output))))
       ,@body)))

(defun compile-targets-test--keys (targets)
  "Return the keys of TARGETS in order."
  (mapcar #'compile-targets-target-key targets))

(defun compile-targets-test--sorted-keys (targets)
  "Return the keys of TARGETS sorted, so tests ignore provider order."
  (sort (compile-targets-test--keys targets) #'string<))

(defun compile-targets-test--target-with-key (targets key)
  "Return the target in TARGETS whose key is KEY."
  (seq-find (lambda (target) (equal (compile-targets-target-key target) key))
            targets))

(defun compile-targets-test--command (targets key)
  "Return the shell command of the target in TARGETS whose key is KEY."
  (let ((target (compile-targets-test--target-with-key targets key)))
    (should target)
    (compile-targets--command-string target)))

(defun compile-targets-test--write-pre-commit-config ()
  "Write the shared pre-commit configuration into the current directory.
The fixture macro quotes its file alist, so a fixture defined as a
constant has to be written by hand."
  (with-temp-file (expand-file-name ".pre-commit-config.yaml"
                                    default-directory)
    (insert compile-targets-test--pre-commit-config)))

;;; The nix provider

(defconst compile-targets-test--flake-show-json
  (string-join
   '("{"
     "  \"packages\": {"
     "    \"x86_64-linux\": {"
     "      \"emacs\": {\"type\": \"derivation\", \"name\": \"emacs-31.1\","
     "                 \"description\": \"Extensible text editor\"},"
     "      \"default\": {\"type\": \"derivation\", \"name\": \"emacs-31.1\"}"
     "    },"
     "    \"aarch64-linux\": {\"emacs\": {}, \"default\": {}}"
     "  },"
     "  \"apps\": {"
     "    \"x86_64-linux\": {\"default\": {\"type\": \"app\", \"name\": \"default\"}},"
     "    \"aarch64-linux\": {}"
     "  },"
     "  \"devShells\": {"
     "    \"x86_64-linux\": {\"default\": {\"type\": \"derivation\","
     "                               \"name\": \"nix-shell\"}}"
     "  },"
     "  \"checks\": {"
     "    \"x86_64-linux\": {\"tests\": {\"type\": \"derivation\","
     "                              \"name\": \"compile-targets-tests\","
     "                              \"description\": \"\"}},"
     "    \"aarch64-linux\": {\"tests\": {}}"
     "  },"
     "  \"formatter\": {\"x86_64-linux\": {\"type\": \"derivation\", \"name\": \"nixfmt\"}},"
     "  \"overlays\": {\"default\": {\"type\": \"nixpkgs-overlay\"}},"
     "  \"nixosConfigurations\": {\"host\": {\"type\": \"nixos-configuration\"}},"
     "  \"homeConfigurations\": {\"type\": \"unknown\"}"
     "}")
   "\n")
  "Fixture shaped like `nix flake show --json' on Nix 2.35.
Every system is listed, but only the evaluated one carries a `type'
and the others are empty objects.  `formatter' and `overlays' are in
the fixture because they are real outputs the provider does not wish to
offer, and `homeConfigurations' because nix collapses an output it does
not know into one untyped entry, hiding the configuration names.")

(defconst compile-targets-test--home-configuration-names "[\"alice\",\"bob\"]"
  "What `nix eval .#homeConfigurations --apply builtins.attrNames' prints.")

(defun compile-targets-test--flake-responder (program args _directory)
  "Return the output the fake nix prints for ARGS.
Serves both the `flake show --json' call and the `nix eval' call the
home-manager output needs."
  (should (equal program "nix"))
  (if (member "--apply" args)
      (cons 0 compile-targets-test--home-configuration-names)
    (cons 0 compile-targets-test--flake-show-json)))

(ert-deftest compile-targets-nix-derives-targets-from-the-flake-outputs ()
  "Flake outputs become build, run, develop, check and configuration targets."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n"))
    (compile-targets-test--with-process-output
        #'compile-targets-test--flake-responder
      (let ((targets (compile-targets-nix--targets default-directory)))
        (should (equal (compile-targets-test--sorted-keys targets)
                       (sort '("nix: flake check"
                               "nix: build .#checks.x86_64-linux.tests"
                               "nix: build .#emacs"
                               "nix: run .#emacs"
                               "nix: build .#default"
                               "nix: run .#default"
                               "nix: develop .#default"
                               "nix: build .#nixosConfigurations.host"
                               "nix: build .#homeConfigurations.alice"
                               "nix: build .#homeConfigurations.bob")
                             #'string<)))
        ;; One `nix flake show' for the whole flake, plus the one
        ;; `nix eval' that names the home-manager configurations nix
        ;; cannot describe itself.
        (should (equal (reverse compile-targets-test--calls)
                       (list (list "nix" '("flake" "show" "--json")
                                   default-directory)
                             (list "nix" '("eval" "--json" ".#homeConfigurations"
                                           "--apply" "builtins.attrNames")
                                   default-directory))))
        ;; The generated commands.
        (should (equal (compile-targets-test--command targets "nix: flake check")
                       "nix flake check"))
        (should (equal (compile-targets-test--command targets "nix: build .#emacs")
                       "nix build .#emacs"))
        (should (equal (compile-targets-test--command targets "nix: run .#emacs")
                       "nix run .#emacs"))
        (should (equal (compile-targets-test--command targets "nix: run .#default")
                       "nix run .#default"))
        (should (equal (compile-targets-test--command targets "nix: develop .#default")
                       "nix develop .#default --command true"))
        (should (equal (compile-targets-test--command
                        targets "nix: build .#checks.x86_64-linux.tests")
                       "nix build .#checks.x86_64-linux.tests"))
        (should (equal (compile-targets-test--command
                        targets "nix: build .#nixosConfigurations.host")
                       "nix build .#nixosConfigurations.host.config.system.build.toplevel"))
        (should (equal (compile-targets-test--command
                        targets "nix: build .#homeConfigurations.alice")
                       "nix build .#homeConfigurations.alice.activationPackage"))
        ;; Descriptions come from the flake, and stay quiet when it has
        ;; none.
        (should (equal (compile-targets-target-description
                        (compile-targets-test--target-with-key
                         targets "nix: build .#emacs"))
                       "Extensible text editor"))
        (should (equal (compile-targets-target-description
                        (compile-targets-test--target-with-key
                         targets "nix: build .#checks.x86_64-linux.tests"))
                       ""))
        ;; Every target runs in the flake's directory.
        (dolist (target targets)
          (should (equal (compile-targets-target-directory target)
                         default-directory))
          (should (eq (compile-targets-target-provider target) 'nix)))))))

(ert-deftest compile-targets-nix-keeps-one-target-per-package ()
  "A package reported for two systems is offered once, without a system."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n"))
    (let ((json (string-join
                 '("{\"packages\": {"
                   "  \"x86_64-linux\": {\"emacs\": {\"type\": \"derivation\"}},"
                   "  \"aarch64-linux\": {\"emacs\": {\"type\": \"derivation\"}}}}")
                 "\n")))
      (compile-targets-test--with-process-output (cons 0 json)
        (should (equal (compile-targets-test--keys
                        (compile-targets-nix--targets default-directory))
                       '("nix: flake check" "nix: build .#emacs" "nix: run .#emacs")))))))

(ert-deftest compile-targets-nix-offers-flake-check-when-show-fails ()
  "A flake that cannot be shown still gets `nix flake check'."
  (compile-targets-test--with-temp-project
      (("flake.nix" . "{}\n"))
    (dolist (output (list (cons 1 "")
                          (cons 0 "error: not json")
                          (cons 0 "")
                          nil))
      (compile-targets-test--with-process-output output
        (should (equal (compile-targets-test--keys
                        (compile-targets-nix--targets default-directory))
                       '("nix: flake check")))))))

;;; The pre-commit provider

(defconst compile-targets-test--pre-commit-config
  (string-join
   '("default_stages: [pre-commit]"
     "repos:"
     "  - repo: https://github.com/pre-commit/pre-commit-hooks"
     "    rev: v4.6.0"
     "    hooks:"
     "      - id: trailing-whitespace"
     "      -   id: end-of-file-fixer"
     "          name: fix end of files"
     "  - repo: local"
     "    hooks:"
     "      - id: \"ruff\""
     "        files: ^.*\\.py$"
     "      - id: 'mypy'"
     "  - repo: local"
     "    hooks:"
     "      - id: trailing-whitespace"
     "not_a_hook:"
     "  id: outside-a-hooks-block")
   "\n")
  "A `.pre-commit-config.yaml' exercising the shapes both readers meet.
It has quoted ids, a `-   id:' item, a repeated id, a `name:' that the
line-based scan ignores, and an `id:' outside every `hooks:' block.")

(ert-deftest compile-targets-pre-commit-scans-hook-ids-from-the-config ()
  "The line-based reader finds hook ids and nothing else.
It is the fallback for a machine without `yaml.el', so it reads `id:'
entries inside `hooks:' blocks only, in file order.  The repeated id is
returned twice: removing it belongs to
`compile-targets-pre-commit--hooks', which both readers share."
  (should (equal (mapcar (lambda (hook) (plist-get hook :id))
                         (compile-targets-pre-commit--hooks-from-text
                          compile-targets-test--pre-commit-config))
                 '("trailing-whitespace" "end-of-file-fixer" "ruff" "mypy"
                   "trailing-whitespace"))))

(ert-deftest compile-targets-pre-commit-reads-hook-names-with-yaml ()
  "With `yaml.el', a hook's `name:' becomes the target's description.
The fixture is the shape `yaml-parse-string' returns in alist mode:
symbol keys and sequences as vectors, so the parser is exercised even
where `yaml.el' is not installed."
  (let ((parsed '((default_stages . ["pre-commit"])
                  (repos . [((rev . "v4.6.0")
                             (repo . "https://github.com/pre-commit/pre-commit-hooks")
                             (hooks . [((id . "trailing-whitespace"))
                                       ((name . "fix end of files")
                                        (id . "end-of-file-fixer"))]))
                            ((repo . "local")
                             (hooks . [((name . "ruff (linter)")
                                        (entry . "ruff")
                                        (id . "ruff"))
                                       ((id . "ruff-format"))]))]))))
    (cl-letf (((symbol-function 'yaml-parse-string)
               (lambda (&rest _) parsed)))
      (should (equal (compile-targets-pre-commit--hooks-from-yaml "ignored")
                     '((:id "trailing-whitespace" :name nil)
                       (:id "end-of-file-fixer" :name "fix end of files")
                       (:id "ruff" :name "ruff (linter)")
                       (:id "ruff-format" :name nil)))))))

(ert-deftest compile-targets-pre-commit-falls-back-when-yaml-cannot-parse ()
  "YAML that cannot be read or interpreted leaves hooks to the line scan."
  (cl-letf (((symbol-function 'yaml-parse-string)
             (lambda (&rest _) (error "invalid YAML"))))
    (should-not (compile-targets-pre-commit--hooks-from-yaml "anything")))
  ;; Parseable YAML of the wrong shape must not escape as an error
  ;; either, or the whole provider would contribute nothing.
  (cl-letf (((symbol-function 'yaml-parse-string)
             (lambda (&rest _) '((repos . [((hooks . "not a list"))])))))
    (should-not (compile-targets-pre-commit--hooks-from-yaml "anything"))))

(ert-deftest compile-targets-pre-commit-offers-aggregate-and-hook-targets ()
  "The two aggregate runs come first, then one target per hook.
Every target runs in the directory holding the configuration, because
`pre-commit' never looks for one above it."
  (compile-targets-test--with-temp-project
      (("notes.txt" . ""))
    (compile-targets-test--write-pre-commit-config)
    (let ((targets (compile-targets-pre-commit--targets default-directory)))
      (should (equal (compile-targets-test--keys targets)
                     '("pre-commit: run"
                       "pre-commit: run --all-files"
                       "pre-commit: trailing-whitespace"
                       "pre-commit: end-of-file-fixer"
                       "pre-commit: ruff"
                       "pre-commit: mypy")))
      (should (equal (compile-targets-test--command targets "pre-commit: run")
                     "pre-commit run"))
      (should (equal (compile-targets-test--command
                      targets "pre-commit: run --all-files")
                     "pre-commit run --all-files"))
      (should (equal (compile-targets-test--command targets "pre-commit: ruff")
                     "pre-commit run ruff"))
      (dolist (target targets)
        (should (equal (compile-targets-target-directory target)
                       default-directory))
        (should (eq (compile-targets-target-provider target) 'pre-commit))))))

(ert-deftest compile-targets-pre-commit-still-offers-the-aggregates-without-a-config ()
  "With no readable configuration, only the aggregate runs remain."
  (compile-targets-test--with-temp-project
      (("notes.txt" . ""))
    (should (equal (compile-targets-test--keys
                    (compile-targets-pre-commit--targets default-directory))
                   '("pre-commit: run" "pre-commit: run --all-files")))))

;;; The go-task provider

(defconst compile-targets-test--go-task-json
  (string-join
   '("{\"tasks\": ["
     "  {\"name\": \"build\", \"task\": \"build\", \"desc\": \"Build everything\","
     "   \"aliases\": [\"b\", \"build-all\"], \"up_to_date\": false},"
     "  {\"name\": \"pretty label\", \"task\": \"real-name\", \"desc\": \"Has a label\","
     "   \"aliases\": []},"
     "  {\"name\": \"ns:deploy\", \"task\": \"ns:deploy\", \"desc\": \"\", \"aliases\": []}"
     "],"
     " \"location\": \"/project/Taskfile.yaml\"}")
   "\n")
  "Captured `task --list-all --json' output from go-task 3.53.1.
A task with a `label:' reports the label as `name' and the runnable
name as `task', which is why the provider uses the latter.")

(defconst compile-targets-test--go-task-text
  (string-join
   (list "task: Available tasks for this project:"
         "* build:           Build everything      (aliases: b, build-all)"
         ;; go-task pads the name column, so a task without a
         ;; description is followed by spaces and nothing else.
         (concat "* internal:" (make-string 8 ?\s))
         "* ns:deploy:       Deploy the namespace")
   "\n")
  "Captured `task --list-all' output from go-task 3.53.1.")

(ert-deftest compile-targets-go-task-parses-the-json-task-list ()
  "The JSON list yields the runnable name, description and aliases."
  (let ((tasks (compile-targets-go-task--tasks-from-json
                compile-targets-test--go-task-json)))
    (should (equal (mapcar (lambda (task) (plist-get task :name)) tasks)
                   '("build" "real-name" "ns:deploy")))
    (should (equal (mapcar (lambda (task) (plist-get task :description)) tasks)
                   '("Build everything" "Has a label" "")))
    (should (equal (plist-get (car tasks) :aliases) '("b" "build-all")))
    (should (equal (plist-get (nth 2 tasks) :aliases) nil))))

(ert-deftest compile-targets-go-task-ignores-a-json-output-it-cannot-use ()
  "Empty output, other JSON and nonsense all mean \"fall back to text\"."
  (dolist (output (list "" "not json" "{}" "{\"tasks\": {}}" nil))
    (should-not (compile-targets-go-task--tasks-from-json output))))

(ert-deftest compile-targets-go-task-parses-the-text-task-list ()
  "The text list yields names with colons, descriptions and aliases."
  (let ((tasks (compile-targets-go-task--tasks-from-text
                compile-targets-test--go-task-text)))
    (should (equal (mapcar (lambda (task) (plist-get task :name)) tasks)
                   '("build" "internal" "ns:deploy")))
    (should (equal (mapcar (lambda (task) (plist-get task :description)) tasks)
                   '("Build everything" "" "Deploy the namespace")))
    (should (equal (plist-get (car tasks) :aliases) '("b" "build-all")))))

(ert-deftest compile-targets-go-task-falls-back-to-the-text-list ()
  "go-task without the `--json' flag still yields targets.
The JSON call fails with go-task's unsupported-flag status, and the
text call is made with the same `--list-all' scope."
  (compile-targets-test--with-temp-project
      (("taskfile.dist.yaml" . "version: '3'\n"))
    (cl-letf (((symbol-function 'compile-targets--process-output)
               (lambda (_program args &optional _directory)
                 (if (member "--json" args)
                     (cons 100 "")
                   (cons 0 compile-targets-test--go-task-text)))))
      (should (equal (compile-targets-test--keys
                      (compile-targets-go-task--targets default-directory))
                     '("task: build" "task: internal" "task: ns:deploy"))))))

(ert-deftest compile-targets-go-task-runs-tasks-in-the-marker-directory ()
  "Each task becomes `task <name>', run where the Taskfile was found."
  (compile-targets-test--with-temp-project
      (("taskfile.dist.yaml" . "version: '3'\n"))
    (compile-targets-test--with-process-output
        (cons 0 compile-targets-test--go-task-json)
      (let ((targets (compile-targets-go-task--targets default-directory)))
        (should (equal compile-targets-test--calls
                       (list (list "task" '("--list-all" "--json")
                                   default-directory))))
        (should (equal (compile-targets-test--keys targets)
                       '("task: build" "task: real-name" "task: ns:deploy")))
        (should (equal (compile-targets-test--command targets "task: build")
                       "task build"))
        (should (equal (compile-targets-target-metadata
                        (compile-targets-test--target-with-key
                         targets "task: build"))
                       '(:aliases ("b" "build-all"))))
        (dolist (target targets)
          (should (equal (compile-targets-target-directory target)
                         default-directory))
          (should (eq (compile-targets-target-provider target) 'go-task)))))))

;;; The make provider

(defconst compile-targets-test--makefile
  (string-join
   '(".DEFAULT_GOAL := help"
     "VERSION = 1.2.3"
     "PATH = /bin:/usr/bin"
     ".PHONY: help test lint"
     ""
     "help: ## Show this help"
     "\t@echo help"
     ""
     "test:"
     "\t./run.sh"
     ""
     "# a plain comment, which is not a target either"
     "lint: ## Lint the sources"
     "\tgrep -n 'lint: missing' Makefile || true"
     "\tvar-assignment := inside-a-recipe"
     ""
     "a b: ## Two names in one rule"
     "\t@true"
     ""
     "bin/app: main.o"
     "\t$(CC) -o $@ $<"
     ""
     "%.o: %.c"
     "\t$(CC) -c $<"
     ""
     "merged :: left"
     "\t@true"
     "merged :: right"
     "\t@true"
     ""
     "inline: ; @echo inline"
     ""
     "long: dep1 \\"
     "      dep2"
     "\t@true"
     ""
     "$(BIN): $(SRCS)"
     "\t@true"
     ""
     "ifeq ($(DEBUG),1)"
     "debug-build: ## Debug build"
     "\t@true"
     "else"
     "release-build: ## Release build"
     "\t@true"
     "endif")
   "\n")
  "A Makefile exercising the shapes the reader has to tell apart.
Variable assignments (one of them with a colon in its value), special
dot-targets, pattern rules, recipe lines that contain what looks like a
rule, an inline recipe, a double-colon rule, a continued line, a rule
whose target is a variable, and both branches of a conditional.")

(ert-deftest compile-targets-make-reads-targets-and-descriptions ()
  "Rule targets are read; assignments, recipes and patterns are not.
The `##' convention supplies the annotation, and a target declared by
two rules appears once."
  (should (equal (compile-targets-make--targets-from-text
                  compile-targets-test--makefile)
                 '(("help" . "Show this help")
                   ("test" . "")
                   ("lint" . "Lint the sources")
                   ("a" . "Two names in one rule")
                   ("b" . "Two names in one rule")
                   ("bin/app" . "")
                   ("merged" . "")
                   ("inline" . "")
                   ("long" . "")
                   ;; Both branches are listed: reading the file does
                   ;; not evaluate conditionals.
                   ("debug-build" . "Debug build")
                   ("release-build" . "Release build")))))

(ert-deftest compile-targets-make-runs-targets-in-the-makefile-directory ()
  "Targets run where the Makefile is, since make looks no further."
  (compile-targets-test--with-temp-project
      (("Makefile" . "help: ## Show this help\n\t@echo help\ntest:\n\t@true\n"))
    (let ((targets (compile-targets-make--targets default-directory)))
      (should (equal (compile-targets-test--keys targets)
                     '("make: help" "make: test")))
      (should (equal (compile-targets-test--command targets "make: help")
                     "make help"))
      (should (equal (compile-targets-target-description
                      (compile-targets-test--target-with-key
                       targets "make: help"))
                     "Show this help"))
      (dolist (target targets)
        (should (equal (compile-targets-target-directory target)
                       default-directory))
        (should (eq (compile-targets-target-provider target) 'make))))))

(ert-deftest compile-targets-make-reads-the-makefile-make-would-read ()
  "`GNUmakefile' wins over `Makefile', as it does for make itself."
  (compile-targets-test--with-temp-project
      (("GNUmakefile" . "gnu: ## From GNUmakefile\n\t@true\n")
       ("Makefile" . "plain: ## From Makefile\n\t@true\n"))
    (should (equal (compile-targets-test--keys
                    (compile-targets-make--targets default-directory))
                   '("make: gnu")))))

(ert-deftest compile-targets-make-offers-nothing-without-a-makefile ()
  "A directory with none of the marker names contributes no targets."
  (compile-targets-test--with-temp-project
      (("notes.txt" . ""))
    (should-not (compile-targets-make--targets default-directory))))

;;; The providers together

(ert-deftest compile-targets-discover-combines-the-bundled-providers ()
  "Discovery asks each provider about its nearest marker directory.
This is the wiring the individual provider tests do not cover: the
markers, the registration and the per-provider directory choice."
  (compile-targets-test--with-temp-project
      ((".git/HEAD" . "ref: refs/heads/main\n")
       ("flake.nix" . "{}\n")
       ("prog/taskfile.dist.yaml" . "version: '3'\n")
       ("prog/Makefile" . "check: ## Check the program\n\t@true\n")
       ("prog/deep/notes.txt" . ""))
    (compile-targets-test--write-pre-commit-config)
    (let ((compile-targets-enabled-providers '(nix pre-commit go-task make)))
      (cl-letf (((symbol-function 'executable-find)
                 (lambda (&rest _) "/bin/tool"))
                ((symbol-function 'compile-targets--process-output)
                 (lambda (program args &optional directory)
                   (cond ((equal program "nix")
                          (compile-targets-test--flake-responder
                           program args directory))
                         ((equal program "task")
                          (cons 0 compile-targets-test--go-task-json))
                         (t nil)))))
        (let ((targets (compile-targets-discover
                        (expand-file-name "prog/deep/" default-directory))))
          (should (member "nix: flake check" (compile-targets-test--keys targets)))
          (should (member "pre-commit: run" (compile-targets-test--keys targets)))
          (should (member "task: build" (compile-targets-test--keys targets)))
          (should (equal (compile-targets-test--sorted-keys targets)
                         (compile-targets-test--keys targets)))
          ;; Each provider ran in the directory its marker was found in.
          (should (equal (compile-targets-target-directory
                          (compile-targets-test--target-with-key
                           targets "task: build"))
                         (expand-file-name "prog/" default-directory)))
          (should (equal (compile-targets-target-directory
                          (compile-targets-test--target-with-key
                           targets "pre-commit: run"))
                         default-directory)))))))

(provide 'compile-targets-test)
;;; compile-targets-test.el ends here
