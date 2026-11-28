# Progress

> **This file is temporary.** It tracks the initial build of
> `compile-targets` and is deleted once the exit criteria at the bottom
> are met. It is not part of the package's public documentation: durable
> design lives in [`DESIGN.md`](DESIGN.md), the user-facing contract in
> [`README.md`](README.md), and agent conventions in
> [`AGENTS.md`](AGENTS.md).

Last updated: repository created, package migrated, P0 committed on the
`compile-targets` branch.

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

> **Next session starts with a human review of P0.** Do not begin P1 —
> do not edit code — until that review is done and its findings are
> answered. When the review produces changes, land them before starting
> new work.

## Working tree state

- `main`: one commit (`Initial commit`) containing `LICENSE` and
  `.gitignore`. Nothing else.
- `compile-targets`: one commit on top of `main`
  (`Add compile-targets package`) containing the whole package, and a
  clean working tree.
- Verified in this repository: `nix flake check` (checks + every hook),
  `nix develop --command task check` (byte-compile, package-lint, ERT
  10/10).
- `.pre-commit-config.yaml` is **generated** by `git-hooks.nix` when the
  dev shell loads (headed `DO NOT MODIFY`) and is committed, matching the
  old config repo's convention. Regenerate by re-entering the shell.
- **Nothing is pushed.** `origin` has no refs yet, so there is no PR
  until `git push -u origin compile-targets` is run. Do not push without
  being asked.
- The dev shell warns that it cannot install the repo-local git hooks
  because a **global `core.hooksPath`** is configured. That is the
  machine's setup and was left alone; commits skip the repo-local hook
  unless `core.hooksPath` is overridden per repository.
- The NixOS config repo no longer vendors the package; it consumes this
  repository as a `path:` flake input (see the next section).

## Phase status

| Phase | Content | State |
| --- | --- | --- |
| P0 | Skeleton: docs, packaging, flake, Taskfile, Nix wiring, ERT harness | **done** |
| — | Repository creation, `main` + `compile-targets` worktrees, migration | **done** |
| P1 | Core: process helper, marker walker, real discovery, run/rerun | next |
| P2 | Providers: `nix`, `pre-commit`, `go-task` | not started |
| P3 | `make` provider, `compile-targets-list` buffer, Embark integration | not started |
| P4 | CI workflow, MELPA submission, ECA skills | not started |

## Migration record

What was done, so a later reader can tell history from intent:

- Created the bare repository's primary branch: `git worktree add
  --orphan -b main .git_main`, containing `LICENSE` and `.gitignore`
  only, so the pull request is "the package arrives", not a diff against
  a partially-duplicated skeleton.
- Created the development worktree: `git worktree add
  .git_compile-targets -b compile-targets main`.
- Copied the package from the NixOS config repo
  (`packages/compile-targets/`) to the worktree root, dropping stray
  `result*` build symlinks. The MELPA-flat layout meant nothing needed
  restructuring.
- Rewrote every repository URL from the old assumed
  `fourleafclover/compile-targets` to
  `four-leaf-clover-uk/compile-targets`: four `;; URL:` headers, the
  flake's `meta.homepage`, and the three README install snippets.
- Left `Author:`/`Copyright` as `fourleafclover` (the personal handle)
  while the repository is org-owned; see the open questions.

## How the NixOS config repo consumes it

The config repo (`~/src/fourleafclover--nix-config__home__code/.git_compile_targets`)
no longer vendors the package. Its `packages/compile-targets/` copy is
deleted and `modules/emacs/compile-targets.nix` now declares a flake
input:

```nix
flake-file.inputs.compile-targets = {
  url = "path:/home/clover/src/four-leaf-clover-uk--compile-targets__home__code/.git_compile-targets";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Notes for whoever picks that side up:

- The path must be **absolute**. `path:` inputs are resolved against the
  store copy of the config repo's flake, so a relative `../../` escapes
  to `/nix` instead of finding the sibling worktree (tried, failed).
- It takes `inputs.compile-targets.packages.<system>.compile-targets`
  rather than the package's `overlays.default`: an aspect's `pkgs` does
  not necessarily carry the aspect's own `nixpkgs-overlays`, so the
  package output avoids depending on overlay ordering.
- `checks.compile-targets-tests` re-exports `inputs.compile-targets.checks.<system>.tests`,
  so the config repo's `nix flake check` still runs this suite.
- Verified there: `nix flake check --no-build`, `nix build .#emacs`
  (package installed + native-compiled) and
  `nix build .#checks.x86_64-linux.compile-targets-tests` (10/10).
- Because the input is a mutable `path:`, changes here may need
  `nix flake lock --update-input compile-targets` on the config side
  before they are picked up.
- **Later:** when both repositories are on `main`, change the url to
  `github:four-leaf-clover-uk/compile-targets` and delete the config
  repo's caveats about `path:` in `modules/emacs/compile-targets.nix`
  and `docs/architecture.org`.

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

**Implemented but untested**:

- `compile-targets--execute` (binds `default-directory`, pushes
  `compile-history`, calls `compile`) — needs a `cl-letf` test on `compile`
- `compile-targets-rerun-last`
- `compile-targets-run` — correct as far as it goes, but it inherits the
  stub below, so it currently raises "No compile targets found"

**Stubbed** (body is `nil` with a P1/P2 note):

| Function | Lands in |
| --- | --- |
| `compile-targets-discover` | P1 |
| `compile-targets-nix--targets` | P2 |
| `compile-targets-pre-commit--hooks`, `compile-targets-pre-commit--targets` | P2 |
| `compile-targets-go-task--tasks`, `compile-targets-go-task--targets` | P2 |

Provider *registration* is real and tested: each file registers its
markers (`flake.nix`; `.pre-commit-config.yaml`; the four `Taskfile.*`
spellings) and a `:documentation` string.

Tests: `test/compile-targets-test.el`, 10 `ert-deftest`s covering command
quoting (safe, escaped, string passthrough), registry replace/available
filtering, provider self-registration, the reader, annotations, project
root detection, and the discovery stub. Fixtures use
`compile-targets-test--with-temp-project` (dotted-pair alist, quoted
internally).

Not created yet: `compile-targets-embark.el`, the
`compile-targets-list` buffer, a `make` provider, ECA skills,
`.github/workflows/`, `CHANGELOG`.

## Next up (P1)

1. `compile-targets--process-output` — `make-process` +
   `accept-process-output` with `compile-targets-process-timeout`
   (default 10 s), remote-aware, returning `(exit-code . stdout-or-nil)`.
   This is the single seam every provider test stubs; nothing else may
   shell out.
2. Marker walk — ancestor chain via `locate-dominating-file` plus a
   bounded, `project-files`-based project-tree walk (fallback
   `directory-files-recursively`), pruning VCS/build directories, dedupe
   on `(provider . directory)`.
3. `compile-targets-discover` — filter by
   `compile-targets-enabled-providers` and `available-p`, lazily load
   providers, collect, sort alphabetically.
4. `compile-targets--execute` — already written; add a test asserting
   the command string, the directory and the `compile-history` entry.
5. `compile-targets-rerun-last` — test that the original directory is
   reused.
6. Tests for the walker with fixture trees (nested markers, pruned dirs,
   duplicate ancestors).

## How to validate

From the worktree root (the dev shell provides Emacs with `dash`, `s`,
`package-lint`, plus `go-task`, `nixfmt`, `prek`):

```sh
direnv allow            # or: nix develop
task check              # byte-compile (warnings = errors) + package-lint + ERT
nix flake check         # the package's own checks, incl. the git hooks
```

`elisp-lint` (the NixOS config repo's hook) is not part of this
repository's gates; `package-lint` + warnings-as-errors byte-compile +
`ert` are, and they cover the same ground. To run it by hand anyway:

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
| `completing-read` interface over discovered targets | reader + presentation done; discovery is P1 |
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
  3.53.1 (available in the store); this repository's own `Taskfile.yml`
  is a ready-made fixture with descriptions.
- **No-cache discovery cost.** `nix flake show --json` measured ~2.5 s
  warm on a flake of the config repo's size, paid on every invocation by
  design.
- **CI workflow.** `nix flake check` already covers tests, package-lint,
  byte-compile and hooks; a GitHub Actions file that runs it (and
  `nix flake check --all-systems`) is still missing.
- **Skills layout.** Confirm `.eca/skills/<skill>/SKILL.md` before
  creating them.
- **Pushing.** `compile-targets` is committed but unpushed, and `origin`
  is SSH (`git@github.com:four-leaf-clover-uk/compile-targets.git`).

## Deliberate deviations from the old config repo

- **Markdown docs** (`README.md`, `DESIGN.md`, `AGENTS.md`) instead of
  Org, so Mermaid renders on GitHub and the files survive the move to a
  repository of their own.
- **go-task instead of Make**: the developer interface is
  `Taskfile.yml`; there is no `Makefile`.
- **No caching, no async**: deliberate for the first build
  (`DESIGN.md` §9), with the seam left open.

## Verification log

Last run in this repository, after the migration:

| Check | Command | Result |
| --- | --- | --- |
| Formatting | `nixfmt --check flake.nix` | pass |
| Dead code | `deadnix flake.nix` | pass |
| Flake eval | `nix flake check --no-build` | pass |
| Checks | `nix build .#checks.…{tests,package-lint,byte-compile}` | pass |
| Hooks | `nix build .#checks.…pre-commit` | pass (nixfmt, statix, deadnix, typos, package-lint, ert, hygiene) |
| ERT | 10/10 | pass |
| Byte-compile | `byte-compile-error-on-warn` on the four package files | pass |
| package-lint | main file only (providers covered by byte-compile) | pass |
| Taskfile | `task --list`, `task --dry {compile,lint,test,check}` | pass |

## Exit criteria for deleting this file

- [ ] P1–P3 complete: discovery, all four providers, list buffer, Embark
- [ ] CI workflow added and green on the pull request
- [ ] ECA skills written
- [ ] MELPA submission opened (license question resolved)
- [ ] No remaining checklist items or open questions above
