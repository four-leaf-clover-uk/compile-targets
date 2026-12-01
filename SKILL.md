---
name: compile-targets
description: Work on the compile-targets Emacs package — a completing-read front end over Nix flake outputs, pre-commit hooks, go-task tasks and Make targets. Use when editing this repository, adding a provider, or debugging discovery and target execution.
---

# compile-targets

An Emacs package that discovers the things you can run in a directory or
project and offers them through `completing-read`, then runs the chosen
one through `compile`. Emacs 31.1 or newer; `dash` and `s` are hard
dependencies, `yaml.el`, Marginalia and Embark are optional.

`AGENTS.md` in the repository root is the canonical, complete rulebook.
This file is the entry point: it says what to read, how to check your
work, and which invariants get broken most often.

## Read before changing anything

1. `AGENTS.md` — the canonical rulebook. Read it first; this file only
   summarises it.
2. `DESIGN.org` — why the package is shaped this way. Its decision log
   records alternatives already considered and rejected; **do not
   silently reverse one of those decisions**. If you believe one is
   wrong, say so and change the log entry with the code. §13 lists the
   tool behaviours the code depends on.
3. `README.org` — the user-facing contract: usage, installation,
   provider list, and a status block saying what works today.

## Check your work

Everything below runs from the repository root in the dev shell
(`direnv allow`, or `nix develop`; it provides Emacs, `go-task`, `prek`):

```sh
task check        # byte-compile with warnings as errors, package-lint, ERT
task test         # ERT only
nix flake check   # the same plus every git hook (nixfmt, statix, deadnix, typos, hygiene)
```

Byte-compile warnings are errors. Do not suppress a warning to get a
build green: fix the code, or add a documented `with-suppressed-warnings`
for a genuine false positive.

Byte-compiled files shadow their sources under `emacs -L .`, so run
`task clean` (or keep `load-prefer-newer`) after editing before trusting
a failing test.

## Invariants that are easy to break

- **One directory per provider.** Discovery asks each provider about the
  nearest ancestor directory holding one of its marker files, walking up
  and stopping at the project root. There is no project-wide scan, no
  ignore list, no depth knob, and adding one needs a `DESIGN.org`
  decision-log entry.
- **A target's `:directory` is the marker file's directory**, never
  `default-directory`. This is what makes up-tree tools (`nix`,
  `pre-commit`) and current-directory tools (`make`) behave identically.
- **Structs are the public protocol.** `compile-targets-target` and
  `compile-targets-provider`, built with their `-create` constructors.
  Plists are accepted only at the constructor boundary; do not replace
  the structs with them.
- **Public API is `compile-targets-`, internals are
  `compile-targets--`.** Helpers documented in `DESIGN.org` are public
  whatever their name suggests.
- **No advice, no `use-package`, no `eval-after-load`.** Optional
  integrations are registered from idempotent
  `compile-targets-<name>-setup` functions that the core calls after an
  optional `(require 'x nil t)` — package-lint rejects the alternatives.
- **External processes go through `compile-targets--process-output`**
  (`make-process` + `accept-process-output` with a timeout). Never
  `call-process`, `process-lines` or `shell-command-to-string`: they
  block timers, so there is no timeout, and they hide the TRAMP story.
- **Errors are `user-error`** for bad input or a `compile-targets-error`
  signal for a broken invariant — never a bare `error`.
- **Emacs Lisp files keep their MELPA headers** (summary line,
  `Author`/`URL`/`Version`/`Package-Requires`/`Keywords`, `provide`,
  `ends here`), and `;;;###autoload` cookies go on `defun`s only.
- **Tests never invoke real tools.** Stub `compile-targets--process-output`
  with `cl-letf` and feed captured output; build directory fixtures in
  temp directories.

## Adding a provider

Five steps, all in the checklist in `AGENTS.md`: a new
`compile-targets-<name>.el` at the repository root that requires only
`compile-targets`; a `compile-targets-<name>--targets (directory)`
function returning `-create` structs with `:provider` and `:directory`
set; registration with `:markers`, `:documentation` and `:discover`;
adding the symbol to `compile-targets-enabled-providers` and to the
provider tables in `README.org` and `DESIGN.org`; and three tests
(parsing from a fixture, the directory logic, the generated command
string).

Call the tool at discovery time only when the information is otherwise
unobtainable — `nix` and `go-task` must, `pre-commit` and `make` must
not — and any such call has to be interruptible.

## Releasing

`task release -- X.Y.Z` bumps the single `;; Version:` header in
`compile-targets.el`, runs `task check`, commits, tags `vX.Y.Z` and
pushes both. The tag triggers `.github/workflows/release.yml`, which
refuses to publish unless the tag matches that header, so the version
must never be duplicated anywhere else.

## Layout

| Path | Contents |
| --- | --- |
| `compile-targets.el` | Core: structs, registry, discovery, presentation, execution |
| `compile-targets-nix.el` | `nix` provider (flake outputs) |
| `compile-targets-pre-commit.el` | `pre-commit` provider |
| `compile-targets-go-task.el` | `go-task` provider |
| `compile-targets-make.el` | `make` provider |
| `compile-targets-list.el` | `tabulated-list-mode` buffer over discovered targets |
| `compile-targets-embark.el` | Embark actions, exporter and target finder |
| `test/compile-targets-test.el` | ERT suite |
| `flake.nix` | Package, overlay, checks, dev shell, hooks |
| `taskfile.dist.yaml` | Developer tasks (deliberately no Makefile) |
