# Progress

> **This file is temporary.** It tracks the initial build of
> `compile-targets` and is deleted once the exit criteria at the bottom
> are met. It is not part of the package's public documentation: durable
> design lives in [`DESIGN.md`](DESIGN.md), the user-facing contract in
> [`README.md`](README.md), and agent conventions in
> [`AGENTS.md`](AGENTS.md).

Last updated: P1 done and verified on 2026-11-29. The discovery rule was
refined while P1 was being built — see "Discovery scope" below — and
`DESIGN.md`, `README.md` and the core all follow the refined rule.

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

> **P0 has been reviewed (2026-11-29) and P1 is complete.** P1's
> discovery rule was refined while it was being built: upwards only,
> nearest marker per provider, bounded by the project root. `DESIGN.md`
> §4, `README.md` and the code follow the refined version — read
> "Discovery scope" below before changing any of it.

## Working tree state

- `main`: one commit (`Initial commit`) containing `LICENSE` and
  `.gitignore`. Nothing else.
- `compile-targets`: three commits on top of `main` — `Add
  compile-targets package` (the P0 package), `Land the P0 review
  findings`, and `Implement target discovery and the process helper`
  (P1). The working tree is otherwise clean; `.eca/` is untracked
  editor configuration and not part of the package.
- Verified in this repository: `nix flake check` (checks + every hook)
  and `task check` in the dev shell (byte-compile, package-lint, ERT
  24/24).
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
| P2 | Providers: `nix`, `pre-commit`, `go-task` | next |
| P3 | `make` provider, `compile-targets-list` buffer, Embark integration | not started |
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
- `compile-targets-marginalia-setup` + the load-time optional `require`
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
- `compile-targets-run` — complete, but it finds nothing yet because
  the providers are stubs (P2)

**Stubbed** (body is `nil` with a P2 note):

| Function | Lands in |
| --- | --- |
| `compile-targets-nix--targets` | P2 |
| `compile-targets-pre-commit--hooks`, `compile-targets-pre-commit--targets` | P2 |
| `compile-targets-go-task--tasks`, `compile-targets-go-task--targets` | P2 |

Provider *registration* is real and tested: each file registers its
markers (`flake.nix`; `.pre-commit-config.yaml`; all eight go-task
spellings, including the `.dist` defaults) and a `:documentation`
string.

Tests: `test/compile-targets-test.el`, 24 `ert-deftest`s. Besides the
P0 coverage (command quoting, registry replace/available filtering,
provider self-registration, the reader, annotations, project root
detection) they cover the process helper (output, non-zero exit status,
stderr discarded, timeout, missing program), the walk (nearest marker
wins, project root included, marker above the root ignored, no project
root means start directory only, start directory follows
`buffer-file-name`), discovery (one directory per provider, a provider
that signals, a target whose `:directory` was left nil, sorting) and
execution (command string, directory, `compile-history`,
`compile-targets--last-target`, re-run reuses the directory, re-run
before anything has run). Fixtures use
`compile-targets-test--with-temp-project` (dotted-pair alist, quoted
internally); the only subprocess a test starts is the Emacs binary
running the suite.

Not created yet: `compile-targets-embark.el`, the
`compile-targets-list` buffer, a `make` provider, ECA skills,
`.github/workflows/`, `CHANGELOG`.

## Next up (P2)

P1 is done and verified; the providers are next.

1. `compile-targets-nix--targets`: one `nix flake show --json` call per
   flake directory through `compile-targets--process-output`, then parse
   into `flake check`, `build .#<package>`, `run .#<app>`,
   `build .#checks.<system>.<name>`, `nixosConfigurations.<name>` and
   `homeConfigurations.<name>` targets.
2. `compile-targets-pre-commit--hooks` / `--targets`: hook ids from
   `.pre-commit-config.yaml` via `yaml.el` when present and a
   line-based scan otherwise (no subprocess), plus the two aggregate
   `pre-commit run` targets.
3. `compile-targets-go-task--tasks` / `--targets`: `task --list --json`
   with a `task --list` text fallback, namespaced tasks and aliases.
4. Answer the open questions that block P2: the `homeConfigurations`
   shape from `nix flake show`, and the go-task JSON flag against
   3.53.1.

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

- **`package-lint` forbids `eval-after-load`/`with-eval-after-load`** in
  packages ("for use in configurations"). The Marginalia integration is
  therefore a load-time optional `(require 'marginalia nil t)` plus the
  public idempotent `compile-targets-marginalia-setup`. Do not
  reintroduce `eval-after-load`.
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

## Where the original brief stands

| Requirement | State |
| --- | --- |
| `completing-read` interface over discovered targets | done: reader, presentation and discovery (P1) |
| Own folder, own README, own repo | done: own repository, MELPA-flat layout, Markdown docs |
| project.el now, other project solutions later | `compile-targets-project-root-function`; projectile snippet in README |
| MELPA standards | headers, `package-lint`, hooks, hard rules in `AGENTS.md`; license open |
| Tests | ERT suite + three flake checks + pre-commit hooks |
| Embark integration | planned for P3, action set recorded in `DESIGN.md` §7 |
| Marginalia annotations | done: `compile-target` category, cycle order recorded |
| pre-commit / nix flake / go-task targets | registered with markers; discovery in P2 |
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
- **`homeConfigurations` shape.** `nix flake show --json` reports
  `nixosConfigurations.*` as `nixos-configuration` and
  `packages`/`devShells`/`checks` as `derivation`; home-manager outputs
  are not standard flake outputs. Verify against a real home-manager
  flake in P2; fall back to `nix eval --apply builtins.attrNames` for
  those attribute sets if flake-show recurses expensively.
- **go-task JSON flag.** Verify `task --list --json` against go-task
  3.53.1 (available in the store); this repository's own
  `taskfile.dist.yaml` is a ready-made fixture with descriptions.
- **No-cache discovery cost.** `nix flake show --json` measured ~2.5 s
  warm on a mid-sized flake, paid on every invocation by design.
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

Last run in this repository, after P1:

| Check | Command | Result |
| --- | --- | --- |
| Formatting | `nixfmt --check flake.nix` | pass |
| Dead code | `deadnix flake.nix` | pass |
| Flake eval | `nix flake check --no-build` | pass |
| Checks | `nix flake check` (tests, package-lint, byte-compile, hooks) | pass, "all checks passed" |
| Version | `nix eval .#packages.x86_64-linux.default.version` | `0.1.0`, read from the package header |
| Hooks | `nix build .#checks.…pre-commit` | pass (nixfmt, statix, deadnix, typos, package-lint, ert, hygiene) |
| ERT | 24/24 | pass |
| Byte-compile | `byte-compile-error-on-warn` on the four package files | pass |
| package-lint | main file only (providers covered by byte-compile) | pass |
| Task file | `task check` (compile + lint + test) | pass |

## Exit criteria for deleting this file

- [ ] P1–P3 complete: discovery, all four providers, list buffer, Embark
- [ ] CI workflow added and green on the pull request
- [ ] ECA skills written
- [ ] MELPA submission opened (license question resolved)
- [ ] No remaining checklist items or open questions above
