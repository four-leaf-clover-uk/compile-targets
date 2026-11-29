# Progress

> **This file is temporary.** It tracks the initial build of
> `compile-targets` and is deleted once the exit criteria at the bottom
> are met. It is not part of the package's public documentation: durable
> design lives in [`DESIGN.md`](DESIGN.md), the user-facing contract in
> [`README.md`](README.md), and agent conventions in
> [`AGENTS.md`](AGENTS.md).

Last updated: P3 done and verified on 2026-11-29. All four bundled
providers discover real targets, `compile-targets-list` browses them and
Embark can act on them. The discovery rule refined during P1 is
unchanged — see "Discovery scope" below — and `DESIGN.md`, `README.md`
and the core all follow it.

## Start here

Three files, in this order:

1. [`DESIGN.md`](DESIGN.md) — why the package is shaped this way, plus a
   decision log of alternatives already rejected. Do not silently
   reverse one of those decisions.
2. [`AGENTS.md`](AGENTS.md) — packaging rules, coding conventions, and
   the provider checklist.
3. **This file** — what exists right now, what is stubbed, how to
   validate, and what is next.

Location and workflow:

- Repository: <https://github.com/four-leaf-clover-uk/compile-targets>
- Bare clone: `/home/clover/src/four-leaf-clover-uk--compile-targets__home__code/.git`
- Worktrees: `.git_main` (branch `main`) and `.git_compile-targets`
  (branch `compile-targets`, where all work happens)
- `main` holds only the repository skeleton (license, ignore rules);
  the package lands through a pull request from `compile-targets`.

> **P0 has been reviewed (2026-11-29), and P1, P2 and P3 are complete.**
> P1's discovery rule was refined while it was being built: upwards
> only, nearest marker per provider, bounded by the project root.
> `DESIGN.md` §4, `README.md` and the code follow the refined version —
> read "Discovery scope" below before changing any of it.

## Working tree state

- `main`: one commit (`Initial commit`) containing `LICENSE` and
  `.gitignore`. Nothing else.
- `compile-targets`: six commits on top of `main` — `Add
  compile-targets package` (the P0 package), `Land the P0 review
  findings`, `Implement target discovery and the process helper` (P1),
  `Implement the bundled providers` (P2), `Add the make provider` (P3)
  and `Add the target list buffer and Embark integration` (P3). `.eca/`
  is untracked editor configuration and not part of the package.
- Verified in this repository: `nix flake check` (checks + every hook)
  and `task check` in the dev shell (byte-compile, package-lint, ERT
  42/42) after P2. After P3 the same commands pass with 55 tests — see
  the verification log at the bottom for what was run and what was not.
- `.pre-commit-config.yaml` is **generated** by `git-hooks.nix` when the
  dev shell loads (headed `DO NOT MODIFY`) as a store symlink, and is
  git-ignored rather than committed: the file is machine-specific and
  the flake regenerates it. (The P0 skeleton committed it; do not
  reintroduce that.) Regenerate by re-entering the shell.
- **Nothing is pushed.** `origin` has no refs yet, so there is no PR
  until `git push -u origin compile-targets` is run. Do not push without
  being asked.
- The dev shell warns that it cannot install the repo-local git hooks
  because a **global `core.hooksPath`** is configured. That is the
  machine's setup and was left alone; commits skip the repo-local hook
  unless `core.hooksPath` is overridden per repository.

## Phase status

| Phase | Content | State |
| --- | --- | --- |
| P0 | Skeleton: docs, packaging, flake, `taskfile.dist.yaml`, Nix wiring, ERT harness | **done** |
| — | Repository creation and worktree setup | **done** |
| P1 | Core: process helper, marker walker, real discovery, run/rerun | **done** |
| P2 | Providers: `nix`, `pre-commit`, `go-task` | **done** |
| P3 | `make` provider, `compile-targets-list` buffer, Embark integration | **done** |
| P4 | CI workflow, MELPA submission, ECA skills | not started |

## Review round 1: what the P0 review changed

Recorded so a later session does not "tidy" these back:

- **Task file is `taskfile.dist.yaml`** (lowercase, `.yaml` extension,
  which upstream go-task accepts like every other spelling). The `.dist`
  form means contributors may keep a personal `taskfile.yaml`, which git
  ignores and go-task prefers. A local file *replaces* the default, so
  extending it needs a flattened `includes:` of `taskfile.dist.yaml`.
  The go-task provider's markers now cover all eight spellings, so a
  repository whose only task file is a `.dist` default is discovered.
- **`.pre-commit-config.yaml` is no longer committed**, only generated
  (see "Working tree state").
- **`flake.nix` lost its stale standalone-repo leftovers**: the version
  comes from the `Version:` header in `compile-targets.el` instead of a
  second copy in the derivation, and the checks, dev shell and package
  output are pinned to the Emacs in `Package-Requires` instead of
  whatever nixpkgs currently defaults to.
- **`DESIGN.md` has mermaid only.** The ASCII copy of the architecture
  pipeline was deleted; a diagram that exists twice drifts.
- **`load-prefer-newer` in the test runner**: `emacs -L .` prefers a
  stale `.elc` over an edited `.el`, which made a real test failure look
  like a code bug during this review.

## Discovery scope: the rule P1 implements

Refined during P1, after the P0 docs had described a project-wide scan.
`DESIGN.md` §4 and the decision log carry the durable version; this is
the short form, because it is the thing most likely to be "tidied" back
into something else:

- **Upwards only.** Each provider is asked about exactly one directory:
  the nearest ancestor of the start directory holding one of that
  provider's marker files. There is no project-tree walk, no
  `project-files` listing, no pruning list and no walk depth/limit
  defcustoms — all of that was drafted and then deleted.
- **Bounded by the project root.** The walk stops at the project root,
  so a `flake.nix` above the repository is not offered. With no project
  root the start directory is the whole scope: a plain directory is
  searched itself and nothing else, so `$HOME/flake.nix` cannot leak
  into it.
- **Start directory.** The current buffer's file directory when it has
  one, `default-directory` otherwise (Magit status, compilation and
  other non-file buffers). Not the frame's directory and not the
  project root.
- **Nearest wins, per provider.** `flake.nix` at the root and a
  `Taskfile.yaml` in a parent directory both apply; between two
  Taskfiles, the closer one shadows the further one. One directory per
  provider means no `(provider . directory)` dedupe and no
  duplicate-candidate handling.

The consequence worth remembering: from `prog1/subprog1`, a Taskfile in
`prog1` or at the root is *not* offered, only the one in `subprog1`.
Running discovery from elsewhere is how you see the other targets.

## Repository history

Enough history to tell intent from accident:

- The repository's primary branch was created with `git worktree add
  --orphan -b main .git_main`, containing `LICENSE` and `.gitignore`
  only, so the pull request is "the package arrives" rather than a diff
  against a half-populated skeleton.
- The development worktree followed: `git worktree add
  .git_compile-targets -b compile-targets main`.
- The package was already MELPA-flat, so moving it into the repository
  root needed no restructuring.
- Every repository URL was unified to
  `four-leaf-clover-uk/compile-targets`: four `;; URL:` headers, the
  flake's `meta.homepage`, and the three README install snippets.
- `Author:`/`Copyright` still carry the personal handle
  `fourleafclover` while the repository is org-owned; see the open
  questions.

## Code state: what is real and what is a stub

`compile-targets.el` — **real and tested**:

- `compile-targets-target` / `compile-targets-provider` structs and their
  `-create` constructors
- `compile-targets-register-provider`, `compile-targets--provider`
  (lazy `require` of `compile-targets-<name>`),
  `compile-targets--available-p`, `compile-targets--enabled-providers`
- `compile-targets-default-project-root` (project.el → VC → `.git` → nil)
- `compile-targets--quote-argument`, `compile-targets--command-string`
- `compile-targets-read` (aliased candidates, `:category compile-target`,
  `:annotation-function`, `:display-sort-function`)
- `compile-targets-annotate`, `compile-targets-annotate-command`
- `compile-targets--candidate` (P3) — the key propertized with the target
  on a `compile-targets-target` text property, and
  `compile-targets--session-target`, which resolves a candidate from that
  property first and from the session alist second. The session is a
  **global** set by `compile-targets-read', not a binding around
  `completing-read': Embark quits the minibuffer before it runs an
  action, so a binding would already be gone (see the findings below).
- `compile-targets-describe-target` (P3) — provider, command, directory
  and provider metadata in a `*Compile Target*` buffer
- `compile-targets-marginalia-setup` + the load-time optional `require`
- `compile-targets-embark-setup` (P3) + the load-time optional `require`
  of `compile-targets-embark`
- `compile-targets--process-output` (P1) — `make-process` with
  `:file-handler`, `:stderr` buffered away, `:sentinel #'ignore`,
  `accept-process-output` with `compile-targets-process-timeout`;
  returns `(exit-code . stdout)` or nil for a missing program, a signal
  or a timeout
- `compile-targets--start-directory`, `--at-or-below-p`,
  `--marker-directory`, `--discover-in`, `--provider-targets`,
  `compile-targets-discover` (P1) — the walk described under
  "Discovery scope"
- `compile-targets--execute` (binds `default-directory`, pushes
  `compile-history`, calls `compile`)
- `compile-targets-rerun-last`
- `compile-targets-run` — complete: it discovers targets and runs the
  chosen one

`compile-targets-list.el` (P3) — **real and tested**:

- `compile-targets-list-mode`, a `tabulated-list-mode` with Target,
  Description, Command and Directory columns, whose entry id is the
  target struct itself
- `compile-targets-list` (`M-x`, autoloaded) lists what discovery finds,
  `RET` runs the target at point, `D` describes it, `g` rediscovers, and
  `q` comes from `special-mode`
- `compile-targets-list--display`, the entry point the Embark exporter
  shares. The buffer's `default-directory` is pinned to the directory
  the listing came from, because the buffer visits no file, and `g`
  rediscovers from there

`compile-targets-embark.el` (P3) — **real and tested when Embark is
installed**:

- `compile-targets-embark-keymap` — `RET` run, `i` insert, `w` copy,
  `d` dired, `D` describe — parented to `embark-general-map`, so
  `E`/`S`/… keep working
- `compile-targets-embark-export`, registered in
  `embark-exporters-alist`, producing the same buffer as
  `M-x compile-targets-list`
- `compile-targets-embark-target-at-point`, registered in
  `embark-target-finders`, so `embark-act` works on a list line, where no
  completion session exists
- `compile-targets-embark-setup`, idempotent, and registered from the
  core after a successful `(require 'embark nil t)`. The file requires
  nothing: `require` back into the package from a file the package is
  loading is a recursive `require`.

The providers are real now (P2). Each file registers its markers
(`flake.nix`; `.pre-commit-config.yaml`; all eight go-task spellings,
including the `.dist` defaults) and a `:documentation` string, and each
keeps a pure parse function apart from the one call that fetches the
data:

| Provider | Reading | Targets | Cost at discovery |
| --- | --- | --- | --- |
| `nix` | `nix flake show --json`, parsed with `json-parse-string` (hash-table mode) | `flake check`, `build .#<package>`, `run .#<app>`, `develop .#<name> --command true`, `build .#checks.<system>.<name>`, `build .#nixosConfigurations.<name>.config.system.build.toplevel`, `build .#homeConfigurations.<name>.activationPackage` | one call, plus one `nix eval --apply builtins.attrNames` when the flake has a `homeConfigurations` output |
| `pre-commit` | `.pre-commit-config.yaml` via optional `yaml.el`, else a line-based scan of `hooks:` blocks | `run`, `run --all-files`, one per hook id | none: no subprocess |
| `go-task` | `task --list-all --json`, else the `task --list-all` text | one per task, aliases in `:metadata` | one call |
| `make` | the Makefile itself, read as text | one per rule target, `## comment` as description | none: no subprocess |

Two behaviours worth knowing, both recorded in `DESIGN.md`:

- `nix flake check` is offered even when `nix flake show` fails, because
  that is when you want it.
- nix reports `homeConfigurations` as one untyped entry rather than a
  set of names, so the provider asks `nix eval --apply
  builtins.attrNames` for them. Verified against a real flake with
  `nixosConfigurations` and `homeConfigurations` outputs.

`make` reads the Makefile instead of running `make -qp`, so targets that
make would only produce after evaluating `include`/`$(eval)`/`ifeq` are
missing or doubled; `DESIGN.md` §9 records exactly which.

Tests: `test/compile-targets-test.el`, 58 `ert-deftest`s. Besides the
P0 coverage (command quoting, registry replace/available filtering,
provider self-registration, the reader, annotations, project root
detection) they cover the process helper (output, non-zero exit status,
stderr discarded, timeout, missing program), the walk (nearest marker
wins, project root included, marker above the root ignored, no project
root means start directory only, start directory follows
`buffer-file-name`), discovery (one directory per provider, a provider
that signals, a target whose `:directory` was left nil, sorting), each
provider (parsing from a captured fixture, the directory its targets
run in, the generated command string, nix's fallbacks, go-task's text
fallback, pre-commit's optional-`yaml.el` path, which makefile shape
wins), execution (command string, directory, `compile-history`,
`compile-targets--last-target`, re-run reuses the directory, re-run
before anything has run), candidates (the property, the session
fallback for a typed key, and resolution *after* the prompt has
returned, which is the Embark case), the describe buffer, the list
buffer (rows, truncated cells, run, the empty listing, refresh
rediscovers from the buffer's directory, the command and its no-targets
error) and Embark (setup and its idempotence, the exporter, the target
finder, insert/copy while the prompt is open, and an action after it has
gone). The two Embark tests that need Embark itself are skipped when it
is not installed, which is why the count above is 56 passed + 2 skipped
in a shell without it and 58 passed in the flake's Emacs.

Fixtures use `compile-targets-test--with-temp-project` (dotted-pair
alist, quoted internally) and `compile-targets-test--with-process-output`
(which stubs `compile-targets--process-output` with a fixed response or
a responder function and records the calls); the list-buffer tests use
`compile-targets-test--list-buffer` and a small
`compile-targets-test--make-target` instead of building the same struct
over and over. The only subprocess a test starts is the Emacs binary
running the suite.

Not created yet: ECA skills, `.github/workflows/` (the CI workflow) and
`CHANGELOG`.

## Next up (P4)

P3 is complete: the `make` provider, the list buffer and the Embark
integration all landed. What remains is packaging and process:

1. CI: a GitHub Actions workflow running `nix flake check` (and
   `--all-systems`) on the pull request.
2. MELPA: settle the license and author questions under "Open
   questions", then open the submission.
3. ECA skills under `.eca/skills/<skill>/SKILL.md`, once that layout is
   confirmed.

## Answering the P2 questions (now settled)

Both open questions that blocked P2 were settled by measurement, not by
assumption; the numbers and shapes are in "Findings" below.

- `homeConfigurations`: nix reports the whole output as
  `{"type": "unknown"}` instead of naming the configurations, so the
  names come from one `nix eval --json .#homeConfigurations --apply
  builtins.attrNames` (37 ms on a two-configuration flake), run only
  when that output is present.
- go-task: `--json` exists in 3.53.1 and combines with `--list-all`;
  the `task` field, not `name`, is the runnable name when a Taskfile
  sets `label:`.

## How to validate

From the worktree root (the dev shell provides Emacs with `dash`, `s`,
`package-lint`, plus `go-task`, `nixfmt`, `prek`):

```sh
direnv allow            # or: nix develop
task check              # byte-compile (warnings = errors) + package-lint + ERT
nix flake check         # the package's own checks, incl. the git hooks
```

`elisp-lint` is not part of this repository's gates; `package-lint` +
warnings-as-errors byte-compile + `ert` are, and they cover the same
ground. To run it by hand anyway:

```sh
E=$(nix build .#checks.x86_64-linux.byte-compile --print-out-paths)  # any check builds the Emacs
```

Do not rely on `/nix/store/...` paths quoted in older terminal logs —
they are garbage-collectable. Use the dev shell.

## Findings worth keeping

- **`make -qp` is not a target-listing interface.** On GNU Make 4.4.1 a
  40-line Makefile produced 1623 lines of database, in which a naive
  `^[^#\t].*:` filter yields 199 "targets": 82 dot-targets, ~85 pattern
  rules, and `MAKE_COMMAND := make` / `SHELL_RAN := yes` (assignments,
  because `:=` contains a colon). It also *runs* `$(shell touch …)` at
  parse time, exits 2 as soon as a prerequisite file is missing, and
  keeps no comments, so the `##` descriptions are lost. The provider
  reads the Makefile instead.
- **A make assignment is "reaches `=` without passing a colon"**, which
  is the only reliable way to tell `PATH = /bin:/usr/bin` from the rule
  `build: deps`; a regexp that lists the operators must try `::=`
  before `:=`, and recipe lines have to be dropped before any of it,
  because they may contain `target: text` of their own.
- **`package-lint` forbids `eval-after-load`/`with-eval-after-load`** in
  packages ("for use in configurations"). The Marginalia integration is
  therefore a load-time optional `(require 'marginalia nil t)` plus the
  public idempotent `compile-targets-marginalia-setup`. Do not
  reintroduce `eval-after-load`.
- **`json-parse-string` interns object keys in alist and plist mode.**
  `:object-type 'alist` gives *symbol* keys (`(type . "derivation")`),
  so a `(alist-get "type" …)` lookup silently finds nothing; hash-table
  mode (the default) gives string keys. The nix provider uses hash
  tables on purpose: an alist would add every flake attribute name to
  the obarray for good.
- **`nix flake show --json` on Nix 2.35 lists every system but only
  evaluates the current one**, leaving the others as `{}`. Leaves are
  plain objects carrying `type`/`name`/`description` with no `children`
  wrapper, so a namespace is "an object with no `type`". The provider
  drops the system level and dedupes keys, so `.#<name>` stays one
  candidate per package.
- **nix collapses an output it does not know into a single leaf.**
  `homeConfigurations` comes back as `{"type": "unknown"}`, not as a
  namespace of configuration names, so the names need `nix eval
  --apply builtins.attrNames`. A leaf with an empty attribute path must
  be dropped: `.#` plus nothing is not an installable.
- **`nix flake show` is all-or-nothing**: one un-evaluable output fails
  the whole call, which is why `nix flake check` is offered regardless.
- **go-task's `name` is the label, `task` is the runnable name.** A
  Taskfile that sets `label:` reports the label in `name`, so using it
  would generate `task <label>` and fail. `--list-all` is what shows
  tasks without a `desc:`.
- **`split-string` clobbers the match data.** Reading
  `(match-beginning 0)` *after* `split-string` returned the wrong
  offset and truncated a description to one character; capture the
  offsets before splitting.
- **`yaml-parse-string` in alist mode returns symbol keys and vectors**
  (sequences are vectors, not lists), so `(alist-get 'repos …)` plus
  `(append seq nil)` is the shape to write against. It signals on
  malformed YAML, which is the hook the provider uses to fall back to
  the line scan.
- **Pre-commit `files` patterns are Python regexes, not Emacs regexes.**
  `\\`…\\'` anchors silently match nothing ("no files to check"); use
  `^…$`.
- **Emacs 31 `shell-quote-argument` backslash-escapes `#` and `:`**,
  turning `.#emacs` into `.\#emacs`. `compile-targets--quote-argument`
  keeps shell-safe arguments readable while still escaping what a POSIX
  shell interprets.
- **`make-process` mixes standard error into standard output** unless
  `:stderr` names a buffer, and its default sentinel inserts a
  "Process … finished" line into the process buffer. Either one breaks
  JSON/YAML parsing, so `compile-targets--process-output` gives stderr
  its own throwaway buffer and passes `:sentinel #'ignore`.
- **`(setf (accessor struct) value)` returns VALUE, not the struct**, so
  `(if condition it (setf ...))` replaces a target with whatever was
  assigned — that bug turned a target into a directory string and was
  caught by the "provider leaves `:directory` nil" test. Use an explicit
  `dolist`/`progn` when normalising a list of structs.
- **`nix fmt` once timed out** resolving its pinned `nixfmt`; the dev
  shell's `nixfmt` formatted the same file instantly. If `task fmt`
  misbehaves, use the dev shell.
- **The ERT fixture macro quotes its file alist itself**, so tests pass a
  literal `(("path" . "contents"))`; entries must be dotted pairs.
- **`trivialBuild` + `packageRequires`** wires `dash`/`s` into both the
  byte-compile step and the runtime wrapper; the overlay uses
  `emacsPackages.overrideScope` rather than replacing `emacs`.
- **`git worktree add --orphan -b <branch>`** is how the empty repository
  got its first commit; a plain `worktree add` fails while `HEAD` is
  unborn.
- **`tabulated-list-mode` in Emacs 31 keeps its header out of the
  buffer.** `tabulated-list-init-header` sets the *header line*, so
  `tabulated-list--header-string` stays nil and `point-min` is the first
  entry, not a header line. A test that assumed otherwise found the first
  target at `point-min`; "no target under point" is therefore tested on
  an empty listing.
- **`special-mode` sets `buffer-read-only`**, so filling a
  `with-output-to-temp-buffer` buffer and switching to `special-mode` has
  to happen in that order (or with `inhibit-read-only` bound); otherwise
  the first `insert` signals `buffer-read-only`.
- **A file that another file in the same package loads must not
  `require` back.** `require` signals `Recursive ‘require’ for feature
  …` instead of reusing the half-loaded file. That is why
  `compile-targets-embark.el` declares the core functions it uses with
  `declare-function` and requires the list buffer only inside the
  exporter, where the core has long finished loading.
- **An optional integration has to byte-compile without its package.**
  MELPA byte-compiles with only `Package-Requires` installed, so a
  top-level `(require 'embark)` in `compile-targets-embark.el` would fail
  the build.  Embark's variables are declared with valueless `defvar`s and
  its keymap is built inside `compile-targets-embark-setup`, and the
  flake's Emacs carries `embark` only so the integration's tests run
  instead of being skipped.
- **Embark quits the minibuffer before it runs an action.**
  `embark-quit-after-action` defaults to `t`, and `embark--quit-and-run`
  calls `minibuffer-quit-recursive-edit` and then runs the action from
  `embark--run-after-command`, so by the time `i`, `w` or one of our own
  actions resolves its candidate the `let` around `completing-read` has
  already been unwound.  On top of that, a completion UI may hand over a
  bare string: vertico's selected candidate is a `substring` of the
  minibuffer contents, with no text properties.  Both halves of the
  resolution failed at once in real use, and no test saw it because every
  test resolved its candidate *inside* the prompt.  The session is
  therefore a global that each `compile-targets-read` replaces, and there
  is a regression test that resolves a plain candidate string after the
  read has returned.

## Where the original brief stands

| Requirement | State |
| --- | --- |
| `completing-read` interface over discovered targets | done: reader, presentation and discovery (P1) |
| Own folder, own README, own repo | done: own repository, MELPA-flat layout, Markdown docs |
| project.el now, other project solutions later | `compile-targets-project-root-function`; projectile snippet in README |
| MELPA standards | headers, `package-lint`, hooks, hard rules in `AGENTS.md`; license open |
| Tests | ERT suite + three flake checks + pre-commit hooks |
| Embark integration | done: actions, exporter, target finder, `RET` default action (P3) |
| Target list buffer | done: `compile-targets-list`, also the Embark export (P3) |
| Marginalia annotations | done: `compile-target` category, cycle order recorded |
| pre-commit / nix flake / go-task targets | done: discoverable and runnable (P2) |
| Make targets | done: `make` provider, reading the Makefile (P3) |
| Tools that walk up vs. current dir only | solved by the directory invariant (`DESIGN.md` §6) |
| Extensible target system | provider structs + registry + declarative markers |
| Own `flake.nix` with overlay + pre-commit | done |
| `Design` doc with Mermaid | `DESIGN.md` |
| `AGENTS.md` file | done |
| ECA **skills** file(s) | **outstanding** (P4; intended `.eca/skills/<skill>/SKILL.md`) |
| Temporary progress doc | this file |

## Open questions

- **License for MELPA.** MIT is in place and GPL-compatible, but MELPA's
  guidance prefers GPL-3.0-or-later. Decide before the MELPA PR;
  switching later touches every header.
- **Author/copyright name.** Headers and `LICENSE` still say
  `fourleafclover` (personal handle) while the repository is owned by the
  `four-leaf-clover-uk` org. Keep as-is or rename to the org?
- **`homeConfigurations` shape.** Settled in P2: nix reports the whole
  output as `{"type": "unknown"}` rather than naming the configurations,
  so the provider asks one `nix eval --apply builtins.attrNames` (37 ms
  on a two-configuration flake). Verified against a fixture flake with
  `nixosConfigurations` and `homeConfigurations` outputs, not against a
  real home-manager flake — re-check when one is at hand.
- **go-task JSON flag.** Settled in P2: `--list --json` and
  `--list-all --json` both work on go-task 3.53.1; the text fallback is
  kept for older versions, and both paths are tested.
- **No-cache discovery cost.** `nix flake show --json` measured ~2.5 s
  warm on a mid-sized flake, paid on every invocation by design; in this
  repository it is ~0.1 s once nix's own eval cache is warm.
- **CI workflow.** `nix flake check` already covers tests, package-lint,
  byte-compile and hooks; a GitHub Actions file that runs it (and
  `nix flake check --all-systems`) is still missing.
- **Skills layout.** Confirm `.eca/skills/<skill>/SKILL.md` before
  creating them.
- **Pushing.** `compile-targets` is committed but unpushed, and `origin`
  is SSH (`git@github.com:four-leaf-clover-uk/compile-targets.git`).

## Deliberate deviations

- **Markdown docs** (`README.md`, `DESIGN.md`, `AGENTS.md`) instead of
  Org, so Mermaid renders on GitHub and the files read as source in any
  editor or forge.
- **go-task instead of Make**: the developer interface is
  `taskfile.dist.yaml` (lowercase `.yaml`, with a git-ignored local
  override); there is no `Makefile`.
- **Generated files are not committed**: `.pre-commit-config.yaml` is
  produced by `git-hooks.nix` on shell entry and ignored, rather than
  tracked like a hand-written config.
- **No caching, no async**: deliberate for the first build
  (`DESIGN.md` §9), with the seam left open.

## Verification log

Last run in this repository, after P3:

| Check | Command | Result |
| --- | --- | --- |
| Formatting | `nixfmt --check flake.nix` | pass |
| Flake eval | `nix flake check --no-build` | pass |
| Checks | `nix flake check` (tests, package-lint, byte-compile, hooks) | pass, "all checks passed!" |
| Hooks | `nix build .#checks.…pre-commit` | pass (nixfmt, statix, deadnix, typos, package-lint, ert, hygiene) |
| ERT | 58/58 in the flake's Emacs | pass, 0 skipped (Embark installed) |
| Byte-compile | `byte-compile-error-on-warn` on the seven package files | pass |
| package-lint | main file only (providers and integrations covered by byte-compile) | pass |
| Task file | `task check` (compile + lint + test) | pass |
| `typos`/`deadnix`/`statix` | via the hooks | pass (after correcting the spelling of `browsable` in two places) |

Manual check of the Embark integration, in batch Emacs with `embark`
(20251118.111) on the load path, since it is not part of the current dev
shell until the flake change is rebuilt: setup registers the keymap,
exporter, default action and finder exactly once even when called twice;
the keymap's parent is `embark-general-map` and `RET` is
`compile-targets-embark-run`; a candidate resolves through its property
and, with the property stripped, through the session alist *after* the
read has returned; the exporter fills `*Compile Targets*` in
`compile-targets-list-mode` and drops a candidate it cannot resolve.
The first interactive trial found the opposite: with Embark quitting the
minibuffer before the action ran, and with a completion UI handing over a
property-less candidate, neither path resolved — hence the session
rewrite described in the findings.

Manual checks against the real tools (no fixtures) after P2:

| What | Command | Result |
| --- | --- | --- |
| nix provider on this flake | `compile-targets-nix--targets` in batch Emacs | `flake check`, 4 checks, `build .#default`, `build .#compile-targets`, `develop .#default` |
| nix provider on a fixture flake with configurations | same, on a flake with `nixosConfigurations` and `homeConfigurations` | both offered with the right installables; the `nix eval` fallback fired |
| go-task provider | `compile-targets-go-task--targets` on this repository and on a fixture Taskfile | real tasks with descriptions; `label:` ignored in favour of the runnable name |
| pre-commit provider | `compile-targets-pre-commit--targets` on a fixture config, with and without `yaml.el` on the load path | same ids both ways, names only with `yaml.el` |
| make provider | `compile-targets-make--targets` on two hand-written Makefiles (GNU Make 4.4.1) | exactly the rule targets, `##` descriptions kept; assignments, dot-targets, patterns, template bodies and recipe text all rejected; both `ifeq` branches listed |

## Exit criteria for deleting this file

- [x] P1–P3 complete: discovery, all four providers, list buffer, Embark
- [ ] CI workflow added and green on the pull request
- [ ] ECA skills written
- [ ] MELPA submission opened (license question resolved)
- [ ] No remaining checklist items or open questions above
