# Firmware And Distribution

This page defines the Zig-owned DMCP and DMCP5 firmware targets and the
host-package/distribution surface. Both replace the upstream Make and Meson
entrypoints. The firmware runs the ported Zig calculator core and a Zig HAL,
while still linking retained C: the SwissMicros DMCP/DMCP5 SDKs, the vendored
`../upstream/dep/decNumberICU`, and a cross-built GMP.

Read [zig-build-graph.md](zig-build-graph.md) first. This page assumes the
build-domain split is already clear.

Last verified: 2026-10-23, Zig `0.17.0` stable. The upstream pin is
`UPSTREAM_COMMIT` in `../.github/project/upstream-pin.env`.

The memory a firmware target actually has -- the arenas, which stack a running
program uses, what one nested engine level costs, and why a simulator run cannot
answer a DM42 question -- is upstream's subject, not the port's. The companion
c47-r47-ci set owns it on its
[memory page](https://ppigazzini.github.io/c47-r47-ci/memory/); this page owns
the build, flash-budget and packaging side. See
[official-references.md](official-references.md).

## Firmware Surface At A Glance

Facts, verified from `../build/firmware.zig`:

- Firmware targets are invoked through `zig build` (no Make or Meson).
- The firmware ELF links the ported Zig calculator core as native ARM objects,
  not upstream C. `addFirmwareElfBuild` asserts `core_sources.len == 0`: no
  upstream `src/c47` core `.c` file is compiled into the firmware. The linked
  Zig owner objects include `constants`, `shortint`, `frontier`, `solver`,
  `mathematics` (math command wrappers), `state` (calc-state, flags,
  keyboard-state, memory, program-serialization, register-metadata, stack), and
  `ui` (tone).
- The firmware HAL is ported to Zig and linked as three separately-built ARM
  objects, from
  `../build/firmware_audio_runtime.zig`,
  `../build/firmware_io_runtime.zig`, and
  `../build/firmware_print_ir_runtime.zig`. A fourth HAL owner,
  `../build/firmware_console_runtime.zig`, is carried into the link by the io
  object rather than built separately: it defines the console entry points that
  DMCP hardware does not have, which is what keeps newlib's buffered stdio -- and
  the `FILE` array `findfp.o` would place in SRAM2 -- out of the image. They
  discard their output, except `printf` and `puts` on the DMCP5, which go to
  serial console channel 1 while S.MOD sends printf output. The DMCP
  ROM function table, one typed entry per `lft_ifc.h` function an owner calls,
  and the system-data-block flag functions are
  `../src/core/hal/dmcp_rom.zig`, which every object whose owners reach the ROM
  imports as the `dmcp_rom` module rather than link as an object of their own.
- Retained C still compiled into the firmware: the vendored
  `../upstream/dep/decNumberICU` sources, the SwissMicros SDK `pgm_syscalls.c` and
  `startup_pgm.s`, the generated constant-pointer and raster-font C, and a
  cross-built GMP archive (see below).
- The generated `rasterFontsData.c`, `constantPointers.c` and
  `constantPointers2.c` compile against upstream's own `c47.h`, the only C the
  firmware link reaches outside the vendored and SDK sources. Owners take
  `OPTION_*` from their build options, not from any C header.
- Per-package and DM42-board `OPTION_*` values are set in `../build/firmware.zig`
  as build options that mirror the upstream `defines.h` blocks, not by editing
  imported C: `dm42Package` holds what each package keeps, and
  `frontierDistributionStrip`, `mathematicsPackageOptions`,
  `solverPackageOptions`, `calcStateOptions`, `keyboardStateOptions` and
  `programSerializationOptions` apply it per object, with
  `applyDistributionGates` writing the per-distribution `option_dist_*` gates.
  Read the option names out of `defines.h` rather than from prose: upstream
  renames them, and the `SAVE_SPACE_DM42_*` family they replaced is gone.
- Package creation is still more than compilation: each firmware step links
  twice -- a first link whose QSPI image `gen_qspi_crc` turns into a generated
  QSPI-CRC header, then the final link with that header's `USE_GEN_*QSPI_CRC`
  define -- and emits a QSPI image, a linker map, and a size report.
- The C47 DM42 QSPI image starts with the stock DM42 QSPI image, as upstream's
  `IMPORT_BIN(".qspi_dm42", ...)` in `c47.c` places it, so the DM42 program
  still finds its QSPI data after a C47 QSPI is flashed. Both links of `dmcp`
  and `dmcp_pkg1..3` assemble `../build/firmware/dm42_qspi_image.S` over
  `../upstream/src/c47-dmcp/DM42_qspi_3.x.bin`; the R47 and DMCP5 images carry
  none. The image takes 1,370,864 bytes of the 2,084,864-byte QSPI region, so
  read QSPI headroom off the `qspi` row of the size report, never off an image
  that predates it.
- The firmware io object names the save files after the model (`C47.sav` or
  `R47.sav`, and `*auto.sav`), so each model of a board links its own. On the
  DM42 it also resets the menu auto-off timer before every file selection, as
  `c47-dmcp/hal/io.c` does.

## Firmware Target Matrix

Verified from `registerSteps` in `../build/firmware.zig`:

| Step | Board family | Model | Program extension | Notes |
| --- | --- | --- | --- | --- |
| `dmcp` | DMCP (DM42, OLD_HW) | C47 | `.pgm` | honors `-Ddmcp-package`, default `4` |
| `dmcpr47` | DMCP (DM42, OLD_HW) | R47 | `.pgm` | honors `-Ddmcp-package`, default `4`; built `-DCALCMODEL=USER_R47` |
| `dmcp5` | DMCP5 (NEW_HW) | C47 | `.pg5` | fixed board family, no DMCP package switch |
| `dmcp5r47` | DMCP5 (NEW_HW) | R47 | `.pg5` | fixed board family, no DMCP package switch; final link built `-DCALCMODEL=USER_R47` |
| `dmcp_pkg1` | DMCP | C47 | `.pgm` | fixed package `1` |
| `dmcp_pkg2` | DMCP | C47 | `.pgm` | fixed package `2` |
| `dmcp_pkg3` | DMCP | C47 | `.pgm` | fixed package `3` |
| `dmcp_pkgs_all` | DMCP | C47 | `.pgm` | grouped build of package variants 1, 2, and 3 |

Each firmware build produces these output classes:

- program image (`.pgm` or `.pg5`)
- QSPI image
- linker map file
- ELF section-size report (via `arm-none-eabi-readelf` and `../build/tools/size.py`)

## Flash Budget And QSPI XIP

Fact: DMCP flash is tight. The per-package `OPTION_*` strips exist
precisely because the DM42 packages must fit a bounded flash budget, and the DM42
family is compiled `OLD_HW` (static `freeMemoryRegions` array) while DMCP5 keeps
the newer pointer layout.

Decision and technique: heavy owner code is placed in QSPI and executed
in-place (XIP) rather than the main program flash. The firmware link discards
`.ARM.exidx` first (`../build/firmware/discard_exidx.ld`, applied ahead of
the upstream board linker script) so QSPI-placed owner code does not blow the
PREL31 exidx relocation range. Code in QSPI makes a program and a QSPI image
from different builds a hard fault rather than a stale screen, and the loader
only really checks the QSPI image's size, so the DM42 `program_main` in
`../src/shell/c47.zig` compares a tag linked into each file and refuses a
mismatched pair with a message before anything dispatches through QSPI. The tag
is the build's version string and date, so two builds of one commit on one day
carry the same tag and pass the check. Treat
DMCP flash headroom as a real constraint:
a change that grows an owner can overflow a package even when the host build and
tests stay green.

The DM42 RAM budget is just as tight. Every DM42 link asserts
`_ebss <= 0x10002000` (`../upstream/src/c47-dmcp/stm32_program.ld`), and the
link's `ram` row prints the headroom that is left. Any new firmware-linked static
data spends it, and because the package variants strip different code, one
variant's link can fail while `dmcp` and `dmcp5` still link. The DM42 therefore
leaves out two tables the C keeps, the inverse trig result cache
(`trig_result_cache`) and the font browser's row table (`glyph_row_table`), and
computes what they hold. Link every variant:
`zig build dmcp_pkgs_all` (the local gate runs it as step 10b), plus `dmcp`,
`dmcpr47`, `dmcp5` and `dmcp5r47`.

## Retained Toolchain And Dependency Stack

Firmware host-tool prerequisites (from the cross-GMP bootstrap and the ELF
build commands):

- `arm-none-eabi-gcc`
- `arm-none-eabi-objcopy`
- `arm-none-eabi-readelf`
- `arm-none-eabi-ar`, `arm-none-eabi-ranlib` (GMP cross-build)
- `python3`
- `tar`
- `make`
- native `cc` or `gcc` for the cross-GMP bootstrap
- `curl` or `wget`, to download the GMP 6.2.1 tarball
- the host generator toolchain of
  [host-and-generated-surfaces.md](host-and-generated-surfaces.md#retained-host-dependency-contract):
  the firmware link takes the generated raster-font, constant-pointer and
  softmenu-catalog outputs, so a firmware step builds the host generators and
  needs `pkg-config` with GTK 3, GMP and FreeType 2 development files

Retained C dependency inputs:

- `../upstream/dep/DMCP_SDK` and `../upstream/dep/DMCP5_SDK`: the SwissMicros hardware SDKs
  (SDK include dirs, `pgm_syscalls.c`, `startup_pgm.s`). These are git
  submodules; a fresh checkout needs `git submodule update --init` before
  `zig build dmcp` or `dmcp5` can link.
- `../upstream/dep/decNumberICU`: vendored decimal C, compiled by
  `arm-none-eabi-gcc` in the firmware link.
- `../upstream/src/c47-dmcp` and `../upstream/src/c47-dmcp5`: used as board include dirs and for
  the checked-in `stm32_program.ld` linker scripts. The upstream board HAL `.c`
  files are no longer compiled (`firmwareBoardHalSources` is empty for both
  boards); the HAL is the Zig runtime objects above.
- `../upstream/subprojects/gmp-6.2.1.wrap`: names the GMP 6.2.1 tarball and its
  SHA-256. A `gmp-6.2.1/` source tree beside it is used when present; it is
  gitignored, so a fresh clone has none. `addArmGmpBuild` takes the wrap only as
  a step input: it verifies a copy of that hash written into its own script and
  downloads from its own mirror list, so a resync that moves the wrap must move
  both.
- `../upstream/subprojects/packagefiles/gmp-6.2.1/`: upstream's overlay for that
  source tree. Its `meson.build` is upstream's build recipe, which z47 does not
  run; `gmp-impl.h` and `mpn/generic/gmp-mparam.h` are laid over the GMP source
  before it is configured.
- `../upstream/dep/forcecrc32.c`, compiled by Zig as the host CRC tool, and the
  `../upstream/tools/modify_crc`, `gen_qspi_crc` and `add_pgm_chsum` scripts that
  stamp the program and QSPI images.

## Cross-GMP Bootstrap Contract

`../build/firmware.zig` bootstraps an ARM-targeted GMP archive as part of the
Zig-owned build flow. This is a retained C dependency build, not a Zig-native
GMP rewrite.

Current behavior (`addArmGmpBuild`):

- copy an unpacked tree at `../upstream/subprojects/gmp-6.2.1` into the step's
  work directory when present
- otherwise (always, on a fresh clone) download `gmp-6.2.1.tar.bz2` from a mirror
  list, verify its SHA-256 and unpack it into the work directory
- lay upstream's packagefiles overlay over that copy, never over the tree in
  `upstream/`: `gmp-impl.h`, whose TMP_ALLOC stack/heap split is lowered to 1 KB
  for the DM42's stack grant, and a generic `gmp-mparam.h` that sets every
  threshold a 3328-bit long integer cannot reach to `MP_SIZE_T_MAX`, so those
  algorithms leave the link
- configure GMP for `arm-none-eabi` with upstream's `-Os -std=gnu17
  -Wno-overflow` and per-board CPU flags (Cortex-M4 for DMCP, Cortex-M33 for
  DMCP5)
- build and install it with upstream Autoconf and Make
- feed the resulting `gmp.h` and `libgmp.a` into the firmware ELF link

The two overlay files are inputs of the step, so a resync that changes either
rebuilds the archive.

## Distribution Surface

The distribution domain is owned by `../build/dist.zig` plus the helper
script `../build/zig_dist.py`.

Verified package entrypoints:

- `dist`: current-host package plus all registered firmware archives
- `dist_linux`, `dist_macos`, `dist_windows`: host package on the matching host
  OS only (each fails explicitly on the wrong OS)
- `dist_dmcp`, `dist_dmcpr47`, `dist_dmcp5`, `dist_dmcp5r47`: per-firmware
  archives (`c47-dmcp.zip`, `r47-dmcp.zip`, `c47-dmcp5.zip`, `r47-dmcp5.zip`);
  the DMCP5 ones also carry the combo image, the DMCP5 system and the program in
  one file
- `dist_dmcp_pkg1`, `dist_dmcp_pkg2`, `dist_dmcp_pkg3`: per-package DMCP archives
  (`c47-dmcp-pkg<n>.zip`)
- `dist_dmcp_pkgs_all`: all three DMCP package-variant archives
- `dist_dmcp_pkgs_1_2`: DMCP package 1 and 2 archives
- `dist_dmcp_pkgs_small`: the smaller DMCP package 2 and 3 archives
- `distS`: alias that runs the aggregate `dist` sequence under Zig-only
  orchestration

Every archive above, the firmware ones included, carries a `testPgms.zip` that
`../build/zig_dist.py make-testpgms` makes by running the host `c47` with
`--headless --writeexportall` (through `xvfb-run` on a Linux host with no
display, when it is installed), so any `dist_*` step also builds and runs the
host simulator.

The distribution surface produces one host archive per supported desktop host OS
and one firmware archive per supported hardware or model combination.

The local `zig build dist_*` steps emit these zip names under `zig-out/dist/`.

## Host-Specific Packaging Notes

- `dist_linux`, `dist_macos`, and `dist_windows` fail explicitly on the wrong
  host OS.
- The host package lanes stage the same simulator binaries produced by the host
  build graph rather than compiling a separate dist-only host executable pair.
- On x86 and x86_64 hosts, `../build/common.zig` resolves the host package
  target with a baseline CPU model instead of inheriting runner-native CPU
  features, so Linux and Windows artifacts do not accidentally pick up BMI2 or
  other newer instructions from the machine that built them.
- `dist_linux` and `dist_macos` strip both staged simulator copies before
  archiving them when a `strip` is on `PATH` (`../build/zig_dist.py` skips it
  silently otherwise), so an extracted Linux package can
  differ in hash from `zig-out/bin/c47` or `zig-out/bin/r47` while carrying the
  same non-BMI2 code path. The published macOS artifact is staged by the workflow
  straight from `zig-out/bin` and is not stripped.
- What the CI lanes build, stage and publish -- the `-Doptimize=fast` host
  artifacts, the Windows runtime staging, the notice metadata and the Linux
  firmware artifact's contents -- is owned by
  [ci-and-release-workflow.md](ci-and-release-workflow.md#artifacts-and-release-proof).

## DMCP Package Control

The upstream `DMCP_PACKAGE` contract is exposed through the Zig option
`-Ddmcp-package=<n>` for the default `dmcp` and `dmcpr47` targets (default `4`).

Examples:

- `zig build -Ddmcp-package=1 dmcp`
- `zig build -Ddmcp-package=2 dmcpr47`
- `zig build dist_dmcp_pkg3`

Use the dedicated fixed-package steps (`dmcp_pkg1/2/3`, `dist_dmcp_pkg1/2/3`)
when you want the package number encoded in the step name instead of passed as
an option.

After any change that reaches a firmware-linked owner, link every package
variant, as [Flash Budget And QSPI XIP](#flash-budget-and-qspi-xip) says.

### How An `OPTION_*` Value Is Established

Upstream's `OPTION_*` macros in `upstream/src/c47/defines.h` are **include**
flags. Defined means the feature is compiled in; the macro's *absence* is what
turns the guarded function bodies into empty stubs. A feature is therefore
removed from a package by an `#undef`, not by a `#define`.

`defines.h` settles each option in layers, in this order:

1. a default block that defines or undefines the option for every build;
2. the `DMCP_PACKAGE1..3` / `DMCP_PACKAGE4_NOOPT` block for the selected package;
3. a block common to hardware packages 1-4 that runs **after** the per-package
   blocks and overrides them;
4. dependency fixups after `#endif // DMCP_BUILD`, each an `#if !defined(...)`
   block that undefines an option whose prerequisite is absent (for example
   `OPTION_FACTOR` without `OPTION_PRIME`, and `OPTION_SLVP_POLY` and
   `OPTION_EIGEN_159` without `OPTION_EIGEN`); read the full list there.

Two consequences follow, and both have produced port defects:

- **The per-package block does not give the answer.** An option a package block
  defines can be undefined again by the common block below it. `OPTION_VECTOR`,
  `OPTION_XFN_1000` and the `*_159` family are settled that way for every DM42
  package.
- **The `check` and `ballot-box` markers in the comments do not track the
  resulting state.** They annotate the intent of individual lines, and reading
  them as the per-package matrix inverts it.

Derive the value instead, by preprocessing `defines.h` in the configuration you
are asking about: `-DPC_BUILD` for host, `-DDMCP_BUILD -DNEW_HW` for DMCP5, and
`-DDMCP_BUILD -DOLD_HW -DTWO_FILE_PGM -DDMCP_PACKAGE=<n>` for a DM42 package.

z47 records the derived value in the build: `dm42Package` in
`../build/firmware.zig` is the one table of what each DM42 package block keeps,
and the option sets in `../build/frontier/frontier.zig`,
`../build/mathematics/math_command_wrappers.zig`, `../build/solver/solve.zig`,
`../build/state/calc_state.zig`, `../build/state/keyboard_state.zig` and
`../build/state/program_serialization.zig` are assigned from it per board and
package. An object that reads a per-package option is built once per package.
An owner reads the option from the build-options module it imports. An owner must not re-derive an option from
`old_hw`, from the target OS tag, or from a package-name proxy: none of those is
the same predicate as the macro, so the owner and the build then disagree about
what the firmware contains. Which conditionals an owner may carry is ratcheted by
[check-owner-build-conditionals.py](https://github.com/ppigazzini/z47/blob/main/.github/project/check-owner-build-conditionals.py).

## Change Rules

- Fix shared firmware behavior in the Zig owners under `../src/` or the Zig
  HAL under `../build/firmware_*_runtime.zig`, never in the imported upstream
  tree (which is the parity oracle).
- Keep the retained SDK, decNumberICU, linker-script, CRC, and GMP dependencies
  explicit in docs and review. Do not imply a pure-Zig firmware while the build
  still compiles decNumberICU or links the SDKs and GMP.
- Do not claim firmware parity without producing the actual firmware artifacts.
- Keep host-package behavior aligned with the workflow lanes that publish those
  artifacts.
- Update [ci-and-release-workflow.md](ci-and-release-workflow.md) and
  [tests-and-verification.md](tests-and-verification.md) when package
  names, artifact contents, or required verification lanes change. See
  [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md)
  before changing any retained-C boundary in the firmware link.
