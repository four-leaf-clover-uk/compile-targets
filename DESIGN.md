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
    C -->|go-task| F["markers: Taskfile.yml"]
    D --> G["marker walk<br/>(ancestors + project tree)"]
    E --> G
    F --> G
    G --> H["provider discover<br/>(tool invocation or file parse)"]
    H --> I["targets<br/>key · command · directory"]
    I --> J["completing-read<br/>:category compile-target"]
    J --> K["compile<br/>default-directory = target dir"]
    K --> L["*compilation*"]
```

The same pipeline as plain text:

```
M-x compile-targets-run
        │
        ▼
   discover ──► enabled providers ──► marker walk ──► provider discover
                                          │                  │
                            (ancestors + project tree)        │
                                                              ▼
                                              targets: key · command · directory
                                                              │
                                                              ▼
                                            completing-read (:category compile-target)
                                                              │
                                                              ▼
                                       compile with default-directory = target dir
```

Four layers, each replaceable on its own:

| Layer | Responsibility | Lives in |
| --- | --- | --- |
| Presentation | `completing-read` + completion metadata | `compile-targets.el` |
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

Discovery starts from `default-directory` and considers two scopes:

- the **ancestor chain** — `locate-dominating-file` upwards, so a
  target is found even when you are deep inside a flake or a subproject;
- the **project tree** — bounded walk of `project-root` for further
  marker files (gitignore-aware via `project-files` when a project
  backend exists), so a monorepo's five `Taskfile.yml`s all show up.

Both scopes feed the same dedupe by `(provider . directory)`, so the
ancestor that is also inside the project is discovered once.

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
finally falls back to `default-directory`. Because it is one function,
supporting other project solutions is a defcustom, not a fork:

```elisp
;; projectile
(setq compile-targets-project-root-function
      (lambda (&optional dir) (projectile-project-root dir)))
```

Everything still works with no project at all — the ancestor chain and
`default-directory` remain valid scopes.

## 6. The directory invariant

The tools we wrap disagree about how much tree they can see:

| Tool | Sees | Why |
| --- | --- | --- |
| `nix` | up-tree | searches parents for `flake.nix` |
| `go-task` | up-tree | walks parents for `Taskfile.yml` |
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
- a monorepo's per-package `Taskfile.yml`s are all discoverable, each
  running in its own directory, even though `task` itself would only
  have found the one above you.

Up-tree tools and current-dir-only tools therefore behave identically
from the user's side, and adding a provider never requires classifying
it.

```mermaid
flowchart LR
    subgraph project
      R["flake.nix<br/>(project root)"] --> S["sub/<br/>Taskfile.yml"]
      S --> T["sub/deep/<br/>Makefile"]
    end
    B["buffer in sub/deep"] -->|ancestors| R
    B -->|ancestors| S
    B -->|project tree| T
    R --> R2["nix: build .#x<br/>dir = root"]
    S --> S2["task: test<br/>dir = sub"]
    T --> T2["make: check<br/>dir = sub/deep"]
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
- **Remote (TRAMP).** Discovery and execution go through
  `process-file`-class calls, so they respect `default-directory` on a
  remote host; the tool still has to exist there.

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

The suite runs three ways: `task test` in the dev shell (fast loop),
`nix flake check` in this package's flake, and the parent repo's own
`checks` when the package is developed in place.

## 11. Decision log

| Decision | Choice | Alternatives rejected |
| --- | --- | --- |
| UI | `completing-read` | transient menu (does not scale past a screen) |
| Base Emacs | 31.1 | 29/30 (`:group-function`, `completion-extra-properties` wanted without `compat`) |
| Dependencies | `dash`, `s`; `yaml.el` optional | built-ins only (noisier code), hard `yaml` dep (unnecessary for most configs) |
| Target identity | string key `"provider: name"` | bare names (collide), integer ids (opaque in history) |
| Provider protocol | struct registry, declarative markers | generics per tool, hardcoded `pcase` dispatch |
| Discovery scope | marker file defines the run directory | per-tool up-tree classification |
| Ordering | alphabetical, user-controlled | `:group-function` grouping, provider-grouped sections |
| Caching | none (fresh every run) | TTL cache, disk cache, async refresh |
| Nix source | `nix flake show --json` | `nix eval ... attrNames` (faster, no descriptions) |
| Argv quoting | narrow quoter over `shell-quote-argument` | raw `shell-quote-argument` (escapes `#` and `:`, noisy annotations) |
| Repository location | its own repo, `github.com/four-leaf-clover-uk/compile-targets` | keeping the package inside the NixOS config repo |
| How the NixOS config consumes it | build from source with that repo's own `pkgs` while both live together; switch to a flake input once this repo is published | a flake input pointing at a subdirectory of the config repo itself |

## 12. Roadmap

| Phase | Content |
| --- | --- |
| P0 | Skeleton: docs, headers, flake, Taskfile, Nix wiring, ERT harness |
| P1 | Core: walker, project backends, process helper, presentation, run/rerun |
| P2 | Providers: nix, pre-commit, go-task |
| P3 | `make` provider, `compile-targets-list` buffer, Embark |
| P4 | Own repository, CI matrix, MELPA submission |

Implementation state for each phase lives in [`PROGRESS.md`](PROGRESS.md).
