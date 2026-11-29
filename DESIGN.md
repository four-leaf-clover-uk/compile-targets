# Design

The durable design of `compile-targets`. Current implementation state
belongs in [`PROGRESS.md`](PROGRESS.md), not here; user-facing docs are
in [`README.md`](README.md).

## The problem

Most non-trivial projects accumulate ways to *become built*: `nix build
.#foo`, `pre-commit run ruff`, `task test`, `make check`. Each has its
own discovery story, and Emacs ends up with ad-hoc bindings per project
or a single `compile-command` that is always slightly wrong.

`transient-compile`-style front ends solve discovery but render the
target list as a menu, so a flake with 80 `packages.<system>` outputs
turns into a scrollable wall. `completing-read` scales the other way:
type a few characters, get one candidate, run it — and the list can be
arbitrarily long because it is filtered rather than *displayed*.

## Goals

- Discover targets from the *directory or project* the user is in, not
  from a hardcoded per-project config.
- Present them through `completing-read`, so any completion UI (built-in
  `icomplete`/`fido`, vertico, ivy, helm) and any narrowing style
  (orderless, flx) works without extra code.
- Be extensible: adding a target provider must be a small, local piece
  of code with no changes to the core.
- Run through `compile`, inheriting its entire ecosystem: `next-error`,
  `recompile`, ANSI colour handling, compilation hooks, `*compilation*`
  history.
- Integrate *optionally* with Marginalia (annotations) and Embark
  (actions) without depending on either.
- Meet MELPA packaging standards, so publishing is a packaging chore
  rather than a rewrite.

## Non-goals

- Being a task runner. It runs *existing* commands; it does not define,
  schedule, parallelise or daemonise them.
- Replacing `project-compile`/`recompile`. It is a superset that hands
  off to them.
- Managing process output. That is `compilation-mode`'s job.
- Interactive shells. `nix develop`-style targets spawn a shell that
  wants stdin, which a compilation buffer cannot provide; see
  [§9](#9-known-limits).

## Architecture

```mermaid
flowchart TD
    A["M-x compile-targets-run"] --> B["compile-targets-discover"]
    B --> C{enabled providers}
    C -->|nix| D["markers: flake.nix"]
    C -->|pre-commit| E["markers: .pre-commit-config.yaml"]
    C -->|go-task| F["markers: Taskfile.*"]
    D --> G["marker walk<br/>(up to the project root)"]
    E --> G
    F --> G
    G --> H["provider discover<br/>(tool invocation or file parse)"]
    H --> I["targets<br/>key · command · directory"]
    I --> J["completing-read<br/>:category compile-target"]
    J --> K["compile<br/>default-directory = target dir"]
    K --> L["*compilation*"]
```

Four layers, each replaceable on its own:

| Layer | Responsibility | Lives in |
| --- | --- | --- |
| Presentation | `completing-read` + completion metadata, the list buffer, Embark | `compile-targets.el`, `compile-targets-list.el`, `compile-targets-embark.el` |
| Discovery | which directories to ask, which providers are usable | `compile-targets.el` |
| Providers | turn a directory into targets | `compile-targets-<name>.el` |
| Execution | run the command in the right directory | `compile-targets.el` (thin) |

## Data model

Two structs, both public API:

```elisp
(cl-defstruct (compile-targets-target (:constructor compile-targets-target-create))
  key          ; "nix: build .#emacs" — unique, doubles as the candidate
  command      ; string (passed to the shell) or list of argv strings
  directory    ; where to run it: the marker file's directory, never nil
  provider     ; symbol, e.g. 'nix
  description  ; annotation body, may be ""
  metadata)    ; plist of provider-specific extras (:system, :aliases, :stage, ...)

(cl-defstruct (compile-targets-provider (:constructor compile-targets-provider-create))
  name         ; symbol, e.g. 'nix; also the provider file suffix
  markers      ; list of plain file names that indicate the provider applies
  discover     ; (directory) -> list of targets
  available-p  ; () -> bool; defaults to "the tool is on exec-path"
  documentation)
```

`key` being the completion candidate is load-bearing:

- **Uniqueness.** Two providers will both offer `build`; the provider
  prefix makes collisions impossible by construction, with no
  disambiguation logic layered on top.
- **History.** `compile-targets-history` and `compile-history` stay
  meaningful across sessions, because the string you picked last month
  is still the same string.
- **Embark/Marginalia.** Both work on candidate strings; the key *is*
  the handle.

`directory` is the target's own, not the buffer's. See
[§6](#6-the-directory-invariant).

## 3. Provider protocol

Two levels so that a trivial provider stays trivial.

**Declarative** — most providers only have to say where their config
file lives and how to read it:

```elisp
(compile-targets-register-provider
 'make
 :markers '("GNUmakefile" "Makefile" "makefile")
 :documentation "GNU Make targets"
 :discover #'compile-targets-make--targets)
```

The core finds every `Makefile` in scope and calls `discover` once per
directory. `available-p` defaults to `(executable-find "make")`, which
is why a missing tool degrades to "no targets from this provider" and
never to an error.

**Imperative** — a provider may instead take over discovery entirely
(git-based scans, a language server, a remote index):

```elisp
(compile-targets-register-provider 'foo :discover #'foo--discover)
```

Registration happens at provider load time; the core loads a provider
on demand by `(require 'compile-targets-<name>)` the first time it is
enabled, so bundled providers cost nothing until used and third-party
ones only need to `(compile-targets-register-provider ...)` in their
own file.

Users control participation with `compile-targets-enabled-providers`
(a list of provider symbols), not by mutating the registry.

## 4. Discovery: which directories get asked

Discovery answers one question per provider: *which copy of this
tool's configuration applies to where I am?* The answer is the nearest
one, found by walking up.

The walk starts at the current buffer's file directory when there is
one, and at `default-directory` otherwise (a magit status buffer, a
compilation buffer), so the answer follows the file you are editing
rather than the frame's idea of a directory.

From there it walks upwards and stops at the **first** directory
holding one of the provider's marker files, so a `Taskfile.yaml` beside
you shadows the one at the repository root. It never walks past the
project root: a `flake.nix` above the repository is not yours to offer.
With no project root there is nothing above to claim either, so the
start directory is the whole scope — a plain directory is searched
itself and nothing else.

Providers answer independently, and that is the point:

```text
repo/
├── flake.nix              nix: from anywhere in repo
├── taskfile.yaml          go-task: from repo root
├── prog1/
│   ├── taskfile.yaml      go-task: from prog1 or below
│   └── subprog1/
│       └── taskfile.yaml  go-task: from subprog1 only
└── prog2/
    └── taskfile.yaml      go-task: from prog2 or below
```

Run from `prog1/subprog1`, that is the repository's flake outputs plus
`subprog1`'s tasks; `prog1`'s and the root's Taskfiles are shadowed, and
nothing from `prog2` appears from anywhere except `prog2` itself.

Collecting *every* marker in the project was the obvious alternative
and is deliberately not done: it answers "what can be built here",
which is a different question from "what applies to me here", and it
dissolves the precedence that makes the nearest file the right one.

The marker file, not the tool's own up-tree search, is what defines
scope. That is the whole trick behind the next section.

## 5. Project backends

`compile-targets` does not require `project.el`; it asks a single
indirection for the project root:

```elisp
(defcustom compile-targets-project-root-function
  #'compile-targets-default-project-root ...)
```

The default resolves, in order: `project-current` (project.el), then
`vc-root-dir` (plain VC), then `locate-dominating-file ".git"`, and
returns nil when the directory belongs to no project — which is not a
failure, it just makes the start directory the whole scope, as
[§4](#4-discovery-which-directories-get-asked) describes. Because it is
one function, supporting other project solutions is a defcustom, not a
fork:

```elisp
;; projectile
(setq compile-targets-project-root-function
      (lambda (&optional dir) (projectile-project-root dir)))
```

Everything still works with no project at all: the walk then runs from
the current file's directory up to the filesystem root, and the marker
file still pins the directory the target runs in.

## 6. The directory invariant

The tools we wrap disagree about how much tree they can see:

| Tool | Sees | Why |
| --- | --- | --- |
| `nix` | up-tree | searches parents for `flake.nix` |
| `go-task` | up-tree | walks parents for a Taskfile |
| `pre-commit` | current dir | config is dir-local, never searched upwards |
| `make` | current dir | no parent search at all |

Rather than model that per tool and hope it stays true, discovery pins
the one fact it actually knows: **where the marker file is**. Every
target carries that directory, and execution binds `default-directory`
to it. Consequences:

- `nix build .#foo` runs at the flake root whether you invoked it from
  there or from `src/deep/nested`;
- `make check` runs at the `Makefile`'s directory, which is the only
  place it could have worked;
- a `flake.nix` at the repository root and a `Taskfile.yml` in a parent
  directory both apply to a file deep in the tree, each running in its
  own directory; discovery picks the nearest marker *per provider*, so
  one does not shadow the other.

Up-tree tools and current-dir-only tools therefore behave identically
from the user's side, and adding a provider never requires classifying
it.

```mermaid
flowchart LR
    subgraph project
      R["flake.nix<br/>(project root)"] --> S["sub/<br/>Taskfile.yml"]
      S --> T["sub/deep/<br/>Makefile"]
    end
    B["buffer in sub/deep"] -->|nearest marker: T| Make["make: check<br/>dir = sub/deep"]
    B -->|nearest marker: S| Task["task: test<br/>dir = sub"]
    B -->|nearest marker: R| Nix["nix: build .#x<br/>dir = root"]
```

## 7. Presentation

Candidates are `"provider: name"` strings, sorted alphabetically, with
no grouping. Grouping and sorting are deliberately left to the user's
completion configuration (`vertico-group-*`, `orderless`, custom
`completion-category-overrides`), because a package that imposes its own
ordering fights every user who has opinions about it.

Metadata is attached once, via `completion-extra-properties`:

```elisp
(:category compile-target
 :annotation-function compile-targets-annotate
 :display-sort-function #'identity)
```

`:category compile-target` is the hook other packages (and users) need:
it makes the completions discoverable to
`completion-category-overrides`, and it is the key Marginalia looks up.

### Marginalia

Marginalia's annotator registry is keyed by **completion category** (not
by command), so integration is one registration:

```elisp
(add-to-list 'marginalia-annotators
             '(compile-target compile-targets-annotate
                               compile-targets-annotate-command
                               builtin none))
```

That registration happens from `compile-targets-marginalia-setup`, which
is public and idempotent. It is called at load time when Marginalia is
already available:

```elisp
(when (require 'marginalia nil t)
  (compile-targets-marginalia-setup))
```

`eval-after-load` would be the obvious way to cover the other load order,
and it is deliberately not used: `package-lint` rejects both
`eval-after-load` and `with-eval-after-load` in packages ("for use in
configurations, and should rarely be used in packages"), while an
optional `(require 'feature nil t)` is the pattern it documents as
acceptable. The cost is that loading order matters in one direction, so
the setup function stays public: if a configuration loads Marginalia
*after* `compile-targets`, calling it from the user's own
`with-eval-after-load` fixes that, and users of a completion UI package
normally have it loaded at startup anyway.

Three consequences worth knowing:

- `marginalia-cycle` walks: description → raw shell command → builtin
  (our own `:annotation-function`) → none. The raw command level is the
  useful one: it shows exactly what will run, quoting included.
- Without Marginalia nothing breaks: `:annotation-function` still
  annotates, in vertico and in the built-in completion UIs.
- `marginalia-annotators` is *declared* with a valueless `(defvar)` in
  the core, which keeps the variable special for the byte-compiler
  without binding it, so Marginalia's own `defcustom` still installs its
  default when it loads later.

```mermaid
sequenceDiagram
    participant U as User
    participant CT as compile-targets
    participant CR as completing-read
    participant M as Marginalia
    U->>CT: M-x compile-targets-run
    CT->>CT: discover targets
    CT->>CR: candidates + :category compile-target
    CR->>M: completion-metadata category
    M->>M: classify → compile-target
    M->>CT: compile-targets-annotate(candidate)
    CT-->>M: description / command
    M-->>CR: affixations
    U->>CR: RET
    CR-->>CT: candidate
    CT->>CT: compile in target directory
```

### Embark

Embark needs no cooperation to *collect* candidates; the value added is
acting on a target **without running it**, plus export:

- `RET` run, `i` insert command at point, `w` copy to kill ring,
  `d` dired at the target's directory, `D` describe (full command,
  directory, metadata);
- `embark-export` to a `tabulated-list-mode` buffer that is itself
  `M-x compile-targets-list` (browse, refresh, run).

Candidates carry the target as a text property so `embark-target-finders`
can recover it; a session alist is the fallback when properties are
stripped.

```elisp
(propertize (compile-targets-target-key target)
            'compile-targets-target target)
```

Resolution is `compile-targets--session-target`: the property first, the
session alist second. The property is what survives into an
`embark-collect` or export buffer, which outlives the prompt that
produced it.

The alist is deliberately a **global** set by `compile-targets-read',
not a binding around `completing-read', and that is the least obvious
decision in this file. Embark quits the minibuffer before running an
action -- `embark-quit-after-action' defaults to t, and
`embark--quit-and-run' calls `minibuffer-quit-recursive-edit' first --
so by the time `i', `w' or an action of our own resolves its candidate
the prompt has unwound and a dynamic binding would be gone. A completion
UI is also free to hand the action a plain string: vertico's selected
candidate is a `substring' of the minibuffer contents, with no text
properties at all. Both halves failed at once the first time this was
tried interactively, which is why the session outlives the prompt and
why it is replaced by every read rather than cleared.

The integration lives in `compile-targets-embark.el`, and the core
requires it after the optional `(require 'embark nil t)` and then calls
`compile-targets-embark-setup`. That file has an unusual constraint: it
must not `require` back into the package, because it is *loaded from* the
core and `require` does not tolerate recursion. It declares the core
functions it uses with `declare-function`, declares Embark's variables
with valueless `defvar`s (so it byte-compiles without Embark installed,
which is what MELPA does), and loads the list buffer where the exporter
needs it.

Three details are worth recording because they are choices, not
accidents:

- the type keymap is parented to `embark-general-map`, so `E`
  (`embark-export`), `S` (`embark-collect`) and the rest keep working;
- `RET` is *also* registered in `embark-default-action-overrides`,
  because Embark's own default is to replay the command that opened the
  minibuffer — for this category that means `compile-targets-run` with
  the candidate filled in, so running a target would take two `RET`s;
- a target finder resolves the line under point in the list buffer, so
  `C-. (embark-act)` offers the same actions there, where no completion
  session is active at all.

### The list buffer

`compile-targets-list` is the browsable view of the same discovery: a
`tabulated-list-mode` buffer with one row per target, showing the key,
the provider's description, the command and the directory.

- The entry id is the target struct itself, so running, describing or
  acting on a line needs no side table and no lookup by key.
- `g` rediscovers from the buffer's `default-directory`, which is pinned
  to the directory the listing came from. It is bound to our own command
  rather than left as `revert-buffer`, because Embark remaps
  `revert-buffer` in a buffer it exported; a listing should show the
  project as it is now either way.
- The buffer is the export target of `embark-export`, so an export and an
  explicit listing are the same major mode with the same bindings, and
  the exporter is a few lines over `compile-targets-list--display`.
- `tabulated-list-mode` pads a cell to its column's width but does not cut
  it, so a long description would push the command and directory columns
  out of line. The cells are truncated here rather than left to overrun,
  and `D` shows every value whole.

## 8. Execution

`compile` is the only runner. The whole execution layer is:

```elisp
(let ((default-directory (compile-targets-target-directory target)))
  (compile (compile-targets--command-string target)))
```

Everything else is inherited rather than reimplemented: ANSI colours
via `compilation-filter-hook`, error navigation via
`compilation-error-regexp-alist`, `recompile`, `compilation-finish-functions`.

Two deliberate details:

- argv lists are joined with `compile-targets--quote-argument`, which
  leaves shell-safe arguments untouched and defers to
  `shell-quote-argument` otherwise. On Emacs 31 the built-in escapes `#`
  and `:` (so `.#emacs` becomes `.\#emacs`), which is correct but makes
  annotations and `compile-history` noisy; the narrow quoter keeps
  `.#emacs`, `ns:sub` and `--all-files` readable while still escaping
  anything a POSIX shell would interpret (spaces, quotes, `$`, `*`, a
  leading `#` or `~`). A provider may hand over a raw string when it
  genuinely needs shell syntax (documented, and covered by tests with
  spaces and quotes);
- the chosen command is pushed to `compile-history` *and* the target to
  `compile-targets-history`. `compile-history` alone stores only the
  string, so `M-x recompile` from another project would fire it into the
  wrong `default-directory`; the target list keeps the directory
  attached, which is what `compile-targets-rerun-last` uses.

## 9. Known limits

- **Interactive tools.** `nix develop .#shell` opens a shell that reads
  stdin; a compilation buffer has none. Such targets are opt-in and are
  offered as non-interactive validations (`nix develop .#shell --command
  true`) instead.
- **No caching.** Discovery runs on every invocation, by design: the
  information is expected to be current. The expensive case is `nix
  flake show --json` (~2.5 s warm on a mid-sized flake). If that becomes
  annoying, the seam is `compile-targets--process-output`, so an opt-in
  memo can be added without an API change.
- **No async.** Same reasoning; `make-process` +
  `accept-process-output` with a timeout is used from the start so
  discovery is interruptible and remote-aware, and so async is a later
  change of scheduling rather than of plumbing.
- **One configuration per provider.** Because the nearest marker wins, a
  repository holding several Taskfiles offers only the one that applies
  to where you are; to see another subproject's tasks, invoke discovery
  from inside that subproject. This is the deliberate trade behind
  [§4](#4-discovery-which-directories-get-asked), not an oversight.
- **Remote (TRAMP).** Discovery goes through `make-process` with
  `:file-handler`, and execution through `compile`, so both respect
  `default-directory` on a remote host; the tool still has to exist
  there.
- **`nix flake show` is all-or-nothing.** A flake with one un-evaluable
  output makes the whole call fail, and then only `nix flake check` is
  offered. Per-output evaluation would cost a call per output and
  evaluate more than the flake already does.
- **`nix flake show` cannot describe `homeConfigurations`.** Home
  Manager's output is not a standard one, so flake show reports it as a
  single untyped entry instead of listing the configurations. Those
  names come from one extra `nix eval --apply builtins.attrNames`,
  which forces names only, and only when the output is present.
- **Make targets are read, not evaluated.** Targets that exist only
  after make has expanded its input are invisible: rules from
  `include`d makefiles, rules built by `$(eval $(call …))` templates,
  and the branch of a conditional that would not apply (both branches
  are offered). Pattern rules (`%.o: %.c`) and dot-targets are skipped
  on purpose, since neither can be run by name. The alternative,
  `make -qp`, executes `$(shell …)` during discovery and keeps no
  comments; see the decision log.
- **An Embark action needs a candidate from the last prompt.** The
  target travels on the candidate string, and a bare string resolves
  through the session of the most recent `compile-targets-read'.  A
  candidate copied out of an old collect buffer therefore resolves to
  the last prompt's target when its key is still there, and to nothing
  when the project has moved on; the actions say so with a `user-error`
  rather than running something else.

## 10. Testing strategy

Tests never shell out to real tools. The seams that make that possible
are also the seams that make providers testable:

| Kind | How |
| --- | --- |
| Parsing | Feed captured `nix flake show --json` / YAML / `task --list` output to pure functions |
| Directory logic | Fixture trees in temp dirs, assert which directories get asked |
| Wiring | `cl-letf` on `compile-targets--process-output` with canned output |
| Presentation | Assert candidate strings, annotation text, sorting |
| Quoting | argv → string round-trips with spaces, quotes, `#`, `:` |

The suite runs two ways: `task test` in the dev shell (fast loop) and
`nix flake check` (the gate, including the git hooks). Both build
against the Emacs version named in `Package-Requires`, not against
whatever nixpkgs currently defaults to.

## 11. Decision log

| Decision | Choice | Alternatives rejected |
| --- | --- | --- |
| UI | `completing-read` | transient menu (does not scale past a screen) |
| Base Emacs | 31.1 | 29/30 (`:group-function`, `completion-extra-properties` wanted without `compat`) |
| Dependencies | `dash`, `s`; `yaml.el` optional | built-ins only (noisier code), hard `yaml` dep (unnecessary for most configs) |
| Target identity | string key `"provider: name"` | bare names (collide), integer ids (opaque in history) |
| Provider protocol | struct registry, declarative markers | generics per tool, hardcoded `pcase` dispatch |
| Discovery scope | marker file defines the run directory | per-tool up-tree classification |
| Which directory is asked | the nearest marker per provider, walking up, bounded by the project root; the start directory only when there is no project | a project-wide scan of every marker (answers "what can be built here", with no precedence); unbounded `locate-dominating-file` (picks up a flake above the repository, or in `$HOME` for a plain directory) |
| Discovery start | the current buffer's file directory, else `default-directory` | always `default-directory` (wrong for a buffer whose directory is not where its file lives) |
| Ordering | alphabetical, user-controlled | `:group-function` grouping, provider-grouped sections |
| Caching | none (fresh every run) | TTL cache, disk cache, async refresh |
| Nix source | `nix flake show --json` | `nix eval ... attrNames` (faster, no descriptions) |
| Nix system scope | flake show's default (the current system); other systems are listed but omitted, so `.#<name>` installables stay valid | `--all-systems` (offers installables that need remote builders) |
| Nix configuration outputs | `nixosConfigurations` from flake show, `homeConfigurations` names from one `nix eval --apply builtins.attrNames` | offering only what flake show can describe (drops home-manager), evaluating every output with `nix eval` |
| Nix outputs offered | `packages`, `apps`, `devShells`, `checks`, `nixosConfigurations`, `homeConfigurations` | `formatter` and `overlays` too (`nix fmt` is one keystroke, an overlay is not runnable), `legacyPackages` (a re-exported nixpkgs would flood the list) |
| pre-commit hook source | `.pre-commit-config.yaml` via optional `yaml.el`, line scan otherwise | asking `pre-commit` at discovery time (no such subcommand); a hard `yaml` dependency |
| go-task listing | `task --list-all --json`, text fallback | `task --list` (hides undocumented tasks), reading the Taskfile (YAML, includes, templating: reimplementing go-task) |
| Make source | the Makefile, read as text | `make -qp` (runs `$(shell …)` at discovery time, exits non-zero when a prerequisite is missing, prints a debugging dump — 1623 lines for a 40-line Makefile — and keeps no comments, so no descriptions) |
| Argv quoting | narrow quoter over `shell-quote-argument` | raw `shell-quote-argument` (escapes `#` and `:`, noisy annotations) |
| Repository location | its own repository, `github.com/four-leaf-clover-uk/compile-targets` | vendoring the package inside a configuration repo |
| Developer task file | `taskfile.dist.yaml`, with a git-ignored `taskfile.yaml` for personal overrides | `Taskfile.yml` (upstream default, no local-override story); a `Makefile` |
| Generated pre-commit config | `.pre-commit-config.yaml` is generated by `git-hooks.nix` and git-ignored | committing it (a store symlink; stale on every other machine) |
| List buffer | `tabulated-list-mode` over the same discovery, entry id = the target struct | a collect-style buffer with no actions; key ids plus a side table |
| List buffer refresh | rediscover from the buffer's directory | reprinting the snapshot (goes stale); leaving `g` as `revert-buffer` (Embark remaps it in a buffer it exported) |
| Embark integration | its own file, loaded by the core after the optional `require`, declaring what it uses | inline in the core (an optional integration in the presentation section); a file that `require`s the core back (a recursive `require`) |
| Embark `RET` | also registered in `embark-default-action-overrides` | Embark's default of replaying `compile-targets-run`, which takes two `RET`s to run a target |
| Candidate resolution | the text property first, then the session of the last `compile-targets-read`, kept in a global | a binding around `completing-read` (gone before Embark runs the action, since it quits the minibuffer first) |

## 12. Roadmap

| Phase | Content |
| --- | --- |
| P0 | Skeleton: docs, headers, flake, `taskfile.dist.yaml`, Nix wiring, ERT harness |
| P1 | Core: walker, project backends, process helper, presentation, run/rerun |
| P2 | Providers: nix, pre-commit, go-task |
| P3 | `make` provider, `compile-targets-list` buffer, Embark |
| P4 | Own repository, CI matrix, MELPA submission |

Implementation state for each phase lives in [`PROGRESS.md`](PROGRESS.md).
