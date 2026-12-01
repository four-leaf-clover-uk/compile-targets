# AGENTS.md

Guidance for AI coding agents (and humans) working on `compile-targets`.
Read this before changing anything.

## Read order

1. [`DESIGN.org`](DESIGN.org) — why the package is shaped this way. The
   decision log there records alternatives that were considered and
   rejected; do not silently reverse one of those decisions. §13 collects
   the tool behaviours the code depends on, which are the ones most
   likely to be "tidied" away.
2. [`README.org`](README.org) — the user-facing contract.
3. [`SKILL.md`](SKILL.md) — the same rules condensed for any agent system
   that looks for a `SKILL.md`. It points back here rather than copying,
   so the two cannot drift.

## What this is

A standalone Emacs package — `compile-targets` — developed at
<https://github.com/four-leaf-clover-uk/compile-targets> and destined for
MELPA. It began life inside a NixOS configuration repo and has since
moved out; nothing here may reference that repo, its paths, or its
NixOS/home-manager configuration.

- The repository is **bare** at `../.git`, worked on through worktrees
  named `.git_<branch>`: `.git_main` for `main` and
  `.git_compile-targets` for development.
- `main` carries only the repository skeleton (license, ignore rules) and
  moves when a pull request is merged. All work happens on the
  `compile-targets` branch.
- It must be installable and testable from a bare checkout.

## Layout

| Path | Contents |
| --- | --- |
| `compile-targets.el` | Core: structs, provider registry, discovery, presentation, execution |
| `compile-targets-nix.el` | `nix` provider (flake outputs) |
| `compile-targets-pre-commit.el` | `pre-commit` provider |
| `compile-targets-go-task.el` | `go-task` provider |
| `compile-targets-make.el` | `make` provider |
| `compile-targets-list.el` | `tabulated-list-mode` buffer over the discovered targets |
| `compile-targets-embark.el` | Embark actions, exporter and target finder |
| `test/compile-targets-test.el` | ERT suite |
| `flake.nix` | Package build, overlay, checks, dev shell, pre-commit hooks |
| `taskfile.dist.yaml` | Developer tasks (`go-task`; there is deliberately no Makefile) |
| `README.org` | User-facing contract: usage, installation, provider list |
| `DESIGN.org` | Durable design, rationale, the decision log and §13's tool notes |
| `SKILL.md` | Short entry point for any agent system that reads `SKILL.md` |

Provider files are flat in the package root, not in a subdirectory,
because MELPA builds the package from files at the repository root —
which is now exactly where they are.

## Commands

```sh
task test          # ERT suite
task compile       # byte-compile with byte-compile-error-on-warn
task lint          # package-lint over the package files
task check         # compile + lint + test
task release -- X.Y.Z  # bump the Version header, check, tag, push
nix flake check    # everything above, via the flake's checks
nix fmt            # nixfmt the flake
```

`go-task` and Emacs (with `dash`, `s`, `package-lint`) are provided by
`devShells.default`; `direnv allow` gets you one automatically.

The committed task file is `taskfile.dist.yaml`. Personal tasks belong in
a `taskfile.yaml` beside it (git-ignored, and preferred by `go-task`);
that file replaces the default outright, so use a flattened `includes:`
of `taskfile.dist.yaml` when you want to keep the default tasks too.

## Releasing

A release is one command: `task release -- 0.2.0` (`task release
VERSION=0.2.0` also works). It refuses to run from a dirty tree, off the
`compile-targets` branch, or with a version that is not
`MAJOR.MINOR.PATCH`, then rewrites the `;; Version:` header, runs `task
check`, commits, tags `vX.Y.Z` and pushes both the branch and the tag.

The version number has exactly one home: that header. `flake.nix` reads
it, and `.github/workflows/release.yml` re-reads it and **refuses to
publish when the tag and the header disagree**. Do not add a second copy
— not in the flake, not in a `CHANGELOG`, not in the README. The
workflow re-runs `nix flake check` on the tagged commit and creates the
GitHub release with generated notes and a sources-only `.tar`
(uncompressed, with a generated `compile-targets-pkg.el`, so `M-x
package-install-file` accepts it; Nix and straight.el users pin the tag
instead).

## Hard packaging rules (MELPA)

- Every file starts with
  `;;; <name>.el --- <summary>  -*- lexical-binding: t; -*-`
  and ends with `(provide '<name>)` plus `;;; <name>.el ends here`.
- The main file carries the full header: `Author`, `URL`, `Version`,
  `Package-Requires`, `Keywords` (from `finder-known-keywords`:
  `tools`, `convenience`, `processes`), `Commentary`, `Code`.
- Public commands and registration functions get `;;;###autoload`
  cookies. Do not autoload a bare form; autoload a `defun`.
- Every `defun`/`defmacro` has a docstring whose first line is a
  complete sentence, arguments in `UPPERCASE`, and Lisp symbols quoted
  Emacs-style with `` `symbol' ``.
- No `use-package` anywhere in package code — it is a configuration
  macro. `require` and `with-eval-after-load` are the tools here.
- Dependencies: `dash` and `s` are welcome. `yaml.el` must stay optional
  (`(require 'yaml nil t)`). Adding any other hard dependency needs a
  discussion first; optional integrations must not appear in
  `Package-Requires`.

## Conventions

- Public API is prefixed `compile-targets-`; internal helpers use
  `compile-targets--`. If a helper is documented in `DESIGN.org`, it is
  public, whatever its name suggests.
- Structs are the public data protocol (`compile-targets-target`,
  `compile-targets-provider`). Do not replace them with plists; plists
  are only accepted at the constructor boundary.
- Customization goes through `defcustom` with a `:type`, in the
  `compile-targets` group (`:group 'compilation`, `:group 'tools`).
- Errors raised by the package use `user-error` (bad input from the
  user) or a `compile-targets-error` signal (internal invariant), never
  bare `error` with a lowercase message.
- No advice. Optional behaviour is wired through the documented hooks:
  provider registry, `compile-targets-project-root-function`,
  `completion-extra-properties`, and `eval-after-load` blocks.
- Optional integrations are registered from a public, idempotent
  `compile-targets-<name>-setup` function which the core calls at load
  time when the other package is already available:
  `(when (require 'marginalia nil t) (compile-targets-marginalia-setup))`.
  Do **not** use `eval-after-load` or `with-eval-after-load`: package-lint
  rejects both in packages, and the optional `require` is the pattern it
  documents as acceptable instead.
- An integration that is more than a registration (Embark's actions and
  exporter) lives in its own `compile-targets-<name>.el`, which the core
  loads after the optional `require` of the other package and whose
  `compile-targets-<name>-setup` it then calls. Such a file must not
  `require` the core or any other package file: it is loaded *from* the
  core, so requiring back is a recursive `require`. Declare what it uses
  from the core with `declare-function` and `require` anything else where
  it is used.
- When an optional package's variable is referenced, declare it with a
  valueless `(defvar foo)` rather than a `defcustom`/`defvar` with a
  value, so the real package still owns the default.
- External processes go through `compile-targets--process-output`
  (`make-process` + `accept-process-output` with a timeout). Never
  `call-process`, `process-lines` or `shell-command-to-string`: they
  block timers (so no timeout), and they hide the remote/TRAMP story.
- Run target commands as argv lists where possible; if a provider emits a
  raw shell string, it must be documented in that provider.
- Discovery is deliberately local: each provider is asked about the
  nearest directory, found by walking up from the current file's
  directory (or `default-directory`), bounded by the project root. Do
  not add project-wide scans, ignore lists or walk-depth knobs; the
  reasoning is in `DESIGN.org` §4 and the decision log.

## Adding a provider

1. Add `compile-targets-<name>.el` with the standard file header.
2. `(require 'compile-targets)`.
3. Write `compile-targets-<name>--targets (directory)`, returning
   `compile-targets-target-create` structs. Set `:provider` to your
   provider symbol and `:directory` to the directory the command must
   run in — never to `default-directory`.
4. Register with `compile-targets-register-provider`, supplying
   `:markers` (plain file names), `:documentation`, and `:discover`.
   Only add `:available-p` if the executable check is not enough.
5. Add the symbol to the default `compile-targets-enabled-providers` and
   to the provider table in `README.org` and `DESIGN.org`.
6. Add tests: one for parsing (fixture, no subprocess), one for the
   directory logic, one for the generated command string.

Providers must never call the tool at *discovery* time unless the
information is unobtainable otherwise (nix and go-task both need one
call; pre-commit does not), and any such call must be interruptible and
cached only if a user opts in.

## Testing

- Tests never invoke real tools. Stub `compile-targets--process-output`
  with `cl-letf` and feed captured output; build directory fixtures in
  temp directories.
- `ert-deftest` names read as sentences
  (`compile-targets--command-string-quotes-arguments`).
- Keep tests independent: no ordering assumptions, no global state
  leakage. Bind configuration variables instead of `setq`-ing them.
- Byte-compile warnings are errors (`task compile`,
  `byte-compile-error-on-warn`). Do not suppress a warning to make a
  build pass; either fix the code or add a documented
  `with-suppressed-warnings` for a genuinely false positive.

## Documentation

Prose docs are **Org**, and Mermaid renders from them: a diagram is a
`#+begin_src mermaid :file docs/img/<name>.svg` block, exported with
ob-mermaid, which creates `docs/img/` as needed. `*.svg` is git-ignored,
so the rendered pictures are a local build product, not repository
content.

This reverses the earlier "Markdown on purpose" decision; the reasoning
and what it costs are recorded in the `DESIGN.org` decision log. Do not
convert these files back without also changing that entry.

- `DESIGN.org` holds durable design and rationale.
- `README.org` is the user-facing contract: usage, installation,
  provider list.
- `AGENTS.md` and `SKILL.md` stay **Markdown**: their file *names* are
  the convention that makes agents read them, so renaming them to
  `.org` would silently remove this guidance from every agent's context.
- Do not document unimplemented behaviour as if it existed: the status
  block in `README.org` is where that distinction is made.

## Where implementation state lives

There is no progress scratchpad. The status block in `README.org` says
what works, `DESIGN.org` says why it is shaped that way (including the
seams deliberately left open), and `test/compile-targets-test.el` is the
executable answer: if a behaviour is not in the suite and not in the
README, it is not a promise. Work that is planned but not built belongs
in `DESIGN.org` §9 as a known limit with its seam named — not as a
checklist that drifts.

The initial build's phase checklist lived in a temporary `PROGRESS.org`
until it was retired; `git log` still has that history.

## Repository-level gotchas

- The repository is **bare** (`../.git`); never work in the bare
  directory. Use the worktrees: `.git_main` (skeleton) and
  `.git_compile-targets` (development).
- Nix evaluates the git index, not the working tree, so `git add` new
  files before running any `nix` command against an uncommitted change.
- `flake.lock` is generated: change `flake.nix` and run `nix flake lock`,
  never hand-edit the lock file.
- `.pre-commit-config.yaml` is generated by `git-hooks.nix` from
  `flake.nix` when the dev shell loads, as a symlink into the Nix store.
  It is git-ignored: do not edit it and do not commit it. Change the
  hooks in `flake.nix` and re-enter the shell.
- `taskfile.dist.yaml` is the committed default task file; a local
  `taskfile.yaml` (any of go-task's non-`.dist` spellings, all
  git-ignored at the root) replaces it outright.
- Byte-compiled files shadow their sources in `emacs -L .`, so run
  `task clean` (or rely on `load-prefer-newer`, which the test runner
  sets) after editing before trusting a test result.
- Format Nix with `nixfmt` before considering a change done.
- Commits go on `compile-targets`; `main` only advances when the pull
  request is merged.
