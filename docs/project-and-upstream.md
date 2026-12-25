# Project And Upstream Contract

This page defines what z47 is, what it owns, what the imported upstream C47 tree
owns, and where the Zig port boundary now sits.

Read this page first. The rest of the set assumes the ownership split and the
current upstream pin are already clear.

Last verified: 2026-10-23, Zig `0.17.0` stable.

## At A Glance

- z47 is the Zig-first build, CI, packaging, documentation, and port of the
  upstream C47 calculator application.
- The calculator core is fully ported to Zig. The product builds (host simulator
  and DMCP/DMCP5 firmware) compile no hand-written first-party calculator C
  (`report-c-dependency-status.py` reports 0 active product-build first-party C
  files). Both do compile the three C data files z47's generators emit
  (`rasterFontsData.c`, `constantPointers.c`, `constantPointers2.c`), which that
  scan does not see; see
  [host-and-generated-surfaces.md](host-and-generated-surfaces.md).
- The upstream C tree (`upstream/src/`, `upstream/dep/`) is retained as a
  read-only audit input and the verification reference (the shared testSuite plus
  per-owner parity oracles). z47 never edits a tracked file in it; the generator
  steps write their gitignored outputs to `upstream/src/generated/`.
- The authoritative upstream source repository is
  `https://gitlab.com/rpncalculators/c43.git`. The GitLab path still uses the
  historical `c43` name even though the project identifies itself as C47.
- The imported upstream working tree is mounted under `upstream/`, pinned to the
  commit `UPSTREAM_COMMIT` names in `.github/project/upstream-pin.env`.
- `build.zig` is the canonical maintained build entrypoint.

## What This Repository Is

z47 is the working repository that ports the upstream C47 calculator application
to a Zig-first build and maintenance model while preserving upstream behavior,
checked by the shared testSuite and the per-owner parity oracles as far as those
lanes reach.

This repo owns:

- the repo-root `build.zig` control plane
- the ported calculator core under `src/` (the Zig owners)
- the Zig build-domain code under `build/` (host, firmware, distribution,
  generators, tests, and the Zig host/firmware/testSuite HAL replacements)
- GitHub Actions workflows, pins, governance guards, and packaging helpers under
  `.github/`
- the maintained developer-doc set under `docs/`

The imported upstream tree still owns the original calculator C sources, assets,
legacy build graph, and legacy third-party dependency layout under `upstream/`,
kept as audit and parity reference.

## What This Repository Is Not

- not a clean-room rewrite: the Zig owners are parity-gated against the imported
  upstream C, which stays in the tree as the oracle
- not pure Zig at the dependency level: the build still compiles the vendored
  `upstream/dep/decNumberICU` and links GTK 3, GMP, FreeType 2, optional PulseAudio, and
  the SwissMicros SDKs (see the dependency table below)
- not a license to treat `translate-c` as a migration path for owner logic: it
  is confined to the roots under `[translate-c-roots]` in
  `.github/project/zig-c-boundaries.txt` (the generator headers and the
  ABI-layout oracle listed there), reached only through `addTranslator` in
  `build/common.zig`
  (see
  [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md))

## Imported Upstream Baseline

The imported upstream pin is recorded in `../.github/project/upstream-pin.env`.
That file is the only place the values live; read them from it rather than from a
copy here, which is wrong from the next pin advance onward:

```bash
cat .github/project/upstream-pin.env
```

The commit is checked: `check-imported-tree-pin.py` diffs the imported tree
against `UPSTREAM_COMMIT`, and `check-upstream-port-ledger.py` requires a ledger
row for it, so the pin is a verified statement about the tree rather than a claim
beside it.

`UPSTREAM_ROOT=upstream` means the imported upstream tree is mounted under
`upstream/`, so z47's own owners can hold the canonical `src/` and `docs/`
names. That imported tree includes the source, dependency, resource, packaging,
and docs inputs under `upstream/src/`, `upstream/dep/`, `upstream/res/`,
`upstream/LIBRARY/`, `upstream/docs/`, `upstream/Makefile`,
`upstream/meson.build`, and related files. `.gitmodules`, `.gitattributes` and
`.gitignore` are root files z47 reconciles with upstream's by hand on a resync:
git reads `.gitmodules` only at the root, and the other two must cover the whole
repository, not only `upstream/`. Advancing the pin is the upstream resync flow;
see [maintainer-workflow.md](maintainer-workflow.md) and the committed
`.github/project/upstream-resync-runbook.md`.

The imported tree answers *what the port must do*, but it is source, not prose.
For the reasoning behind the C -- the item table, the HAL, the memory model, the
control flow from a key press to a screen -- read the companion
[c47-r47-ci docs](https://ppigazzini.github.io/c47-r47-ci/), which document
upstream C47 itself. z47's pages do not restate them; see the page map in
[official-references.md](official-references.md).

## Ownership Table

| Surface | Owner | Purpose |
| --- | --- | --- |
| `build.zig` | z47 | repo-root option parsing and top-level step registration |
| `src/` | z47 | the ported calculator core (zones `abi/`, `core/`, `shell/`, and the `frontier.zig` object root) |
| `build/` | z47 | host, firmware, distribution, generator, and test build domains, plus the Zig host/firmware/testSuite HAL replacements |
| `.github/` and `.github/project/` | z47 | CI workflows, toolchain pin, upstream pin, governance guards, boundary and ownership manifests, package helpers |
| `docs/` | z47 | maintained developer documentation |
| everything under `upstream/` (`src/`, `dep/`, `res/`, `LIBRARY/`, `docs/`, `subprojects/`, `Makefile`, `meson.build`, `tools/`) | imported upstream | original calculator C sources, assets, legacy build graph, and helper tools -- read-only audit and parity reference |
| `upstream/dep/DMCP_SDK` and `upstream/dep/DMCP5_SDK` | imported SwissMicros SDKs | hardware build inputs used by the Zig-owned firmware flow |
| `upstream/dep/jimtcl` | imported Jim Tcl, the submodule upstream pins | the interpreter of upstream's T47 DSL; the host simulators link it when they carry the DSL, the `jim_test`, `jim_suite`, `t47_spec`, `t47_value_parity` and `t47_dsl_parity` lanes compile it, `jim_suite` runs Jim's own test suite over it, and no firmware image links it |

## Port Boundary Summary

| Surface | Current state |
| --- | --- |
| calculator core (`upstream/src/c47/**` logic) | fully ported to Zig under `src/`; the upstream C is retained as the parity oracle, and its headers (`defines.h`, `items.h`, `realType.h`, ...) still feed the translate-c generator roots |
| generator-emitted C (`rasterFontsData.c`, `constantPointers.c`, `constantPointers2.c`) | emitted by z47's generators and compiled into both the simulator and the firmware; see [host-and-generated-surfaces.md](host-and-generated-surfaces.md) |
| GTK host layer (`upstream/src/c47-gtk`) | ported to Zig under `build/host/gtk_*.zig`; the ported C files are filtered out of the build (`filterGtkSources`) |
| DMCP/DMCP5 firmware HAL (`upstream/src/c47-dmcp*`) | audio, file-I/O, print-IR, and console HAL ported to Zig under `build/firmware_*_runtime.zig`; firmware core is the Zig owners |
| testSuite HAL (`upstream/src/testSuite/hal/*.c`) | ported to Zig (`build/tests/testsuite_hal.zig`) and linked instead of the C HAL |
| T47 DSL (`upstream/src/t47`, `upstream/dep/jimtcl`, `upstream/res/SCRIPTS`) | ported to Zig: `dsl.c` in `build/host/t47_dsl.zig`, `value.c` in `build/host/t47_value.zig`, `remote.c` in `build/host/t47_remote.zig` and `hwtest.c` in `build/host/t47_hwtest.zig`. The host simulators carry the DSL when the build does (`-Dt47-dsl`, on when `upstream/dep/jimtcl` is checked out, as upstream's `meson.build` decides); without it they answer `--script`, `--exec` and a bare `--headless` as upstream's build without Jim does. `t47_value_parity` holds the value owner to `value.c`, and `t47_dsl_parity` holds the product R47 simulator's DSL to upstream's C DSL on scripts and commands. `zig build t47` builds the R47 simulator with `-DT47`, as upstream's `make t47` does, and `t47_trace_spec` holds it to the product less the traces `-DT47` switches off. `t47_product_parity` holds it to upstream's own `t47`, which `.github/project/build-upstream-t47.sh` builds with upstream's `make t47` at the pin. The host packages carry `res/SCRIPTS`, and not `t47`, as upstream's do |
| `upstream/dep/decNumberICU` | retained vendored C, compiled by Zig for the host and the generators, and by `arm-none-eabi-gcc` for the firmware |
| GTK 3, GMP, FreeType 2, optional PulseAudio | retained external C libraries linked from Zig (host) |
| SwissMicros DMCP/DMCP5 SDKs and GMP | retained external C compiled and linked by `arm-none-eabi-gcc` (firmware); GMP is cross-built from source by `addArmGmpBuild` in `build/firmware.zig`, with upstream's `upstream/subprojects/packagefiles/gmp-6.2.1/` overlay laid over the staged source (see [firmware-and-distribution.md](firmware-and-distribution.md)) |
| first-party C remaining in the tree | the parity/oracle/fake-runtime/test `.c` files under `build/tests/**`, used only for verification, plus the translate-c generator root headers in `build/tools/translate_c/`. None of it is under `src/`, which is pure Zig. `report-c-dependency-status.py` prints the current count |

## Runtime And Build Boundary Rules

- Fix shared calculator behavior in the Zig owner under `src/`, never in the
  imported upstream tree (which is the oracle) and never in notes or generated
  snapshots.
- Keep the imported root tree rebase-friendly against `upstream/master`.
- Keep retained C dependencies explicit in docs and review. Do not imply a
  pure-Zig state while the build still compiles decNumberICU or links GTK, GMP,
  FreeType, or the hardware SDKs.
- Update `../.github/project/upstream-pin.env`, the source-ownership manifest, the
  port ledger, and any affected maintainer docs together when the pin changes.

## What To Read Next

- [build-and-source-layout.md](build-and-source-layout.md) for the canonical
  build entrypoints, layout, and local flow.
- [zig-build-graph.md](zig-build-graph.md) for the Zig build-domain split.
- [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md)
  before changing any `translate-c` root, `extern`, generated seam, or retained C
  surface.
- [tests-and-verification.md](tests-and-verification.md) before choosing a
  rerun lane.
