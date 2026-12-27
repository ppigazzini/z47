# Build And Source Layout

This page is the canonical z47 build-entrypoint, ownership, and source-layout
contract for the live repository. Use it for the `zig build` targets, the
one-command local gate, the tracked source domains, the checked-in pins, and the
build outputs.

Read [project-and-upstream.md](project-and-upstream.md) first. This page
starts after the project and ownership boundary are already clear.

Last verified: 2026-10-23, Zig `0.17.0` stable. The upstream pin is
`UPSTREAM_COMMIT` in `../.github/project/upstream-pin.env`; this page does not
repeat it.

## Build At A Glance

- `build.zig` is the canonical maintained entrypoint. The repo-root `build.zig`
  stays small and routes work into `build/`.
- The calculator core is fully ported to Zig: `zig build sim`, `zig build dmcp`
  and `zig build dmcp5` compile no hand-written first-party calculator C, only the
  generator-emitted C listed in [the project page](project-and-upstream.md).
- `build/` holds the Zig build system, the Zig host/firmware/testSuite HAL
  replacements, and the parity harnesses (with their C) under `build/tests/`; the
  ported calculator core lives under `src/`.
- Retained C is explicit; [the project page](project-and-upstream.md) lists what the host
  and firmware still compile and link, and the first-party C that remains in the
  tree for verification.
- Imported upstream paths route through `UPSTREAM_ROOT` in
  `../.github/project/upstream-pin.env`; the current value `upstream` mounts the
  imported baseline under `upstream/`, which leaves the canonical `src/` and
  `docs/` names free for z47's own owners. The imported `Makefile` and Meson
  files stay audit and parity references, not the maintained control plane.
- Host, docs, firmware, packaging, and generator work all route through
  `zig build`. Build output goes to `zig-out/`, which is gitignored.

## Canonical Build Entrypoints

Lead with these. The full set is in [zig-build-graph.md](zig-build-graph.md)
and live `zig build --help`.

| Command | What it does |
| --- | --- |
| `zig build` / `zig build sim` | canonical host simulator build (C47) |
| `zig build simr47` / `zig build both` | R47 simulator / build both simulators |
| `zig build t47` | the R47 simulator built with `-DT47`, as upstream's `make t47` builds it, installed as `t47` |
| `zig build t47dm42` | the C47 simulator built with `-DT47` and the memory of the DM42, as upstream's `make t47dm42` builds it, installed as `t47dm42` |
| `zig build test` | the shared upstream testSuite, run unmodified |
| `zig build test:unit` | native Zig unit tests, no C oracle |
| `zig build generated` | regenerate the host generator outputs (gitignored, under `upstream/src/generated/`) and the tracked `build/generated/testPgms.bin` |
| `zig build constants`, `zig build catalogs`, `zig build fonts`, `zig build testPgms` | individual generator lanes |
| `zig build docs` | docs build for the imported `upstream/docs/code` tree |
| `zig build dmcp`, `zig build dmcpr47`, `zig build dmcp5`, `zig build dmcp5r47` | firmware targets (DMCP and DMCP5, C47 and R47) |
| `zig build dmcp_pkg1`, `zig build dmcp_pkg2`, `zig build dmcp_pkg3`, `zig build dmcp_pkgs_all` | DM42 package 1-3 variants of `dmcp` (the local gate links all three) |
| `zig build dist_linux`, `zig build dist_macos`, `zig build dist_windows` | host-package build on the matching host OS |
| `zig build clean` | clear derived build state |

Verification entrypoints:

- `PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh`: the local
  gate, run before pushing; [the tests page](tests-and-verification.md) lists what it runs
  and what only CI runs.
- the per-owner parity and oracle lanes (for example `zig build calc_state_parity`,
  `zig build math_command_wrappers_parity`) check each Zig owner against its
  retained upstream C, bounded by the cases each lane drives (`eigen_golden` is
  a golden oracle against math-truth values, not the C); see
  [tests-and-verification.md](tests-and-verification.md).

## Top-Level Locality Map

Use this compact map first when triaging where a change belongs.

| Bucket | Canonical source | Action rule |
| --- | --- | --- |
| z47-owned control roots | `../.github/project/source-ownership.txt` (`[z47-owned]`) | Place new maintained build, runtime-Zig, CI, and docs logic here. |
| imported upstream roots | `../.github/project/source-ownership.txt` (`[imported-upstream]`) -- a single root, `upstream/`, since the imported tree was nested | Treat as imported baseline; change only with an explicit reviewed exception. |
| local environment and build-output roots | live worktree (`.zig-cache`, `zig-out`, and other ignored paths) | Keep untracked and out of policy claims; do not treat as owned source roots. |

The guard prints the live counts, so read them from it rather than from this page:

```bash
bash .github/project/check-source-ownership.sh check
# Tracked source ownership roots: z47=<n> imported=<n> approved-imported-additions=<n>
```

Root-clutter guardrails:

- `.github/project/check-source-ownership.sh` rejects missing or unclassified
  tracked top-level roots, and (in `check` mode) an approved exception that no
  added imported path falls under.
- `.github/project/source-ownership.txt` is the single classification surface
  for owned versus imported tracked roots (including the reviewed
  `[approved-z47-additions-under-imported]` exceptions).
- avoid adding new top-level roots; prefer adding paths under the existing
  `build/`, `src/`, `.github/`, or `docs/` trees.

## Repo-Owned Source Domains

The ported calculator core lives under `src/`, split into three zones. The
zone split is the architectural one; the per-domain build objects under
`build/` are a separate carving and do not have to agree with it.

| Zone | Role |
| --- | --- |
| `abi/` | the hand-maintained ABI mirror types (checked by `zig build abi-layout-parity`), the constants blob accessors, the shared C-ABI bindings (`runtime.zig`'s upstream prototypes, `registers.zig`'s register accessors and registers.c queries), the std-only value helpers `test:unit` runs, and the core-to-shell host-hook table |
| `core/` | the headless calculator: `numeric/`, `state/`, `persist/`, `text/`, `analysis/`, `program/`, `memory/`, `input/`, `hal/` |
| `shell/` | the interactive surface: display, softmenus, plotting, printing, browsers, the matrix editor, and the keyboard/program-entry frontends |

`src/frontier.zig` sits beside them as the frontier object's module root: it
force-imports owners so they reach the build even when nothing names them, and it
still holds owner code of its own (`awk -F'\t' '$2 ~ /(^|;)frontier(;|$)/'
.github/project/upstream-correspondence.tsv` lists the C files it co-owns).

`core/` may not `@import` a `shell/` source file. `check-core-shell-severance.py`
(inside the local gate) is what holds that line; see
[zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md).

Counts move every week, so this page states the method rather than the number:

```bash
git ls-files 'src/**/*.zig' 'src/*.zig' | wc -l          # owners in total
git ls-files 'src/core/**/*.zig' | cut -d/ -f3 | sort | uniq -c   # per core domain
git ls-files 'build/**/*.zig' 'build/*.zig' | wc -l      # build-side files
```

`build/` holds the host, firmware, distribution, generator, and test build
registration plus the Zig host, firmware, and testSuite HAL replacements. Its top
level includes `host.zig`, `firmware.zig`, `dist.zig`, `common.zig`,
`abi_host.zig`, `object_manifest.zig`, `zig_dist.py`, the four
`firmware_*_runtime.zig` HAL files (audio, io, print_ir, console), and the
`host/`, `firmware/`, `tools/`, `tests/`, `generated/`, and per-domain
subdirectories.

## Build-Relevant File Layout

```text
repo root
|- build.zig
|- build.zig.zon
|- build/
|  |- common.zig
|  |- host.zig
|  |- firmware.zig
|  |- dist.zig
|  |- abi_host.zig
|  |- object_manifest.zig
|  |- firmware_audio_runtime.zig
|  |- firmware_io_runtime.zig
|  |- firmware_print_ir_runtime.zig
|  |- firmware_console_runtime.zig
|  |- zig_dist.py
|  |- host/
|  |- firmware/
|  |- tools/
|  |- tests/
|  |- generated/          (z47's own testPgms baseline)
|  |- constants/
|  |- shortint/
|  |- state/
|  |- solver/
|  |- mathematics/
|  |- frontier/
|  `- ui/
|- src/
|  |- abi/
|  |- core/
|  |- shell/
|  `- frontier.zig
|- .github/
|  |- zig-toolchain.env
|  |- workflows/
|  `- project/
|     |- upstream-pin.env
|     |- upstream-port-ledger.tsv
|     |- check-upstream-port-ledger.py
|     |- source-ownership.txt
|     |- check-source-ownership.sh
|     |- zig-c-boundaries.txt
|     |- check-zig-c-boundaries.sh
|     |- report-c-dependency-status.py
|     |- run-local-gate.sh
|     |- run-host-parity-battery.sh
|     `- upstream-resync-runbook.md
|- docs/
|- .gitmodules            (root exception: git reads it only here)
|- .gitattributes         (root exception: repo-wide line-ending policy)
`- upstream/              (the imported tree; UPSTREAM_ROOT)
   |- docs/code/
   |  |- conf.py
   |  |- Doxyfile
   |  `- requirements.txt
   |- src/
   |  |- c47/
   |  |- c47-gtk/
   |  |- c47-dmcp/
   |  `- c47-dmcp5/
   |- dep/
   |  |- decNumberICU/
   |  |- DMCP_SDK/
   |  `- DMCP5_SDK/
   |- res/
   |- LIBRARY/
   |- subprojects/        (gmp-6.2.1.wrap and the packagefiles/ overlay the firmware GMP build reads)
   |- Makefile
   |- meson.build
   |- meson_options.txt
   `- tag2ver.py
```

The `.github/project/` list above is a triage subset; that directory also carries
the C-dependency baselines and allowlists, the
idiom ratchet, and other governance guards. Run `ls .github/project/` for the
full set.

## Checked-In Defaults And Pins

Checked-in build defaults come from these tracked files:

- `../.github/zig-toolchain.env`: pins the stable Zig release (plus the audited
  Zig master snapshot used by the non-blocking compatibility lane and the
  setup-zig action ref)
- `../build.zig.zon`: pins the build's one package dependency, the official
  `translate-c` package, by tag, commit and content hash. `zig build` fetches it
  and its `aro` dependency into the global Zig cache and the ignored `zig-pkg/`
  directory, so the first build on a machine needs the network
- `../.github/project/upstream-pin.env`: pins the imported upstream commit,
  repository URL, branch, and the imported upstream root
  (`UPSTREAM_ROOT=upstream`)
- `../.github/project/upstream-port-ledger.tsv`: the maintainer triage ledger for
  the current pin and later audited upstream commits
- `../.github/project/check-upstream-port-ledger.py`: validates ledger shape,
  pinned-commit coverage, and pin-plus-ledger co-updates
- `../.github/project/imported-tree-divergences.txt` and
  `../.github/project/check-imported-tree-pin.py`: the upstream paths deliberately
  not carried (or patched), and the guard that holds every other imported path
  byte-identical to `UPSTREAM_COMMIT`
- `../.github/project/c_dependency_audit.py`: shared path extraction and
  classification logic for tracked first-party C telemetry. It exits on a config
  with a missing or unknown key, or with a `scan_globs` entry that matches no file
- `../.github/project/c-dependency-first-party-baseline.txt` and
  `../.github/project/c-dependency-product-first-party-baseline.txt`: the tracked
  first-party C baselines the Phase I policy check compares against
- `../.github/project/report-c-dependency-status.py`: prints split first-party C
  metrics for the active product-build and parity/oracle/test buckets
- `../.github/project/report-upstream-refresh.py`: summarizes new upstream
  commits, changed imported paths, and z47-owned touchpoints before a refresh
  lands
- `../.github/project/source-ownership.txt` and
  `../.github/project/check-source-ownership.sh`: the tracked top-level ownership
  classification and its guard
- `../.github/project/workflow-imported-root-paths.sh`: resolves the
  workflow-owned imported-root paths used by docs install, generated-artifact
  proof, and host package staging
- `../.github/project/zig-c-boundaries.txt` and
  `../.github/project/check-zig-c-boundaries.sh`: the approved checked-in
  `translate-c` roots and direct `extern` boundary files, and their guard
- `../upstream/docs/code/requirements.txt`: lists the Python packages
  `zig build docs` needs (`breathe`, `furo`; the step also checks for `sphinx`,
  and needs `python3` and `doxygen` on `PATH`)

The live project-specific Zig options are:

- `-Dci-commit-tag=<string>`: optional version tag for packaging and for every
  version string the build stamps (default empty)
- `-Draspberry=<bool>`: Raspberry Pi layout switch, default `false`
- `-Ddecnumber-fastmul=<bool>`: `DECNUMBER_FASTMUL` switch, default `true`
- `-Ddmcp-package=<int>`: DMCP package selector for `dmcp` and `dmcpr47`,
  default `4`
- `-Doptimize=<debug|safe|fast|small>`: the host optimize mode (the firmware is
  always built `small`)
- `-Dpgm=<file.p47>`: the program the `pgm_run` lane loads and runs
- `-Dhwtest-port=<device>`: the serial device of the calculator that `c47test` and
  `r47test` drive
- `-Dt47-dsl=<bool>`: whether the host simulators carry the T47 DSL, default
  `true` when `upstream/dep/jimtcl` is checked out, as upstream's `meson.build`
  decides it

## Build Outputs

The live Zig build graph installs into `zig-out/`, which is gitignored along with
`.zig-cache/`. Keep the maintained docs focused on the public `zig build`
entrypoints and the tracked source surfaces they act on, not on ignored
build-output directories.

## File Naming Conventions

Use one naming stratum per file. The suffixes below are the layout-visible part
of that contract; the deeper layer-scoped casing policy is in the Naming Rules
of
[zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md).

- semantic owner files use the domain name directly, for example
  `src/frontier.zig`, `src/core/persist/calc_state.zig`, and
  `src/shell/audio/tone.zig`
- direct legacy-boundary Zig seams use `*_runtime.zig`, for example
  `src/core/persist/calc_state_runtime.zig` and
  `src/core/state/runtime/stack_runtime.zig`
- `*_runtime.zig`, `pub export`, `extern`, ABI mirror types, and
  legacy public names may keep upstream-compatible spellings where ABI stability
  or upstream tracking requires them
- do not force one repo-wide casing rule across owner, runtime, and export
  layers; the repo needs layer-specific rules, not global churn

Avoid historical mixed forms such as `*_owned_export.zig` and owner-file
`*_entries.zig` suffixes. Keep upstream-compatible spellings at the legacy
boundary or export surface, not in the semantic owner filename.

## Local Maintainer Flow

1. Ensure `zig version` matches the checked-in pin in
   `../.github/zig-toolchain.env`.
2. Ensure host prerequisites are installed for the lane you plan to run.
3. Run the smallest focused lane first, usually `zig build test:unit`, a single
   owner parity lane (for example `zig build stack_state_parity`),
   `zig build generated`, `zig build docs`, or one firmware target.
4. Rerun the broader host or package lane only after the focused lane passes.
5. Before pushing (especially after an upstream resync) run
   `PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh`. It covers
   the Linux governance, host-parity and firmware-link lanes; the rest, including
   the Windows LLP64 and macOS lanes, runs only in CI.

## Generated And Cleaned Surfaces

`zig build generated` regenerates the generated calculator sources (gitignored,
under `upstream/src/generated/`) and the tracked `build/generated/testPgms.bin`.
`zig build clean` clears derived build state; after a clean-based lane, rerun
`zig build generated` before checking generated diffs or committing generated
output changes. Change canonical owner paths first and never patch generated
outputs by hand.

## Practical Maintenance Rules

- Keep `build.zig` small. Push domain-specific logic down into `build/`.
- Add new z47-owned build logic under `build/` or `.github/`, new live
  runtime Zig under `src/`, and do not place new z47-owned files under
  imported upstream-shaped directories without a reviewed exception.
- Keep retained C dependencies explicit. Do not imply a pure-Zig state while the
  build still compiles decNumberICU or links GTK, GMP, FreeType, or the hardware
  SDKs.
- Use a linked worktree to rehearse an `upstream/master` refresh instead of
  repurposing the active coding tree.
- Run `../.github/project/report-upstream-refresh.py` after fetching
  `upstream/master` so the refresh review records new commits, changed imported
  paths, and likely z47-owned follow-up surfaces before the pin moves.
- Run `../.github/project/report-c-dependency-status.py` when a maintainer report
  or closure claim needs live split first-party C telemetry; keep the active
  product-build and parity/oracle/test buckets separate.
- Keep `../README.md`, `docs/`, and the live `zig build --help` surface
  aligned when target names or options change.
- Keep imported upstream build files readable and auditable even when they are no
  longer the maintained control plane.
- Keep docs, CI workflows, and pins aligned in the same change when a contract
  changes.
