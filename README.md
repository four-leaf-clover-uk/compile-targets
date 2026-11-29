# compile-targets

Discover the things you can run in a directory or project — Nix flake
outputs, pre-commit hooks, go-task tasks, Make targets — and run them
through `completing-read` instead of a menu that has to fit on screen.

```elisp
M-x compile-targets-run
;; nix: build .#emacs        Extensible, customizable GNU text editor
;; nix: flake check          Run flake checks
;; pre-commit: ruff          Python linter (repo: https://github.com/astral-sh/ruff-pre-commit)
;; task: test                Run the test suite
```

> **Status: pre-alpha (P3).** Discovery, execution, the four bundled
> providers (`nix`, `pre-commit`, `go-task`, `make`), the target list
> buffer and the Embark actions all work and are tested. CI, the MELPA
> submission and the ECA skills are still to come; see
> [`PROGRESS.md`](PROGRESS.md) for exactly what works today.

## Why not a menu?

A transient-style menu has to show the targets, so a flake with eighty
`packages.<system>` outputs becomes a wall you scroll. `completing-read`
has the opposite shape: the list can be arbitrarily long because it is
*filtered* rather than displayed. You type `build emacs`, get one
candidate, press `RET`.

Everything else is deliberately borrowed rather than reinvented:

- it runs through `compile`, so `next-error`, `recompile`, ANSI colours
  and `compilation-finish-functions` all work;
- annotations come from Marginalia when it is installed, and from the
  built-in `:annotation-function` otherwise;
- targets are offered as ordinary completion candidates, so Embark can
  collect, act on or export them.

## Requirements

- Emacs 31.1 or newer
- [dash](https://github.com/magnars/dash.el) and
  [s](https://github.com/magnars/s.el)
- [yaml.el](https://github.com/alexmurray/yaml.el) *optionally* — only
  used by the `pre-commit` provider, to read hook names as well as hook
  ids; without it a line-based scan reads the ids
- [Marginalia](https://github.com/minad/marginalia) and
  [Embark](https://github.com/oantolin/embark) *optionally* —
  annotations and actions respectively; neither is needed for anything
  else
- Per provider: the tool itself (`nix`, `pre-commit`, `task`, …). A
  missing tool means that provider contributes no targets; nothing
  breaks.

## Installation

### package-vc (built in)

```elisp
(package-vc-install "https://github.com/four-leaf-clover-uk/compile-targets")
```

### straight.el

```elisp
(straight-use-package
 '(compile-targets :type git :host github
                   :repo "four-leaf-clover-uk/compile-targets"))
```

### Nix

The flake exports an overlay that adds the package to `emacsPackages`:

```nix
{
  inputs.compile-targets.url = "github:four-leaf-clover-uk/compile-targets";

  # in your home-manager / nixos module
  nixpkgs.overlays = [ inputs.compile-targets.overlays.default ];
  programs.emacs.extraPackages = [ pkgs.emacsPackages.compile-targets ];
}
```

`packages.<system>.compile-targets` is also exported directly if you
would rather put it in a `programs.emacs.package` wrapper's package
list.

### Suggested keybindings

The package deliberately ships **no** keybindings — pick your own:

```elisp
(keymap-set project-prefix-map "C" #'compile-targets-run)  ; C-x p C
(global-set-key (kbd "C-c c") #'compile-targets-run)       ; or globally
```

`C-x p c` is already `project-compile`, which is why `C-x p C` is the
suggestion for the project-scoped binding.

## Usage

| Command | Purpose |
| --- | --- |
| `M-x compile-targets-run` | Discover targets for the current file and run one |
| `M-x compile-targets-list` | List the discovered targets in a buffer of their own |
| `M-x compile-targets-rerun-last` | Re-run the last target in its original directory |

With a prefix argument (`C-u`), targets are rediscovered — there is no
cache, so this is only meaningful once an opt-in cache exists.

### Browsing targets

`M-x compile-targets-list` shows the same targets in a
`tabulated-list-mode` buffer: one row per target, carrying the
description its provider gave it, the command exactly as `compile` will
receive it, and the directory it runs in. The listing follows the same
discovery rule as `compile-targets-run`, and sorting is by column.

| Key | Purpose |
| --- | --- |
| `RET` | Run the target on this line |
| `D` | Describe it: provider, command, directory, metadata |
| `g` | Redisplay, rediscovering the targets |
| `q` | Bury the buffer |

Long keys, descriptions and commands are cut to their column so the
listing stays lined up; `D` shows them in full.

Refreshing runs discovery again rather than reprinting, so the listing
follows edits to a `Makefile` or a flake. The buffer is also what
`embark-export` produces, so exporting candidates and listing them
explicitly end up in the same place with the same bindings.

## Where targets come from

Discovery is local to where you are: the list describes what applies to
the current file, not everything the repository contains. For each
provider, `compile-targets` walks up from the directory of the file you
are editing (or `default-directory` when the buffer visits no file,
such as a Magit status buffer) and asks about the **nearest** directory
holding that provider's marker file. The walk stops at the project
root, so a `flake.nix` above the repository is never offered, and a
directory that belongs to no project is searched itself and nothing
else.

```text
repo/
├── flake.nix              nix: applies anywhere in the repo
├── taskfile.yaml          task: applies at the repo root
├── prog1/
│   └── taskfile.yaml      task: applies in prog1 and below
└── prog2/
    └── taskfile.yaml      task: applies in prog2 and below
```

From a file in `prog1` you get the repository's flake outputs and
`prog1`'s tasks; from `prog2`, those flake outputs and `prog2`'s tasks.
A Taskfile beside you shadows the ones above it, which is the same
precedence the tools themselves apply.

Each target then runs in the directory its marker file was found in, so
it makes no difference whether the underlying tool searches parent
directories (`nix`, `task`) or only looks at the current one
(`pre-commit`, `make`).

## Bundled providers

| Provider | Marker file | Targets |
| --- | --- | --- |
| `nix` | `flake.nix` | `nix flake check`, `nix build .#<package>`, `nix run .#<app>`, `nix develop .#<name> --command true`, `nix build .#checks.<system>.<name>`, `nixosConfigurations.<name>`, `homeConfigurations.<name>` |
| `pre-commit` | `.pre-commit-config.yaml` | `pre-commit run --all-files`, `pre-commit run` (staged), one target per hook |
| `go-task` | `Taskfile.yml`, `Taskfile.yaml`, `taskfile.yml`, `taskfile.yaml`, and their `.dist` forms | one target per task, including `namespace:task` |
| `make` | `GNUmakefile`, `Makefile`, `makefile` | one target per rule, described by its `## comment` |

`nix flake check` is offered even when the flake cannot be evaluated,
because that is exactly when you want to run it. The `nix` provider
costs one `nix flake show --json` per invocation, plus one quick
`nix eval` when the flake has a `homeConfigurations` output — nix
cannot describe home-manager configurations itself. `go-task` runs
`task --list-all --json`, so undocumented tasks are offered too, and
`make` and `pre-commit` run nothing at discovery time: make targets and
hook ids are read from the files themselves.

Two things the `make` provider deliberately does not see, because it
reads the Makefile instead of running `make -qp` (which would execute
`$(shell …)` functions at discovery time and loses the `##` comments):
targets that exist only after evaluation — from `include`d makefiles or
`$(eval $(call …))` templates — and which branch of a conditional
applies, so both branches of an `ifeq` are offered.

Enable or disable providers with:

```elisp
(setq compile-targets-enabled-providers '(nix task))
```

## Writing a provider

Most providers are a marker list and a function that turns a directory
into targets:

```elisp
(require 'compile-targets)

(defun my-tool--targets (directory)
  "Return compile targets for DIRECTORY."
  (mapcar (lambda (name)
            (compile-targets-target-create
             :key (format "mytool: %s" name)
             :command (list "mytool" name)
             :directory directory
             :provider 'mytool
             :description ""))
          (my-tool--list-tasks directory)))

(compile-targets-register-provider
 'mytool
 :markers '(".mytoolrc")
 :documentation "Targets from mytool"
 :discover #'my-tool--targets)
```

`available-p` defaults to checking that the tool is on `exec-path`; set
it explicitly if your provider can work without one. Providers that
cannot be expressed as "find a marker file, parse it" can take over
discovery entirely by supplying only `:discover`. See
[`DESIGN.md`](DESIGN.md#3-provider-protocol) for the full protocol.

## Integrations

**Marginalia.** Registered automatically when `compile-targets` loads
with Marginalia already present: annotations show the target's
description, and `marginalia-cycle` adds the raw shell command, the
builtin annotation and no annotation. If your configuration loads
Marginalia after `compile-targets`, call
`compile-targets-marginalia-setup` yourself (it is idempotent).

**Embark.** Registered automatically when `compile-targets` loads with
Embark already present; call `compile-targets-embark-setup` if your
configuration loads Embark later (it is idempotent too). The
`compile-target` category then has actions that act on a target
*without* running it:

| Key | Action |
| --- | --- |
| `RET` | Run the target |
| `i` | Insert its command at point |
| `w` | Copy its command to the kill ring |
| `d` | Open Dired at the directory it runs in |
| `D` | Describe it |
| `E` | Export the candidates to a `compile-targets-list` buffer |

`C-. (embark-act)` works on a line of the list buffer as well, because a
candidate resolves back to its target: the target travels in a text
property, so it survives into `embark-collect` and export buffers, and
the targets of the last prompt are remembered for the case where a
completion UI hands the action a bare candidate string.

Two deliberate details: `RET` is registered in
`embark-default-action-overrides` so that it runs the target in the
minibuffer too, where Embark would otherwise replay the command that
opened it (drop that entry if you prefer the replay); and the actions
work after Embark has quit the minibuffer, which it does by default
before running an action.

**project.el.** The project root is resolved through a single
defcustom, so other project solutions are supported by setting
`compile-targets-project-root-function`; `project.el`, plain VC and a
`.git` fallback work out of the box.

## Development

```sh
direnv allow          # or: nix develop
task test             # ERT
task check            # byte-compile (warnings are errors), package-lint, ERT
nix flake check       # the same, via the flake's checks
```

The committed task file is `taskfile.dist.yaml`: the `.dist` marks it as
the default, so personal tasks go in a `taskfile.yaml` beside it, which
go-task prefers and git ignores. A local file *replaces* the default
rather than merging with it — to keep the default tasks as well, include
them:

```yaml
includes:
  defaults:
    taskfile: taskfile.dist.yaml
    flatten: true
```

See [`AGENTS.md`](AGENTS.md) for the conventions this codebase follows
and [`DESIGN.md`](DESIGN.md) for why it is shaped this way.

## Related work

- [transient-compile](https://github.com/gavv/transient-compile) — the
  same discovery problem, solved with a transient menu; this package
  started as a reaction to its screen-space limits.
- `project-compile` / `recompile` — what `compile-targets` hands off to.
- [compile-multi](https://github.com/mattiasdrp/compile-multi) — multi
  -command compilation, a different point in the same space.

## License

MIT. See [`LICENSE`](LICENSE).
