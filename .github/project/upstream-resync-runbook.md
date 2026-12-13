# Upstream resync runbook

The ordered procedure for advancing the imported upstream C baseline (the pin in
`upstream-pin.env`) and re-deriving z47's Zig port on top of it. Written after the
first all-Zig resync (`f553b07f → 0caee2adc`), whose four CI failures are encoded
below as guardrails so the next resync is a checklist, not a rediscovery.

## 0. Scope the range (never a whole-tree diff)

- We track upstream **`master`** only. Feature/WIP branches ahead of master are NOT
  the mainline — do not import them.
- **Import with the script, never by hand.** Fetch the new pin into this
  repository, look first, then import:

  ```bash
  git fetch upstream master
  python3 .github/project/import-upstream-pin.py <newpin> --dry-run
  python3 .github/project/import-upstream-pin.py <newpin>
  ```

  It takes the old pin and the new pin, each minus the `[not-carried]` paths
  of `imported-tree-divergences.txt`, and three-way merges the difference into
  `upstream/` with `git merge-tree`. So it brings every added, changed,
  renamed and deleted path of the range, leaves every not-carried path out, and
  keeps a `[patched]` file's divergence. A patch that collides with upstream's
  change stops the import as a conflict, with nothing changed. It then stages
  the result and moves `UPSTREAM_COMMIT` and `UPSTREAM_PIN_UPDATED`. It does
  not commit: the import and the Zig port land together as the resync commit,
  on a linear history. It refuses a dirty tracked tree, and an imported tree
  that is not at its current pin. It names the changed upstream `.gitignore`,
  `.gitattributes` or `.gitmodules`, whose rules z47 mirrors by hand in its own
  root copies.
- z47's imported tree is a SNAPSHOT, not a git descendant of the pin: the pin is
  never an ancestor of `HEAD`, so the ownership and pin checks diff against the
  pin itself.
- **Paths outside the script need the `upstream/` hop.** A diff taken against an
  upstream ref emits upstream-relative paths: `src/c47/foo.c` in
  `report-resync-worklist.py`'s output is `upstream/src/c47/foo.c` here.
  Ledgers, baselines, and correspondence TSVs stay upstream-relative — do NOT
  rewrite them to add the prefix (see `.github/project/upstream_paths.py`).
- **`docs/appnotes/` is deliberately NOT carried.** It was 101 MiB — two thirds of
  the whole tracked tree — of published application notes and their .odt/.docx/.zip
  sources, and nothing in the build, the test corpus, or CI reads any of it. The
  copy here was also a drifted partial mirror: 79 of upstream's 109 files already
  pruned, several documents present twice under different spellings, and four
  blobs that were older revisions of notes upstream now ships newer. Read them in
  the upstream repo. **Do not re-add the directory on a resync**: it is
  `[not-carried]`, so the import script never brings it, and
  `check-imported-tree-pin.py` fails on any file present under a `[not-carried]`
  path.

## 1. Import + seam re-sync (mostly "free")

The seams re-sync deterministically; run their audits after importing:

- **Item table** — `LAST_ITEM` and `src/shell/display/items/items.zig`'s `indexOfItems` mirror
  `items.c`. Re-emit with `audit-item-table-parity.py --emit`; the row→line splicer
  counts `.{ .func` rows (NOT `line = base + N`). Gate: `audit-item-table-parity.py`.
- **Constant blob offsets** — when upstream changes constants (adds one, or even
  just changes a constant's *digit count* — see the 80244c7f resync) the whole blob
  shifts and every hardcoded offset breaks (stale offset → decNumber reads a garbage
  digit count → xcopy SEGV). This is **automated** now, `--fix` does the by-name remap
  for all five offset classes (abi `constants.zig` `at()`, `constR(N)` in
  frontier_display/screen/addons, `conversionFactorOffsets[]` + `OFF_const_NAME` in
  frontier_conversion_units, `offset_const_*` in math_runtime_helpers, and the WP34S
  Lanczos base):
  1. regenerate the OLD `constantPointers.h`: `git show <oldpin>:src/generateConstants/generateConstants.c > upstream/src/generateConstants/generateConstants.c && rm -rf .zig-cache && zig build constants && cp upstream/src/generated/constantPointers.h /tmp/old_cptr.h` (the `rm -rf .zig-cache` is REQUIRED — the constants build caches the generator across a source swap);
  2. restore + regen the new header: `git show <newpin>:src/generateConstants/generateConstants.c > upstream/src/generateConstants/generateConstants.c && rm -rf .zig-cache && zig build constants`;
  3. `python3 .github/project/check-constant-offsets.py --fix --old-constant-pointers /tmp/old_cptr.h` — remaps every offset by name (proven byte-identical to the hand remap; idempotent on an in-sync tree). It rewrites OFFSETS only, not the trailing `// = const_X` name comments (update those by hand on the rare digit-count *rename*).
  Gate: `zig build constants && python3 .github/project/check-constant-offsets.py`
  (default = check) confirms the abi accessors; the owner tables are testSuite-gated.
- **abi struct layout** — gate: `zig build abi-layout-parity`.
- **Font seams** — the printer-font glyph tables under `src/shell/generated/` are
  regenerated from upstream C: `python3 .github/project/generate-font-seams.py
  --repo-root .`. Gate: CI runs it with `--check`; the local gate does not.
- **Constant/enum mirrors** — gate: `audit-constant-parity.py`.

- **Item seam vs owner** -- `check-item-seam-drift.py` FAILS on any changed
  `(func, param)` row. That is the point: the table is byte-dumped and advances by
  itself, so each changed row is a behavioural change whose OWNER must be checked
  before `--bump`. The other seam gates verify the table against the C and will
  pass while an owner is stale.

## 2. Re-port behavioral drift

Get the worklist first, do not grep and hope:

```bash
python3 .github/project/report-resync-worklist.py <oldpin> <newpin>
```

It diffs the imported C in `../c43` between the pins, so that checkout must hold
both commits first; fetch it over https
(`git -C ../c43 fetch https://gitlab.com/rpncalculators/c43.git master`), since
an ssh remote there can hang. For each changed `src/c47/*.c` it names the
owner(s) to re-port — resolved by the FUNCTION the diff touched (via the
correspondence manifest), so a change inside a many-owner file like `matrix.c`
points at the single owner that holds it, ranked by churn. A C `static` has no
public symbol, so it resolves to whichever of that file's owners defines it as a
private `fn`; only a hunk with no function context, such as a data table, falls
back to every owner of the file. It also flags added files with no owner yet and
deleted files whose owner is now orphaned.

Then re-derive the changed C behavior into those owners (never edit `upstream/`). Prefer
**idiomatic fixed-width Zig** over transliterated C — see the Windows trap in §4 and
the `c_long`/`c_ulong` rule in AGENTS.md.

A green testSuite proves nothing about a branch no case reaches, and a resync
that changes a tie, a boundary or an error path often lands on one. Write the
smallest scratch case list that does reach it, confirm that it fails on the C at
the old pin and passes on the C at the new one, then run it on the Zig core: the
C-vs-Zig differential in `docs/debugging.md` covers building the reference and
writing the list. Keep the list out of the tree, since the shared testSuite stays
upstream's, and record the result in the resync commit.

### 2a. A macro that becomes a function

z47 ports a header macro as a local helper in every owner that expands it, so one
upstream macro has as many Zig copies as it has users. When upstream turns that
macro into a function, the port is not finished when the function exists in its
owner: every copy collapses onto it, the way the C call sites now do. Find the
copies by the macro's name and by the shape of its body, since some carry a
suffix or a different name, then point each one at the single definition:

- a pure value helper (no C call, no global) lives once in `src/abi/` and every
  owner aliases it; the C-ABI symbol upstream exports wraps that definition in the
  owner of the upstream file;
- a function over C state is defined in its owner; owners in the same build object
  `@import` it, and other objects bind it with one `extern` declaration per object
  (registers.c's queries are declared once, in `src/abi/registers.zig`).

The new external symbols also reach the C lanes. `zig build test` names the ones
`testSuite.c` calls; the oracles that compile the changed C need a declaration and
a recording fake in their harness, or the lane stops compiling. Comparing the
copies against each other before deleting them is worth the time: the 4d050f37e ->
b847c5844 resync found four copies that disagreed with upstream, a C array bound as
a Zig pointer variable among them, and no lane had seen any of the four.

### 2b. The parity oracles — what a resync still owes them

`report-resync-worklist.py` names the Zig owner of a changed C file. That used to
leave a gap: five parity oracles reproduced a c43 file BY HAND, so a c43
change ported into the Zig owner but not the oracle turned the lane **red on a
correct port**, and a change ported into neither left it **green on a divergence** —
the worse half, and the reason that report exists.

**That gap is closed.** All five oracles now `#include` their c43 counterpart, so a
pin bump moves the reference automatically and the lane fails on its own if the Zig
owner was not re-ported. There is nothing to re-transliterate and nothing to `--bump`.

What still needs attention on a resync:

1. `check-oracle-provenance.py` re-runs the one GENERATED oracle's extractor
   (`build/tests/charstring_diff/extract_oracle.sh`) and fails if the committed
   output is stale. Re-run it and commit the result.
2. The compiled-from-c43 oracles carry a RENAME BLOCK — one `#define` per symbol the
   c43 file gives external linkage. A resync that adds an exported symbol to
   `flags.c`, `saveRestorePrograms.c`, `saveRestoreCalcState.c`, `registers.c` or
   `keyboard.c` breaks the link with a duplicate-symbol error. Re-derive the block
   mechanically rather than reading the header:
   `nm -g --defined-only <file>.o | awk '{print $3}'`.
3. `check-harness-constant-copies.py` fails if a harness header hand-declares a c43
   constant that is not already in its recorded backlog. The fix is never to edit the
   copy: use `build/tests/c43_oracle.zig`'s `addUpstreamHeaderRoots` and include c43's
   own headers.
4. `t47_product_parity` measures z47's `t47` against upstream's own, which
   `build-upstream-t47.sh` builds with upstream's `make t47` at `UPSTREAM_COMMIT`.
   A pin advance moves that reference too: the gate rebuilds it when the commit
   it records differs, and CI's cache is keyed by the pin. Its first run on the
   new pin shows every change the range made to `t47` that z47 has not ported.

### 2c. A Jim bump

Upstream pins Jim Tcl as the `dep/jimtcl` submodule, and regenerates what it
bakes from Jim under `src/t47/` with `src/t47/regen-jim-baked` when it moves
it: the Tcl libraries and static-extension loaders in `src/t47/jimgen`, the
per-OS `jimautoconf` headers and `jim-config.h`. The import carries the gitlink
and those files with the pin, and `check-imported-tree-pin.py` holds the gitlink
at upstream's commit, so z47 regenerates nothing. The worklist's JIM section
names a range that moves either.

After the import:

1. `git submodule update --init upstream/dep/jimtcl`, so the build reads the
   new sources.
2. Diff `src/t47/meson.build` across the range. `build/host/jim.zig` lists
   Jim's core, extension, platform and baked sources and its C flags in
   meson's order, and follows any change by hand.
3. Diff `jim.h` across the two Jim commits. `build/host/jim_runtime.zig`
   re-derives the header's macros and inline functions over its struct fields
   (`Jim_IncrRefCount`, `Jim_SetResult`, `Jim_CmdPrivData` and the rest), so a
   change to either is ported there; the rest of the binding is translated from
   `build/tools/translate_c/jim_boundary.h` on every build.
4. If upstream's `.gitmodules` changed Jim's URL, reconcile z47's root
   `.gitmodules` by hand: the import leaves that file out and names it. The
   package notices read the URL from it and the commit from the gitlink, and
   copy Jim's `LICENSE`, so they need no edit.
5. Diff `make-c-ext.tcl`, `jimsh.c` and `jim-interactive.c` across the two Jim
   commits. `build/tools/make_c_ext.zig` ports the generator, and its tests
   require it to write the libraries in `src/t47/jimgen` at the new pin byte
   for byte; `build/host/jim.zig` builds `jimsh` from the other two.
6. Run `zig build jim_suite` on each OS. A test that newly fails is either a
   defect to report to Jim or upstream, or a failure to record in
   `build/tests/jim/jim_suite_expected.txt` with why; a recorded one that now
   passes comes out of the list.

The lanes that reach Jim are `jim_test`, `jim_suite`, `t47_spec`,
`t47_value_parity`, `t47_dsl_parity`, `t47_trace_spec` and
`t47_product_parity`.

## 3. THE GATE — run the full local gate before every push

**`PATH="$PWD/.venv/bin:$PATH" bash .github/project/run-local-gate.sh`**

This reproduces the Linux CI verdict: governance checks + the host-parity
build/test/oracle battery (`run-host-parity-battery.sh`, byte-identical to the CI
step) + the tracked-generated-artifact diff. `zig build sim` and `zig build
test:unit` are NOT the gate — three of the first resync's four failures were green
under sim+test:unit and only surfaced in CI:

1. **A parity oracle stopped COMPILING** (`math_command_wrappers_parity`: upstream
   moved a helper's call site to a TU included before its definition in the
   multi-`#include` oracle harness → needs a forward decl). Caught by the battery,
   not by sim/test:unit.
2. **A stale generated artifact** (`build/generated/testPgms.bin`, z47's own image;
   upstream's `res/testPgms/testPgms.bin` stays at the pin): the item table grew
   but the tracked binary was not regenerated. `zig build testPgms` (deterministic)
   + commit. Caught by the artifact diff. Regenerate it on every item-table/pin
   advance.
3. **Source-ownership** red — see §5.

## 4. The Windows LLP64 trap (the one lane you can't run locally)

The fourth failure only reproduces on Windows: `c_long`/`c_ulong` are 64-bit on LP64
(Linux/macOS) but **32-bit on Windows LLP64**, so an `@intCast` of a wider value
truncates and PANICS at runtime on Win64 only. `saveStateValue` cast a full 64-bit
state word to `c_ulong` and panicked the Windows testSuite.

- Guard: **`check-portable-int-widths.sh`** (in the local gate and CI) flags
  value-carrying casts to `c_long`/`c_ulong`; use `i64`/`u64` instead, or allowlist
  a provably ≤32-bit value in `portable-int-width-allowlist.txt`.
- The lint is a Linux-runnable proxy, but it cannot catch every Windows-only issue.
  If a resync touches host serialization / RNG / time / file-offset code, either
  reason explicitly about LLP64 widths or run the Windows testSuite (locally via a
  `x86_64-windows` cross-build under Wine, or just let the CI Windows lane adjudicate
  and be ready to fix a width panic).

## 5. Finalize — pin + ownership + ledger, together

Do this as ONE step, and know that **until it lands, every pushed in-progress commit
fails the source-ownership lane** (the tree is at the new pin while `upstream-pin.env`
still names the old one, so newly-imported files read as unapproved). Either finalize
early, or expect (and ignore) source-ownership red until the finalize commit:

- `upstream-pin.env`: bump `UPSTREAM_COMMIT` + `UPSTREAM_PIN_UPDATED` (verify the new
  pin is an ancestor of `upstream/master`).
- `source-ownership.txt`: register any new imported files under
  `[approved-z47-additions-under-imported]`.
- `upstream-port-ledger.tsv`: add the required status row for the new pin.
- Raise any idiom-ratchet ceiling the resync legitimately needed (e.g. new mandated
  dispatch `callconv(.c)` exports).

Do **not** merge the sync branch to `main` until `run-local-gate.sh` is green and the
full CI matrix (Linux + macOS + **Windows**) is green.
