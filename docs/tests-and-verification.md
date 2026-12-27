# Tests And Verification

This page maps the maintainer verification surfaces, the contracts they lock, and
the smallest rerun lane that should move with each kind of change.

Read [build-and-source-layout.md](build-and-source-layout.md) first. This
page assumes the build entrypoints and ownership split are already clear.

Last verified: 2026-10-23, Zig `0.17.0` stable. The upstream pin is
`UPSTREAM_COMMIT` in `../.github/project/upstream-pin.env`.

## The One-Command Local Gate

Before pushing anything non-trivial, run:

```bash
PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh
```

It runs the governance guards, then the host-parity build/test/oracle battery
(`run-host-parity-battery.sh`, byte-identical to the CI step, which calls the
same script), then the post-battery checks, in order -- the softmenu audit with
`--require-generated` (`[10c/11]`), the malformed-input corpora (`[10a/11]`),
the owner build-conditional and `OPTION_*` guard-consumer checks (`[6g2d/11]`,
`[6g2e/11]`), the CI-prerequisite, raw-GMP-call-site and lane-gating checks
(`[10e/11]`), and the oracle negative control (`[10d/11]`), which rewrites
tracked owner files while it runs, so edit nothing until the gate exits -- then
the DMCP package 1-3 links (`[10b/11]`), then the tracked-generated-artifact
diff (`[11/11]`). It fails fast on the first red.

**Give it the project virtualenv.** The gate calls plain `python3`, and step
`[10e/11]` self-tests `check-ci-build-prerequisites.py` through a `>/dev/null`.
That self-test needs PyYAML, which `.venv` gets as a dependency of pre-commit; a
`python3` without it makes the step exit 2 with its explanation swallowed, and
the gate aborts on a bare step banner with no error text at all. Redirect the
run to a file and read `$?` rather than piping it through `tail`, which reports
its own exit code and can turn a red gate green.

Step `[10d/11]`, `check-oracle-negative-control.py`, applies each hand-written
mutant in `../.github/project/oracle-negative-control.json` to a Zig owner
(never to c43, never to a harness), requires its lane to go red, and restores
the file. A mutant whose anchor is missing or not unique fails the step, so a
resync that rewrites an owner re-anchors its mutants in the same change. A
mutant whose lane fails to build counts as killed, so keep each replacement
compilable or the kill proves nothing. A survivor is recorded with
`expected_survivor` and a reason, never deleted, and the run prints its own
killed and survivor totals. No CI job runs this step -- `check-gate-inventory.py`
records it as the one local-only gate -- so a green CI run has not checked it.

Step `[10a/11]` runs both malformed-input corpora through the real load paths.
They are the only adversarial coverage those paths have -- every other lane feeds
them files the calculator itself just wrote. The state lane checks two things:
that the restore path did not crash, hang or trip a Zig safety check, and, for the
files that carry a pinned expectation, that it produced the outcome the corpus
states. The second is not redundant: the defect class includes SILENT
wrong-accepts, and a crash detector cannot see one. Both assertions are verified
to fire by reverting the fixes they guard.

**Know what the state corpus is before citing it.** It is now a generated
corpus, not the five hand-written reproducers it started as:
`build/tests/calc_state/malformed/generate_corpus.py` emits it deterministically,
and `zig build state_load_fuzz` drives every file through the real `doLoad` at
each of four load modes -- the mode matters, because the version gate and the
skip-the-matrix-data arm are both mode-gated. The corpus is gitignored and the
lane regenerates it on every run, so it always matches the generator and the
current golden, `build/tests/calc_state/save_load_golden.sav`. Count the files
rather than trusting a number here:

```bash
python3 build/tests/calc_state/malformed/generate_corpus.py | grep -c '\.sav:'   # corpus size
ls build/tests/pgm_run/malformed/*.p47 | wc -l                                   # the sibling program corpus
```

The program corpus is different: it is tracked, and
`build/tests/pgm_run/malformed/generate_corpus.py` derives it from upstream's
`res/PROGRAMS/BinetV4.p47`, so a resync that changes that program re-runs the
generator and commits the result; the lane does not regenerate it.

The mutation families it covers are a truncation sweep, per-section count
mutations (0, 1, 32767, 65535, 2^32-1, 2^32, 2^64 against every counted section),
overfill cases past each fixed array, program pointer/offset extremes, matrix
dimension overflows, and the version-forgery set.

**What it still holds only weakly is the OUTCOME assertion.** Every file is
checked for crash, hang and Zig safety panic, but only the files whose
`write(...)` call in `generate_corpus.py` passes `expect_version=` are pinned to
a specific `loadedVersion`; the generator lists every other file as `any` in the
`expectations.txt` it writes last. That second assertion is the one that catches
SILENT wrong-accepts, which no crash detector sees -- so for a file marked `any`,
a green run means "did not crash", not "was rejected correctly". Adding a case is
cheap; pass its `expect_version` with it.

Step `[10b/11]` links the C47 DM42 package variants 1-3 (`zig build
dmcp_pkgs_all`). It does not link `dmcp` (package 4), `dmcpr47`, `dmcp5` or
`dmcp5r47`; `linux-firmware-artifacts` does. The RAM budget each link asserts
is on [firmware-and-distribution.md](firmware-and-distribution.md#flash-budget-and-qspi-xip):
static data added to a firmware-linked owner can fail one variant's link alone.
That happened when the
headroom was four bytes: one `@setRuntimeSafety(true)` added to
`shell/config.zig` pushed `_ebss` over, while `zig build test`, `test_asan`,
`pgm_load_fuzz`, `simulator_smoke` **and `dmcp` and `dmcp5`** were all green.

What the gate does NOT cover is printed by its closing banner, and
[ci-and-release-workflow.md](ci-and-release-workflow.md#local-reproduction-map)
maps each of those surfaces to the CI job that runs it. A green run is those
Linux lanes, not the whole CI verdict.

Three more ways a lane passes here and fails in CI. The first is gated; the
other two are held by a rule rather than a gate:

- **A layout move breaks parity oracles silently.** The oracles `#include` upstream
  C by relative path, so moving a directory breaks lanes that neither `zig build
  sim` nor `zig build test` compiles. `check-harness-includes.py` (gate step 6g2)
  resolves every quoted include; run it after any move.
- **A resource budget belongs in harness code.** A memory or time limit for a
  differential goes in the harness, which knows what it is measuring, never in
  `ulimit` or a shell `timeout` around it: a differential killed from outside
  executes the defect it should have reported.
  `../build/tests/common/harness_resource_budget.h` is that budget. Installing
  it gives a lane a GMP byte ceiling and, on POSIX, a wall clock over the whole
  lane. A lane that names its cases with `harnessBudgetSetCase` also gets a
  per-case clock, and its breach then names the case.
- **A lane that reads an untracked file passes locally and fails in CI.** CI
  checks out only tracked files, so stage a new test input before gating.

`zig build sim` and `zig build test:unit` are NOT the full gate. The first
all-Zig upstream resync shipped three CI-only failures that were green under
sim+test:unit -- a parity oracle that stopped compiling, a stale generated
artifact, and a source-ownership violation. The local gate catches all three. Of
the lanes it cannot run, the Windows LLP64 integer-width trap is the one that
decides most Windows failures; `check-portable-int-widths.sh` (inside the gate)
approximates it, and the CI Windows lane is the final adjudicator. See
`.github/project/upstream-resync-runbook.md`.

`zig build test` runs upstream's testSuite unmodified and refreshes
`build/generated/testPgms.bin`. The run prints its own case total; read it
there, because the count moves with every pin advance and a number written on
this page would be stale by the next one. Confirm it exits 0, not just that it
printed `0 TESTS FAILED` before any crash.

A green run is not proof a path executed. When the change routes a call through
an installable host hook, or adds a corpus file, or depends on a display-side
side effect, read the false-pass catalogue in
[debugging.md](debugging.md) before calling the lane evidence.

The corpus itself is shared with upstream, so its authoring rules are upstream's,
and the companion c47-r47-ci set owns them in
[its testing page's test-authoring rules](https://ppigazzini.github.io/c47-r47-ci/testing/#6-the-test-authoring-rules).
See [official-references.md](official-references.md).

## Contract Inventory

| Contract surface | Source of truth | First rerun lane |
| --- | --- | --- |
| Linux governance, host parity and firmware link | `../.github/project/run-local-gate.sh`, `../.github/project/run-host-parity-battery.sh` | `PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh` |
| toolchain pin and supported Zig version | `../.github/zig-toolchain.env` | `zig version` against the pinned manifest |
| imported upstream pin (tree mounted under `upstream/`) | `../.github/project/upstream-pin.env` | `git fetch <upstream-url> master && git merge-base --is-ancestor <pin> FETCH_HEAD`, then `python3 .github/project/check-imported-tree-pin.py --repo-root .` |
| upstream refresh report | `../.github/project/report-upstream-refresh.py` | `python3 .github/project/report-upstream-refresh.py --repo-root . --fetch` |
| upstream port ledger | `../.github/project/check-upstream-port-ledger.py` | `python3 .github/project/check-upstream-port-ledger.py --repo-root .` |
| split first-party C status | `../.github/project/report-c-dependency-status.py` | `python3 .github/project/report-c-dependency-status.py --repo-root .` |
| tracked top-level ownership | `../.github/project/source-ownership.txt`, `../.github/project/check-source-ownership.sh` | `bash .github/project/check-source-ownership.sh && bash .github/project/check-source-ownership.sh check-worktree` |
| workflow imported-root vocabulary | `../.github/project/workflow-imported-root-paths.sh` | `bash .github/project/workflow-imported-root-paths.sh check-workflow` |
| checked-in Zig/C boundaries | `../.github/project/zig-c-boundaries.txt`, `../.github/project/check-zig-c-boundaries.sh` | `bash .github/project/check-zig-c-boundaries.sh` |
| idiomatic-Zig ratchet | `../.github/project/idiom-status-baseline.json`, `../.github/project/check-idiom-ratchet.sh` | `bash .github/project/check-idiom-ratchet.sh` |
| Windows LLP64 int-width trap | `../.github/project/portable-int-width-allowlist.txt`, `../.github/project/check-portable-int-widths.sh` | `bash .github/project/check-portable-int-widths.sh` |
| cross-owner global widths | `../.github/project/check-extern-var-widths.py` | `python3 .github/project/check-extern-var-widths.py .` |
| extern fn and ROM call signatures | `../.github/project/check-extern-signatures.py` (gate step 9b): every Zig `extern fn` and `@extern` against the Zig `export fn` it binds, and every `LIBRARY_FN_BASE + N` call against the function `lft_ifc.h` puts at `N` and its `dmcp.h` prototype | `python3 .github/project/check-extern-signatures.py --repo-root .` |
| cross-owner C type alias widths | `../.github/project/check-c-type-alias-widths.sh` | `bash .github/project/check-c-type-alias-widths.sh .` |
| constant-blob offset parity | `../src/abi/constants.zig`, `../.github/project/check-constant-offsets.py` | `zig build constants && python3 .github/project/check-constant-offsets.py` |
| constant/enum mirror parity | `../.github/project/audit-constant-parity.py` | `python3 .github/project/audit-constant-parity.py` |
| item-table parity | `../src/shell/display/items/items.zig`, `../.github/project/audit-item-table-parity.py` | `python3 .github/project/audit-item-table-parity.py` |
| softmenu-table parity, judged for the C47 and R47 models on the host and on DMCP5 (not per DM42 package) | `../src/shell/display/softmenus/softmenus.zig`, `../.github/project/audit-softmenu-table-parity.py` | `zig build generated && python3 .github/project/audit-softmenu-table-parity.py --require-generated` |
| abi struct-layout parity | `../build/tests/abi_layout/` | `zig build abi-layout-parity --summary none` |
| per-owner behavioral parity | `../src/<domain>/`, `../build/tests/<owner>/` | `zig build <owner>_parity --summary none` (see below) |
| native Zig unit tests (no C oracle) | `../build/`, `src` module tests | `zig build test:unit --summary none` |
| Jim Tcl as z47 builds it, run through the Zig binding | `../build/host/jim.zig`, `../build/tests/jim/` | `zig build jim_test --summary none` (needs the `jimtcl` submodule) |
| Jim Tcl's own test suite, by a `jimsh` over Jim as the products link it, against the failures recorded for each OS | `../build/host/jim.zig`, `../build/tools/make_c_ext.zig`, `../build/tests/jim/` | `zig build jim_suite --summary none` (needs the `jimtcl` submodule) |
| every `test` block is a test root (one only imported is never run) | `../.github/project/check-test-reachability.py` | `python3 .github/project/check-test-reachability.py --repo-root .` |
| host simulator build | `../build/host/` | `zig build sim --summary none` |
| host live-behavior smoke | `../build/host/simulator_smoke.sh` | `zig build simulator_smoke --summary none` (non-blocking; known Xvfb pixman over-read) |
| host core regression | `../build/host/`, `../upstream/src/testSuite/` | `zig build test --summary none` |
| T47 DSL spec: upstream's C DSL in an R47 simulator built on z47's host layer, running scripts that check their own results | `../build/tests/t47/` | `zig build t47_spec --summary none` (needs a display: `xvfb-run` on Linux) |
| a full memory: `t47dm42`, the simulator with the memory of the DM42, computes after a recursion has filled it | `../src/shell/program/lbl_gto_xeq.zig`, `../build/tests/t47/ram_full.t47` | `zig build t47dm42_spec --summary none` (needs the `jimtcl` submodule and a display: `xvfb-run` on Linux) |
| T47 DSL value parsing: the Zig owner of upstream's `value.c` against `value.c` itself, in one full core and one Jim interpreter | `../build/host/t47_value.zig`, `../build/tests/t47/` | `zig build t47_value_parity --summary none` (needs the `jimtcl` submodule) |
| T47 DSL: the product R47 simulator's Zig DSL against upstream's C DSL in the `t47_spec` simulator, on the same scripts and commands | `../build/host/t47_dsl.zig`, `../build/tests/t47/` | `zig build t47_dsl_parity --summary none` (needs the `jimtcl` submodule and a display: `xvfb-run` on Linux) |
| `t47`: the R47 simulator built with `-DT47` against the product R47 simulator, on the same inputs: the same output less the traces `-DT47` switches off | `../build/frontier/frontier.zig`, `../build/tests/t47/` | `zig build t47_trace_spec --summary none` (needs the `jimtcl` submodule and a display: `xvfb-run` on Linux) |
| `t47` against upstream's own, built by upstream's `make t47` at the pin, on the same inputs | `../.github/project/build-upstream-t47.sh`, `../build/tests/t47/` | `bash .github/project/build-upstream-t47.sh <dir>`, then `zig build t47_product_parity -Dupstream-t47=<dir>/t47 --summary none` (needs meson, ninja, `xlsxio_xlsx2csv` and network for the build, and a display: `xvfb-run` on Linux) |
| native C-sanitizer lane | `../build/host/steps.zig` | `zig build both_asan --summary none` then `zig build test_asan --summary none` |
| malformed-input load fuzz (untrusted `.p47`) | `../build/tests/pgm_run/malformed/`, `../build/tests/pgm_run/run-pgm-load-fuzz.sh` | `zig build pgm_load_fuzz --summary none` |
| malformed-input load fuzz (untrusted `.sav`; `.d47` data-file import has no malformed-input lane) | `../build/tests/calc_state/malformed/`, `../build/tests/calc_state/state_load_harness.c`, `../build/tests/calc_state/run-state-load-fuzz.sh` | `zig build state_load_fuzz --summary none` |
| the two malformed-load corpora and the save/load round-trip under Valgrind's memcheck, with the pool's free blocks no-access, newly claimed blocks undefined, and a no-access guard block after each allocation (needs `valgrind`; CI only) | `../build/host/steps.zig`, both fuzz runners via `HARNESS_WRAPPER`, the round-trip harness below | `zig build memcheck_suite --summary none` |
| save/load golden snapshot (a characterization test, not a parity reference) | `../build/tests/calc_state/save_load_golden.sav` | `zig build saveload_roundtrip --summary none`; when an upstream change moves the saved state, regenerate with `zig build saveload_golden`, review the diff, and name the upstream change in the commit -- `state_load_fuzz` derives its corpus from this file |
| deterministic generated outputs | `../build/tools/`, tracked generated files | `zig build generated --summary none` |
| docs surface | `../upstream/docs/code/` | `zig build docs --summary none` |
| firmware outputs | `../build/firmware.zig`, imported SDKs, linker scripts | `zig build dmcp_pkgs_all --summary none`, then `zig build dmcp` and `zig build dmcp5` (and the R47 targets when the change reaches R47 code) |
| host or firmware packages | `../build/dist.zig` | `zig build -Doptimize=fast dist_linux --summary none`, or the matching package target |

## Per-Owner Parity Oracles

Many ported owners keep a focused parity lane that compiles the retained
upstream C as an oracle and asserts the Zig output matches it;
`zig build --help` lists them, and the other owners are held by the shared
testSuite and unit tests. These are the verification surface that lets the C be
retired from the product while proving behavior. Run the lane for the owner you
touched, for example:

- `zig build logical_shortint_parity`, `zig build rotate_bits_parity`,
  `zig build logical_boolean_ops_suite` (short-integer owners)
- `zig build stack_state_parity`, `zig build register_metadata_parity`,
  `zig build flags_parity`, `zig build memory_parity`,
  `zig build program_serialization_parity`, `zig build calc_state_parity`,
  `zig build keyboard_state_parity` (state owners). `calc_state_parity` is the
  one that holds the `.sav` **format** to c43: it links c43's own
  `saveRestoreCalcState.c` beside the Zig owner in a full core and compares the
  saved bytes, so a c43 format change turns it red rather than passing silently.
- `zig build matrix_editor_parity` (matrix editor). It links c43's own
  `ui/matrixEditor.c` beside the owners in `../src/shell/matrix_editor/` and
  compares what the editor leaves behind: I and J, the wrap and grow flags, the
  editor's variables, the open matrix and the matrix register. The editor's
  drawing goes through the same display code on both sides and is not compared.
- `zig build math_command_wrappers_parity`, `zig build math_random_parity`,
  and the focused `zig build math_*_oracle` lanes (mathematics owners)
- `zig build t47_value_parity` (the T47 DSL's value parsing). It links
  upstream's own `src/t47/value.c` beside `../build/host/t47_value.zig` and runs
  every catalog item's parameter parse, a written and a generated value corpus,
  and a register of every type printed under each radix mark through both. It
  fails when a value type or a class of names never came up, so a corpus that
  stops reaching a branch turns it red.
- `zig build t47_dsl_parity` (the T47 DSL). It runs the spec scripts,
  upstream's `res/SCRIPTS` except the benchmark, the commands in
  `../build/tests/t47/dsl_commands.txt`, the `--hwtest` files and the
  `--dslcommands` table through the simulator that compiles upstream's `dsl.c`,
  `value.c`, `remote.c` and `hwtest.c` and through the
  product R47 simulator, each in a sandbox holding a copy of `res/`. It compares
  what each run prints on both streams, less the elapsed time a status line
  starts with, how it ends and the files it leaves, and fails when the corpus
  never runs one of the DSL's commands.
- `zig build t47_trace_spec` (`t47`). It runs the same inputs through the
  product R47 simulator and `t47`, and holds `t47` to the R47 simulator's output
  less the lines `MONITOR_IRPRINT` and `VERBOSE_MINIMUM` print, and to its files
  and its end. A saved state is compared less `TEMP_REGISTER_1`, which the
  refresh trace formats through, so upstream's `r47` and `t47` save different
  values there too. It fails when the R47 simulator printed no line of either
  switch, since the run could not then tell a switch left on from one turned
  off.
- `zig build t47_product_parity` (`t47` against upstream's). It runs the same
  inputs through upstream's `t47` and z47's and compares them as
  `t47_dsl_parity` does. `.github/project/build-upstream-t47.sh` builds the
  reference: it fetches upstream at `UPSTREAM_COMMIT` with its submodules and
  runs upstream's own `make t47`, so the reference shares no build step, header
  or host layer with z47. The build takes its path as `-Dupstream-t47`, and
  without one the step fails naming the script. Linux only: CI caches the
  reference by the pin, and the gate builds it into `.zig-cache/upstream-t47`.
- `zig build jim_suite` (Jim Tcl's own tests). It builds `jimsh` over Jim as the
  products link it, with the `Jim_initjimshInit` Jim's build generates from
  `initjimsh.tcl` written by `../build/tools/make_c_ext.zig`, z47's port of
  Jim's `make-c-ext.tcl`. The generator's tests run first and require it to
  write the three libraries upstream bakes into `src/t47/jimgen` byte for byte.
  Each `tests/*.test` then runs in a `jimsh` process of its own in a sandbox,
  as Jim's `runall.tcl` does without the `interp` extension upstream leaves
  out. The failures on each OS must be exactly those
  `../build/tests/jim/jim_suite_expected.txt` records for it, each with why: a
  new failure fails the lane, and so does a recorded one that passes. It runs
  on Linux, macOS and Windows.
- `zig build constants_parity`, `zig build tone_parity`,
  `zig build format_spec`, `zig build distribution_spec`,
  `zig build eigen_golden`

`zig build saveload_roundtrip` runs beside them in the battery but is not a parity
lane: its golden is z47's own save output, so it checks that save, load and save
again agree, and cannot see a divergence from upstream.

The full current set is discoverable with `zig build --help`.

### The rule: an oracle must be compiled from c43 source

**Every parity oracle must be, or be compiled from, unmodified c43 source.** The
only question that matters about a parity reference is *when c43 changes, does this
reference change with it?* — and a hand-transliterated oracle answers no. It does
not merely fail to detect a divergence: it manufactures positive evidence that
parity holds, because the lane whose purpose is catching the change is the reason
nobody sees it. A missing test is visible in a coverage discussion; a passing one
is not.

Concretely, when writing or touching an oracle:

- `#include` the c43 `.c` under `oracle_*` renames. Where the file sits next to
  `upstream/src/c47/c47.h`, the harness header must claim upstream's own `C47_H` guard — a
  quoted `#include "c47.h"` searches the including file's directory first and no
  `-I` outranks that.
- Do not hand-copy c43 constants into the harness header, or into a Zig harness
  file, either; that is the same defect one level down, and
  [check-harness-constant-copies.py](https://github.com/ppigazzini/z47/blob/main/.github/project/check-harness-constant-copies.py)
  now measures it, and `EXTRA_INFO_ON_CALC_ERROR` should be upstream's own value so
  c43's diagnostic branches COMPILE rather than being configured away.
  For a UNIT harness, prefer upstream's own `c47.h` outright:
  call `build/tests/c43_oracle.zig`'s `addUpstreamHeaderRoots` on the parity
  executable and the harness declares no constants at all. (No lane calls it
  today — the three conversions after it all went full-core — but the same four
  roots are exercised by `check-harness-constant-copies.py` on every gate run.) It puts `build/tests/common`
  (the stub `gtk`/`gdk` headers plus the six placeholder typedefs in
  `c43_harness_prelude.h`), `upstream/dep/decNumberICU`, `upstream/src/generated`
  and `upstream/src/c47` on the include path (all three resolved through
  `UPSTREAM_ROOT`, never hardcoded), with the same PC_BUILD/platform/word-size macros the product
  host build uses — a different macro set would make the oracle a different
  *configuration* of c43 rather than c43.
- Stubs in the harness are fine and expected. They are the *environment*, shared by
  both implementations; what may not be hand-written is the *reference*.
- A harness header must not `#define` a name that upstream declares as a function
  or defines as a macro. That is the constant-copy defect in its most damaging
  form: the substitution reaches c43's own source, so the reference computes the
  harness's answer and the lane can never report a divergence in the substituted
  behaviour. `grep` the harness `.h` for `#define`s of names that resolve to
  functions or to `STD_*` glyph macros upstream.
- A conversion is not verified until the lane has been **seen to fail**: patch a
  behavioural change into the c43 file, confirm red, revert. A conversion that
  cannot be shown to fail has been assumed, not verified. **Read the result off the
  built artifact** (`.zig-cache/o/*/<exe>`), not off `zig build <lane>` — a Run step
  can report success from cache while the new binary fails.

**A reference is a FUNCTION, not a file.** Every hand-transliterated oracle FILE
is converted and the `frozen` list in
`.github/project/oracle-provenance-manifest.json` is EMPTY — but that is not the
same claim. Hand-written reference bodies can live inside a file that *also*
`#include`s c43 source, which is exactly why such a file is never eligible for
that list. `check-oracle-provenance.py` counts those separately and **both counts
are now zero**. Keep them there: every `oracle_*` reference body is c43's own
code, and the ratchet does not go back up.

These lanes are not differentials against c43, and their names say so:
`eigen_golden` checks hand-verified values, `distribution_spec` the closed forms,
`keyboard_entry_spec` hand-written expectations, `format_spec` libc's `printf`,
`t47_spec` and `t47dm42_spec` the checks their scripts make of their own results,
`t47_trace_spec` what `-DT47` switches off, and `jim_suite` the results Jim's
own tests expect. The `_spec` and `_golden` suffixes are part of the lane vocabulary in
`.github/project/lane_vocabulary.py`, so the battery and the negative control
still see them.

`math_wrappers` is a special case worth knowing before you touch it: its
`real_t` is a hand-declared struct, decNumber is not linked, and its `const39_*`
are placeholder decimals, so the c43 files it compiles (`grep -c '^#include ".*\.c"' build/tests/math_wrappers/math_wrappers_oracle.c`) run on fake arithmetic
and what the lane compares is CONTROL FLOW. Compiling more c43 into it does not
help — measured twice, recorded in the file. **There are two math-wrapper lanes
and they answer different questions.** `math_command_wrappers_parity` tells you
which paths a wrapper takes; `math_wrappers_full_core_parity` tells you what it
computes, because there both sides run on real decNumber and the real register
file. Each run prints its own case total. Neither substitutes for the other,
which is why the first is not deleted. In the vocabulary of
[official-references.md](official-references.md), that environment is a
**Fake** and its snapshot of call counters (`grep -c '_calls;' build/tests/math_wrappers/math_wrappers_test_runtime.h`) is a **Spy** — so a green run
there says the wrappers *called* the same functions with the same arguments, and
says nothing about whether they computed the right number.

### The rule: an owner must not change what it does because it is tested

A build-option conditional inside an owner is fine when it mirrors an upstream
`#if` — z47 is a 1:1 port of a C program full of them, and `DMCP_BUILD`,
`OPTION_*` and even `TESTSUITE_BUILD` (which c43 uses itself) all
have to be mirrored. It is a defect when it exists only because z47 has a harness.

That distinction is not academic. An owner compiled
`ERROR_INVALID_DATA_TYPE_FOR_OP` as 2 for the unit harness and 24 for the product;
the harness header carried the same 2; the lane's two sides agreed perfectly about
a number c43 has never used, and error codes in that lane were held to nothing.
The same flag gave the harness build a matrix header with **no `mtag` field**, so
no matrix angular-mode behaviour was reachable from the only lane that tests
matrices.

[check-owner-build-conditionals.py](https://github.com/ppigazzini/z47/blob/main/.github/project/check-owner-build-conditionals.py)
ratchets these. Its most useful clause is that an option which is neither
allowed nor banned is **a decision nobody has made** — that is what surfaced
`free_regions_are_inline_array` and `use_array_backed_global_registers`, the same
seam under names that do not start with `use_fake_`.

Feathers calls this a preprocessing seam; see
[official-references.md](official-references.md).

### The rule: a parity lane that is in no gate is not a lane

Adding a lane is half the work; the half that keeps it alive is putting it in
[run-host-parity-battery.sh](https://github.com/ppigazzini/z47/blob/main/.github/project/run-host-parity-battery.sh).
An unrun lane is worse than a missing one — it reads as coverage while proving
nothing, which is the same failure mode as a hand-written oracle one level up.

### The rule: know which surfaces the oracle cannot reach

The imported c43 tree answers one question — *does this owner still do what
upstream does?* — and there are two surfaces where it cannot answer at all. Both
produce green gates that mean nothing, so they have to be verified some other way
rather than assumed.

**Owners with no upstream counterpart.** Part of `src/` is port scaffolding that
c43 has no file for: the shared ABI module, the typed constant-blob accessors,
the dispatch and predicate helpers, the command-wrapper runtime. Nothing records
which owners these are. The join in
`.github/project/upstream-correspondence.tsv` starts from upstream's C files, so
such an owner simply appears in no row, and
[check-upstream-correspondence.py](https://github.com/ppigazzini/z47/blob/main/.github/project/check-upstream-correspondence.py)
checks only that every C file has an owner. A 1:1 diff says nothing about that
code, and neither do the per-owner parity oracles, because there is no c43
function to compile as the reference. It is held
by the shared testSuite and the native unit tests alone, and a change there needs
a behavioural test, not a reading.

**Code behind a firmware-only build guard.** Every lane that *runs* a program in
the local gate is a host build. An owner branch selected by `DMCP_BUILD`, by
`old_hw`, or by a `.freestanding` target test is compiled for the `dmcp` and
`dmcp5` object sets by step `[6i/11]` and linked for DM42 packages 1-3 by
`[10b/11]` — R47 firmware objects are not built by the gate — but nothing in the
gate executes it. So the gate proves those branches compile
and says nothing about what they do, by construction rather than because they are
correct. A guard that returns early on the firmware target changes what both
firmware images compute while every lane stays green. When a change adds or edits
a firmware-only branch, the evidence is a hardware or simulator check, and the
commit should say which one was run. `extra_info_on_calc_error` is a second case
of the same shape: it is forced off for the testSuite build, so the diagnostic
branches gated on it are outside the testSuite's reach even on the host.

This is not theoretical. Both known instances were found by accident, not by a
gate: the seven focused math differentials were broken at LINK time while the full
local gate stayed green, and `distribution_spec` had stopped COMPILING
entirely at HEAD — its module was rooted one directory too deep for its own
imports, and it had never been given the `abi` module, a second failure the first
one masked. Both are in the battery now.

The one exception, and state it out loud when you take it: **do not add a red lane
to the battery to "track" it.** A gate that is expected to fail is a gate somebody
disables. Fix it first, or leave it out and give it a milestone.

`check-oracle-provenance.py` (local gate and CI) keeps the file-level list empty:
re-adding an entry is a written admission that a lane cannot see c43 move, and it also
re-runs the one *generated* oracle's extractor (`charstring_diff`) and demands
byte-identical output. A compiled-from-c43 oracle needs no entry at all, because
`check-imported-tree-pin.py` already holds the source it includes to the pin.

Three of the five conversions took the FULL-CORE shape rather than a linked unit
oracle -- `calc_state`, `register_metadata`, `keyboard_state`. The rule for
choosing: if sharing the environment "for real" means sharing the register pool,
the value codecs or the GUI toolkit, the unit harness has to MODEL them, and then
the lane measures the model. In a full core they are shared by construction and
the stub burden is zero. `charstring_diff` is the precedent for the shape.

This is not a local invention. The external basis — and the table that classifies
every check kind in the tree, so a *new* check can be classified in one reading
instead of argued about — is in
[official-references.md](official-references.md) under *Test Oracle And
Differential-Testing References*. The short version: a `*_parity` lane is
**differential testing** (McKeeman 1998) against a **derived oracle** (Barr et
al. 2015), a hand-written oracle loses all of its power to **correlated failure**
(Knight & Leveson 1986) because it shares an author and a misreading with the
port, and a golden file is a **characterization test** (Feathers 2004) — a change
detector, never a parity reference.

## Which Lane To Run First

- docs-only change under `docs/`, `CONTRIBUTING.md`, or `README.md`:
  verify every key claim against live files; rerun `zig build --help` if targets
  or options are described; rerun `bash .github/project/check-source-ownership.sh`
  in both of its modes (plain and `check-worktree`) if imported-root or
  ownership claims changed
- upstream pin advance (resync): follow
  `.github/project/upstream-resync-runbook.md`, then
  `PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh`
- owner logic change: `zig build <owner>_parity`, then `zig build test`, then,
  if it must stay firmware-safe, `zig build dmcp_pkgs_all`, `zig build dmcp` and
  `zig build dmcp5`
- Zig/C boundary or generated-seam change:
  `bash .github/project/check-zig-c-boundaries.sh`, then the affected owner parity
  lane, then `zig build generated`
- host serialization / RNG / time / file-offset change (Windows LLP64 risk):
  `bash .github/project/check-portable-int-widths.sh`, then the owner parity lane;
  let the CI Windows lane adjudicate the runtime width behavior
- state-load or program-load parse change (untrusted-file surface): the owner
  parity lane, then `zig build pgm_load_fuzz` for `.p47` changes or
  `zig build state_load_fuzz` for `.sav` changes (`.d47` data-file import has
  no malformed-input lane), which drive the
  malformed-input corpora through the real load paths under UBSan -- not
  AddressSanitizer, despite the lane names; see
  [debugging.md](debugging.md). The per-owner cov tests only round-trip
  VALID files, so this lane is what covers truncated, oversized, and garbage
  input. See the memory-safety posture in
  [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md).
- generated-artifact change: `zig build generated`, then
  `git diff --exit-code` on the tracked generated artifacts
- host simulator / GTK change: `zig build sim`; if it touches LCD paint, pointer,
  or keyboard dispatch, `zig build simulator_smoke`
- firmware or linker-script change: `zig build dmcp_pkgs_all`, then `zig build
  dmcp` and `zig build dmcp5`
- package or release-proof change: the matching `dist_<host>` or firmware package
  target on the matching host OS; use `-Doptimize=fast` for the published
  desktop archive contract, and unpack a fresh archive when packaged runtime
  behavior matters

## Full Linux Sweep

`PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh` is the
maintained Linux sweep. Its closing banner names what only CI runs, and
[ci-and-release-workflow.md](ci-and-release-workflow.md#local-reproduction-map)
maps each of those surfaces to its job.

## Generated Artifact Diff Contract

After `zig build generated`, compare only the generated artifacts that step
refreshes. `workflow-imported-root-paths.sh generated-artifacts` prints all of
them, and CI's `linux-host-parity-artifacts` upload records them (files plus
SHA-256); the `upstream/src/generated/` outputs are gitignored, so that upload
is the only record of them. `workflow-imported-root-paths.sh
tracked-generated-artifacts` prints the tracked one, `build/generated/testPgms.bin`,
and is what CI's and `run-local-gate.sh`'s final `git diff --exit-code` takes; it
fails if a path on it is not tracked. Do not use unrelated diffs as proof the
generated-artifact contract moved.

Regenerate `build/generated/testPgms.bin` after any item-table change that adds,
removes or re-flags a programmable item -- the generator writes one step per
programmable item, so the image moves without the table growing, and a stale
copy fails the diff. That one output is z47's own baseline under `build/`, NOT the
imported `upstream/res/testPgms/testPgms.bin`, which stays byte-identical to the
pin and is held there by `check-imported-tree-pin.py`.

## Verification Change Rules

- When a lane is green and the behaviour is still wrong, switch tools rather
  than rerunning: [debugging.md](debugging.md) owns the differential
  procedure and the detector-to-bug-class map.
- Keep the smallest rerun lane explicit in docs and reviews.
- Update this page whenever a public target name, focused lane, guard script, or
  tracked generated-output list changes.
- Prefer executable checks over visual confidence; capture the actual exit code.
- If a lane cannot run locally, record the exact blocker and the narrower evidence
  checked instead.
