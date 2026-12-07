# Debugging z47

This page is about finding a defect the gate did not catch. Read
[tests-and-verification.md](tests-and-verification.md) first: it owns the
lanes and what each one locks. This page owns what to reach for when a lane is
green and the calculator is still wrong, and what each detector is blind to.

The port's defining advantage is that **the reference implementation is
runnable**. Upstream C47 at the pinned commit answers any question about
intended behaviour exactly, so the first move on a behavioural divergence is
never to reason about the Zig -- it is to make the C say what it does.

Last verified: 2026-10-23, Zig `0.17.0` stable. The upstream pin is
`UPSTREAM_COMMIT` in `../.github/project/upstream-pin.env`.

## What This Page Does Not Cover

| subject | owner |
| --- | --- |
| the lanes, the gate, and which to rerun | [tests-and-verification.md](tests-and-verification.md) |
| the memory-safety posture and boundary rules | [zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md) |
| upstream's own detectors (pool canary, leak scans, Valgrind, Frama-C, coverage floors) | the companion c47-r47-ci set's [debugging page](https://ppigazzini.github.io/c47-r47-ci/debugging/) |
| upstream memory limits per platform | the companion set's [memory page](https://ppigazzini.github.io/c47-r47-ci/memory/) |
| a term you do not recognise | [glossary.md](glossary.md) |

## Detector To Bug Class

| Bug class | Detector that CAN see it | Blind to it |
| --- | --- | --- |
| wrong value, right shape | the corpus (`zig build test`), with a value assertion | every sanitizer |
| wrong value in one owner | that owner's parity lane, `zig build <owner>_parity` | the corpus, if no case reaches it |
| out-of-bounds index, integer overflow, bad cast in Zig | Zig's own safety checks in a `debug` or `safe` build -- they panic with a stack trace | ASan, which never sees a checked access; **and the shipped firmware, built `small`, where the same access is silent unless the function opts in with `@setRuntimeSafety(true)` -- only the load-path functions do, and `check-idiom-ratchet.sh` prints how many as `untrusted_fns`** |
| C undefined behaviour in retained C (signed overflow, bad shift, bad cast, invalid enum) | `zig build test_asan` -- **UBSan** | the corpus, the parity lanes |
| heap overflow / use-after-free in retained C | on the paths they drive only, `zig build memcheck_suite` -- Valgrind's memcheck over both malformed-load corpora and the save/load round-trip -- and `zig build test_memcheck`, the whole testSuite under memcheck (Linux host, CI only). Everywhere else **nothing**: there is no AddressSanitizer here and Zig cannot link one -- see *What The Sanitizer Lanes Actually Run* below | every other lane in this tree |
| a write into FREE pool space inside `ram` | the pool-poison audit in `zig build state_load_fuzz` (`../src/shell/pool_poison.zig`, host only), once the load returns; `zig build memcheck_suite` and `zig build test_memcheck` at the faulting instruction, for a read as well as a write, because the pool marks its free blocks no-access for memcheck | every other lane |
| **one C47 block overrunning a live neighbour inside `ram`** | `zig build test_memcheck` and `zig build memcheck_suite`, at the faulting instruction: under valgrind every allocation carries a no-access guard block (`../src/shell/free_list.zig`). Only on the paths those lanes drive, and not for a block that has lived through a save or a load, whose guard the backup's whole-pool image opens | ASan, which sees `ram` as one allocation; Zig's checks, which never see `[*c]` pointer arithmetic; the pool-poison audit, which sees only free space; every lane that does not run under valgrind |
| malformed `.p47` program file | `zig build pgm_load_fuzz`, now genuinely UBSan-instrumented | the corpus, which only round-trips valid files |
| malformed `.sav` state file (`.d47` data-file import has no malformed-input lane) | `zig build state_load_fuzz` -- a generated corpus through the real `doLoad` at four load modes, checked under UBSan for crash/hang/safety-panic. **Read the caveat in [the tests page](tests-and-verification.md): only the files the generator pins with `expect_version` have an expected outcome, so for the rest a green run means "did not crash", not "was rejected correctly"** | `saveload_roundtrip` (round-trip plus golden snapshot), which loads valid files only; and the silent wrong-accept, for any file with no pinned expectation |
| ABI drift after a pin advance (struct layout, constant blob, item table) | `check-constant-offsets.py`, `audit-constant-parity.py`, `audit-item-table-parity.py`, `abi-layout-parity`; for an item row whose function or parameter changed, `check-item-seam-drift.py` | the corpus, which passes until the drift is reached; and the item-table audit, which checks the table against the C and passes while the row's owner is stale |
| the same constant given two values in two owners | a cross-owner consistency scan: extract the value from each owner and diff | every runtime lane, until one path is exercised |
| the same helper fixed in one owner and not its twin | `report-twin-divergence.py`: a ranked report over the `src/core/persist/` and `src/core/program/` twins, and `--check` (gate step 4d) holding the members of one upstream `#define` family at zero disagreement; for the Zig copies of one upstream header macro, the comparison section 2a of `../.github/project/upstream-resync-runbook.md` describes | every parity lane, which compares each owner against upstream and never two owners against each other |
| a function declared with another signature than its definition, or a ROM call at the wrong offset | `check-extern-signatures.py` (gate step 9b, and CI) | any lane, when the wrong width or return still reads plausibly; firmware-only ROM calls run on no lane at all |
| the same global given two widths in two owners | `check-extern-var-widths.py` and `check-c-type-alias-widths.sh` (CI only; the local gate's closing banner lists them) | every runtime lane on ELF, where the overrun lands in padding; and the width check itself for any type it cannot size -- it compares scalars and fixed arrays against `pub export var` definitions only, so a C array bound as a pointer variable (`extern var indexOfItems: [*]abi.Item` against `pub export const indexOfItems = [N]item_t{...}`) passed it and every lane |
| **behavioural divergence from upstream with no crash** | **the C-vs-Zig differential (below)** | everything else, by construction |
| **a code path that never runs** | reading the C, and asking what calls it | every green lane -- see the false-pass catalogue |

Two rows deserve emphasis.

**Zig's safety checks are a detector the C never had.** An index that upstream
reads out of bounds silently becomes a panic here. That is a feature, but it
means a faithful port of an unguarded C read is a crash waiting for the input
that reaches it. When one fires, first establish what upstream does with the
same input -- if the C also reads out of bounds, the fix is a guard whose
behaviour matches what the C's garbage read happened to produce.

**A green lane is not evidence a path ran.** The whole callback boundary between
core and shell was inert for months while the suite was green; see the
catalogue.

**A defect can be real on every target and observable on only one.** A store
that runs past the end of a global writes into whatever the linker put next, and
the linkers disagree about what that is. ELF lays z47's globals out in
definition order with alignment padding between them, so the stray bytes land in
padding and no lane anywhere can see them. COFF gives every export its own
`.bss$name` COMDAT and reorders them, so the same store lands on a live object.
When one target fails alone, the question is not what that target does
differently -- it is which latent write the other targets are absorbing.

## What The Sanitizer Lanes Actually Run

`zig build test_asan`, `both_asan`, `pgm_load_fuzz` and `state_load_fuzz` run **UndefinedBehaviorSanitizer**,
not AddressSanitizer. The `*_asan` names are historical and wrong.

**There is no AddressSanitizer in this tree and there cannot be one today.** Zig's
`sanitize_c` is the UBSan knob -- built the same C with `.off`, `.trap` and
`.full` gives zero `__ubsan` symbols for the first two and a non-zero count for
`.full` (`nm <binary> | grep -c __ubsan`), and zero ASan symbols in every case --
and Zig 0.17 ships no ASan runtime, so `-fsanitize=address` compiles and then
fails to link (`undefined symbol: __asan_report_store1`). Reaching real ASan means
linking the host's `libclang_rt.asan`, a new host-toolchain dependency for a
deliberately Zig-only project. Until someone takes that decision, **the only lanes here that
detect a heap overflow or a use-after-free are `memcheck_suite` and
`test_memcheck`**, and only on the paths they drive; see the end of the next section.

What UBSan does catch is live now and was not before: signed overflow, bad shifts,
out-of-range casts, invalid enum values, null-pointer arithmetic and the rest of
the C undefined-behaviour set, across the whole retained C on every one of those
lanes, except the two exclusions below.

**Two checks are excluded, each individually and for a filed reason** -- never a
blanket quietening. They live in `sanitizer_exclusions` and
`vendor_sanitizer_exclusions` in `../build/common.zig`:

| exclusion | scope | why |
| --- | --- | --- |
| `-fno-sanitize=alignment` | all C | upstream's testSuite reads a short integer as `*REGISTER_SHORT_INTEGER_DATA(r)`, a `uint64_t` at a pool block address that the C47 allocator aligns to 4, not 8. The access is upstream's own C; the fix is an upstream report. `abi.Real34` carries `decQuad`'s alignment of 4 (`zig build abi-layout-parity` asserts it), so decNumber's `decQuad` reads are aligned |
| `-fno-sanitize=shift` | vendored `upstream/dep/` only | decNumber's own `n = n<<1` signed-shift overflow in `decExpOp`. Third-party code z47 must not diverge from; the fix is an upstream report |

Removing either should turn a lane red with a genuine finding. If it does not,
the exclusion has outlived its reason and should go.

**How this went unnoticed, and what stops it recurring.** `common_c_flags` passes
`-fno-sanitize=undefined` to every C source, which silently overrides
`Module.sanitize_c`; a lane could ask for a sanitizer, be given one, and link
zero instrumentation, with no symptom but an absent symbol nobody looked for. A
`comptime` block in `../build/common.zig` now fails the build if any
sanitizing flag list carries that blanket flag, and asserts the product lists
still do.

Verifying by hand is possible but has a trap worth knowing: a case-insensitive
`grep -ci asan` on the testSuite binary matches `getRegisterAsAnyReal`-style
names, which are not sanitizer symbols. Count `__ubsan` with `nm` instead, and
take the binary from `ls -t` on the build's own output rather than
`find | head`, which cheerfully returns a stale cached copy -- or, if the name
does not exist, nothing at all, leaving `ls` to list your working directory.

## Why ASan Cannot See The Calculator's Memory

Even if the lanes above are ever made to run a real AddressSanitizer, it would be
blind to almost every object the calculator owns. That is a property of the memory
model, not a gap in any lane, and it is worth knowing before anyone invests in
getting a runtime linked.

Registers, named variables, programs, formulae, menus and the GMP heap do not
come from `malloc`. They come from `ram` -- one pointer
(`upstream/src/c47/c47.c`) to a
single block of `RAM_SIZE_IN_BLOCKS` 4-byte blocks, 65534 of them on new
hardware and the host, carved up by the C47 block allocator in
`../src/shell/free_list.zig` (`freeListAlloc` / `freeListRealloc` /
`freeListFree`) and addressed by 16-bit block index, with 65535 reserved as the
`C47_NULL` pointer.

ASan instruments allocator calls and shadows the redzones around them. It sees
`ram` as **one** ~256 KiB allocation. A register block that writes past its own
size into the next block's bytes is, to ASan, a write well inside a live
allocation -- exactly the picture a correct program presents. The detector only
fires when a write leaves the whole pool, which is the rarest form of the bug and
the one a wrong block index is least likely to produce.

Zig's own safety checks do not cover it either. Blocks are reached through
`[*c]` pointer arithmetic off `ram`, and a many-item pointer carries no length,
so there is no bound for a checked access to test. Neither detector checks the
calculator's principal data structure spatially, in any build mode; the only
spatial checks on `ram` are the two free-space detectors below.

Two consequences for debugging:

- A green `test_asan` proves the testSuite ran under UBSan. UBSan checks
  operations, not addresses, so it says nothing about the register store either
  way. Do not cite it as evidence that a block-allocator change is safe.
- The available detector for this class is the differential: run the same input
  through upstream C and through z47 and compare the resulting state, which is
  what the owner parity lanes do (`saveload_roundtrip` is not one: its golden is
  z47's own save output, so it checks round-trip idempotence and cannot see a
  divergence from upstream). A corrupted neighbour
  block shows up as a wrong value, not as a crash -- so it is a *wrong value,
  right shape* bug, and belongs to the first row of the table above.

ASan's manual-poisoning API for custom allocators is not available, because Zig
ships no ASan runtime to call. Two detectors stand in for it, and neither needs a
runtime linked into the binary:

- A poison pattern written into the pool's free space and audited after each load
  (`../src/shell/pool_poison.zig`, armed by `zig build state_load_fuzz`, host
  only). It catches a write into free space, after the fact.
- Valgrind's memcheck. Its client requests (`std.valgrind.memcheck`) compile to an
  instruction sequence that does nothing outside valgrind, so the product carries
  them unchanged. `../src/shell/free_list.zig` marks every free block no-access and
  every newly claimed block undefined, and the three paths that rewrite the free
  list wholesale do the same: `doFnReset`, the state restore and
  `resizeProgramMemory`. `zig build memcheck_suite` runs both malformed-load
  corpora and the save/load round-trip under memcheck, so a read or write of a
  free block, or a branch on bytes nothing wrote, stops at the instruction. The
  backup's whole-pool dump is the one reader entitled to free and unwritten
  bytes, and lifts the marking for its own read. `zig build test_memcheck` runs
  the whole testSuite the same way. Both need `valgrind` on the host and run in
  CI only. A host binary whose `.text` is writable gets no symbols from valgrind,
  so every frame prints as `???`; `abi.codeSection` and `abi.codeDataSection`
  keep constant tables out of it, and `readelf -SW <binary> | grep ' \.text '`
  shows `AX` when it is right. The host build targets a baseline x86-64 CPU, which is what
  lets valgrind decode it: a binary built for the native CPU can die of SIGILL on
  an instruction valgrind does not know.

Two claimed blocks side by side are one addressable run, so an overrun from one
live block into the next would be invisible to memcheck too. Under valgrind the
allocator therefore takes one block more than asked for and marks it no-access
(`../src/shell/free_list.zig`), and the first byte written past an
allocation's end stops at the instruction. The guard is decided at run time by
`std.valgrind.runningOnValgrind()`: every lane that is not under valgrind keeps
upstream's pool layout, which is what the testSuite measures, and the firmware
compiles the layer out. Two limits follow from the design. A request that fits a
free region exactly is served unguarded, so filling the pool to its last block
behaves as it does upstream. A block that lives through a save or a load is
unguarded until it is freed, because the backup reads and writes the pool as one
image and marks all of it addressable. See gap 3 in
[zig-c-boundaries-and-rewrite-policy.md](zig-c-boundaries-and-rewrite-policy.md).

## The C-vs-Zig Differential

The procedure that finds a behavioural divergence with no crash, no assertion
and no clue. It is the highest-value technique in this repo.

**1. Build the reference at the pin.** Never at upstream `master` -- a
divergence against an unpinned reference may be a port gap or may be an upstream
change you have not imported yet, and you cannot tell which.

```bash
git -C ../c43 worktree add --detach ../c43-pin "$(grep UPSTREAM_COMMIT .github/project/upstream-pin.env | cut -d= -f2)"
cd ../c43-pin
meson setup build.sim --buildtype=custom -DRASPBERRY="$(tools/onARaspberry)" -DDECNUMBER_FASTMUL=true
ninja -C build.sim src/c47/vcs.h            # first, or the build dies on a missing header
ninja -C build.sim src/testSuite/testSuite
```

Work in worktrees on both sides. The reference gets instrumented and thrown
away; the z47 side gets instrumented too, and nothing should be committed from
either.

**2. Reproduce with the smallest list that still diverges.** Both binaries take
a list file of corpus test names. The runner resolves each entry, and
`../../c47/items.h` for `Item:` directives, from the list's own directory, and
exits 255 on an entry it cannot open. On the z47 side keep the list outside
`upstream/` and give its entries the hop to the corpus, as
`build/tests/testSuiteList_logical_boolean_ops.txt` does. A list outside
`upstream/` cannot run a file that uses `Item:` -- the lookup lands on
`<list dir>/../../c47/items.h` and the run exits 255 -- so
`grep -l '^\s*Item:' upstream/src/testSuite/tests/*.txt` names the files a
z47-side reduction must leave out; in the throwaway
`../c43-pin` worktree, write it in `src/testSuite/tests/`.

Shrink by bisecting the list, not by truncating it: a truncated prefix can drop
the test that resets the state the failure depends on, so the C fails too and
the differential goes quiet. A state-dependent failure that survives down to two
files is worth the minutes it takes to find -- it turns a full-suite run into a
two-second loop.

**3. Print the same line from the same place on both sides.** Add the probe to
the C in the throwaway worktree and to the Zig owner, with an identical format
string, then diff the two streams. The first differing line is the bug. Work
outward from it: state at entry, then per-iteration values, then per-step values.

**4. Instrument in z47-owned surfaces only.** Never edit the imported tree --
`upstream/` in this repo -- to add a trace; it is the measuring instrument, and
`check-imported-tree-pin.py` holds it byte-identical to the pin. z47's own `src/`
is a z47-owned surface and is the right place for the Zig side of a probe. The
throwaway `../c43-pin` worktree is the place for C probes.

`gdb` cannot attach to a running process here (`ptrace_scope` is restricted), so
a spin cannot be diagnosed by attaching. Print a counter from the suspect on
both sides and diff the sequences instead -- that is what located a solver that
never converged, in one pass.

## Type-Checking Another Target's Code Before CI

Zig analyses only what a build reaches, so a function behind
`builtin.os.tag == .windows` or `.macos` is never type-checked by a Linux build.
A type error there -- a binding changed in one owner and not in an OS-gated
caller -- passes every local lane and fails only on that platform's runner. The
host build's own object commands, retargeted and emitting nothing, close the gap
in minutes:

```sh
cache=$(mktemp -d)   # a fresh cache, so every object compiles and is printed
zig build both --verbose --cache-dir "$cache" 2>&1 \
  | sed -n 's/^info(verbose): //p' | grep -- '-Mroot=src' > objcmds.txt
while IFS= read -r cmd; do
  echo "$cmd" | sed -E 's/-target x86_64-[a-z0-9_-]+/-target x86_64-windows-gnu/g;
                        s/ --listen=-//; s/$/ -fno-emit-bin/' | bash
done < objcmds.txt
```

Swap the target for `aarch64-macos` to cover the macOS runner. Each command is
an ordinary `zig build-obj`, so an error names the file and line as a build
would. It checks types, not behaviour: the platform's runner still has to run
the code.

## Finding A Stray Write On A Lane You Cannot Run

The differential above needs both sides in front of you. When a target fails and
you have no machine of that kind -- a CI lane, and nothing else -- the corpus and
a self-resolving data breakpoint replace it. Both are cheap; the ordering is what
matters, because each step must cost one CI round and no more.

**1. Turn the symptom into values before theorising.** An error string names a
branch, not the term that took it. `graphPlotstat` gates every plot on three
terms and reported only "There is no statistical data available!", which is
equally consistent with lost statistics and with a lost matrix name. A helper
that read each term back into `REGISTER_X` answered it in one round:
`plotStatMx[0]` was `0`, the sums pointer was live, `SIGMA_N` was `5`. The data
had never been lost. **Prefer an assertion in a z47 harness under `build/tests/`
to a print**: it survives as regression coverage and costs the same round. Never
add a case or a probe to the imported corpus, which shifts the line numbers the
suite reports failures against.

**2. Bisect in time with a program, not with prints.** Running a second program
from a z47 harness that stops short of a suspect step says which side of it the
damage falls on. A `SCATR` with the `SNAP` dropped failed identically, which
placed the corruption in the plot rather than the screen capture and retired half
the search space.

**3. Watch the byte, not the address.** A page-protection data breakpoint that
reports only when the faulting address *equals* the watched byte will miss every
store that begins below it and runs over it -- and will then report, with total
confidence, that nothing wrote the byte. That single wrong conclusion cost
several rounds here. Snapshot the byte on the fault, single-step the faulting
instruction, and report only if the byte **changed**. That catches the writer
whatever the store's width or start offset.

**4. Resolve symbols in-process, never from a hand-picked list.** Printing the
addresses of the functions you suspect only works if the answer is one of them;
twice it was not, and the reported address fell in a gap. Generate the whole
table instead -- every `pub export fn` and `pub export var` in `src` as
link-time address constants -- and have the probe search it for the nearest
symbol at or below the faulting address. The report then names itself:

```
store is in  fnReturn+0x1c0
victim  is   pemCursorIsZerothStep+0x0
code: c7 05 f9 4f 08 01 01 00 00 00
```

**5. Dump the instruction bytes.** Sixteen bytes at the faulting `RIP` are
disassembled locally without the failing target's binary. Above, `c7 05 <disp32>
01 00 00 00` is `MOV DWORD PTR [rip+disp], 1` -- a four-byte store of `1`, which
is the whole diagnosis: the flag is one byte.

**6. Turn the finding into a gate before deleting the probe.** The probe is
throwaway; the class is not. Write the check, prove it fails against the real
defect by restoring it, then remove the probe in the same commit.

## False-Pass Hazards

Every one of these has passed a broken thing at least once.

1. **A green suite says nothing about code that never runs.** The core-to-shell
   host-hook table was compiled once per build object, so the shell's install
   reached only its own object and every core-side `refreshScreen` was a silent
   no-op -- with the suite green. Making it live exposed three separate ported
   divergences in one afternoon, each invisible until then. **When a call is
   routed through an installable hook, prove the hook is installed in the lane
   you are trusting.** `nm <binary> | grep <hook>` returning more than one
   symbol is the tell.
2. **An error raised in a display path is not cosmetic.** The redraw runs inside
   the solver and the integrator, so an error code left behind by a paint
   routine aborts the next step of the program the engine is evaluating. A stray
   `lastErrorCode` is a wrong answer, not a stray message.
3. **`0 TESTS FAILED` printed before a crash is not a pass.** Capture the exit
   code; the suite prints its summary and can still abort afterwards.
4. **An orphaned `*_cov.txt` never runs.** A corpus file that is registered in
   `funcTestNoParam[]` but not added to the list file silently never executes.
   On a resync that imports a new `*_cov.txt`, confirm `testSuiteList.txt` lists
   it and the total case count rose by its `Out:` lines.
5. **A parity harness lags the owners it links.** The oracles link a hand-curated
   fake `c47.h` plus stub runtimes. A newly ported cross-owner call breaks them
   at link time, and the break is in the harness, not the port. Expect this class
   on every pin advance and fix it in the z47-owned test surface, never in the
   imported tree.
6. **A stale build is not evidence.** Confirm the binary you ran is the one your
   edit produced, especially when a build step and a run step share a command
   line.
7. **A suite that got faster deserves suspicion.** A run that ends early produces
   fewer findings, and fewer findings can pass a baseline diff.
8. **A width agreed within one owner can still be wrong.** `extern var` states a
   width; nothing checks it against the `export var` that defines the symbol. A
   declaration wider than the definition makes every store through it write past
   the end of the real object. Four owners aliased `bool_t` to `u32` where C
   defines it as one byte, so `pemCursorIsZerothStep = 1` compiled to
   `MOV DWORD PTR [rip+disp], 1` and put three zero bytes past a one-byte flag;
   on Windows the third landed on `plotStatMx[0]` and every stat plot lost its
   matrix name while its statistics stayed perfectly intact. Each owner was
   self-consistent and the corpus was green for eight days. **Only the
   combination is wrong, so only a cross-owner check finds it** --
   `check-extern-var-widths.py` resolves each file's type aliases and compares
   every declaration against its definition.
9. **A negative-control kill can be a compile error.**
   `check-oracle-negative-control.py` counts a mutant whose lane fails to build
   as killed, so a replacement that does not compile says nothing about the
   lane. Keep each mutant compilable (an unused parameter becomes `_ = param;`)
   and confirm a new mutant's kill is behavioural before trusting it.

## Reading The Upstream C

The imported tree is the specification. Two habits pay for themselves:

- **Read the pinned C, not your memory of it.** `git -C ../c43 log -S<symbol>`
  finds the commit that introduced a behaviour, and its message usually explains
  the bug it fixed -- which is the fastest way to learn whether a z47 gap is a
  missed port or a deliberate divergence.
- **Check whether the hunk you are porting had siblings.** Upstream commits
  routinely fix one symptom in three files. `git show --stat <sha>` before
  porting, and confirm each hunk landed or was consciously skipped.

When the answer is "upstream changed this and z47 did not follow", the fix
belongs in the port and the finding belongs in the ledger. When it is "upstream
does this and it is wrong", the port matches upstream anyway: behavioural parity
is the contract, and a divergence -- however correct -- is a divergence.
