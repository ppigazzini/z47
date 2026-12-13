#!/usr/bin/env bash
#
# One-command local reproduction of the Linux CI lanes that can run on Linux, for
# use BEFORE pushing a change (especially an upstream resync). Runs the same
# governance-check scripts CI runs as separate jobs, then the host-parity
# build/test/oracle battery (run-host-parity-battery.sh, identical to the CI
# step), then the firmware link for every DMCP package variant, then the tracked
# generated-artifact diff. Fails fast on the first red.
#
# It is NOT the whole CI verdict, and the closing banner says so: the Windows and
# macOS host lanes cannot run here, and CI additionally packages and publishes the
# firmware artifacts. Do not read a green run as more than it claims.
#
# An oracle that stopped compiling, a stale generated artifact and a
# source-ownership violation are all invisible to `zig build sim` and
# `zig build test:unit`; this catches them before CI does. A Windows LLP64
# int-width panic is not among them: only the Windows lane can show it (see
# upstream-resync-runbook.md).
#
# Usage:
#   bash .github/project/run-local-gate.sh
# Environment:
#   XVFB   GUI wrapper for `zig build test` (default "xvfb-run --auto-servernum"
#          if xvfb-run is on PATH, else empty). Override to "" on a real display.
#   UPSTREAM_T47
#          upstream's t47 for t47_product_parity (default: built at the pin into
#          .zig-cache/upstream-t47 by build-upstream-t47.sh, which needs meson,
#          ninja, xlsxio_xlsx2csv and network).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

if [[ -z "${XVFB+x}" ]]; then
  if command -v xvfb-run >/dev/null 2>&1; then
    export XVFB="xvfb-run --auto-servernum"
  else
    export XVFB=""
  fi
fi

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
# Runs a command quietly and prints what it said only when it fails. A command
# whose output goes to /dev/null kills the gate at its step banner with nothing
# on the screen when it fails, which tells nobody what broke.
quiet() {
    local out
    if ! out="$("$@" 2>&1)"; then
        printf '%s\n' "$out"
        return 1
    fi
}

step "[1/11] zig fmt and shellcheck"
./.github/project/check-fmt.sh
# Every z47-owned shell script; the imported tree is upstream's to lint.
git ls-files -z '*.sh' ':!upstream' | xargs -0 shellcheck
step "[1b/11] filename hygiene"
bash .github/project/check-filename-hygiene.sh
step "[1c/11] file cohesion"
bash .github/project/check-file-cohesion.sh
step "[2/11] native unit tests (zig build test:unit)"
zig build test:unit
# A test block runs only from a file the build analyses as a test root; one that
# is merely imported is left out of the binary with no message.
quiet python3 .github/project/check-test-reachability.py --self-test
python3 .github/project/check-test-reachability.py --repo-root .
step "[3/11] tracked source ownership"
bash .github/project/check-source-ownership.sh
step "[4/11] upstream pin + port ledger"
python3 .github/project/check-upstream-port-ledger.py --repo-root .
step "[4b/11] upstream correspondence (symbol join owner coverage)"
python3 .github/project/check-upstream-correspondence.py
step "[4c/11] clamp correspondence (upstream guards inside owned functions)"
# The symbol join above answers "which owner absorbs this .c" and is blind to
# upstream adding a GUARD inside a function the Zig already has, which is how a
# matrix capacity clamp and a config-descriptor version gate went unported.
# Ratchets the queue of upstream guards with no Zig counterpart.
python3 .github/project/report-clamp-correspondence.py --check
step "[4d/11] macro-family correspondence (one #define, one behaviour)"
# Upstream generates function families from a single #define, so their ports must
# agree with each other. Four of the six stringTo* parsers had drifted to a
# different base and a different overflow answer, which
# neither the twin scan (all six live in one file) nor the parity oracles (decimal
# only) could see. Gated at zero, not ratcheted: the queue really is empty.
quiet python3 .github/project/report-twin-divergence.py --self-test
python3 .github/project/report-twin-divergence.py --check
step "[4e/11] strtoul width contract (every parse site has a decided verdict)"
# `unsigned long` is 64-bit on the Linux/macOS hosts and 32-bit on the firmware and
# on Windows, so upstream's own answer differs by target and the oracles only check
# the host. This does not judge a verdict, it insists one
# exists: a resync that adds a parse site fails until somebody decides its answer.
quiet python3 .github/project/check-strtoul-width-contract.py --self-test
python3 .github/project/check-strtoul-width-contract.py
step "[5/11] curated Zig/C boundaries"
bash .github/project/check-zig-c-boundaries.sh
step "[6/11] idiomatic-Zig ratchet"
bash .github/project/check-idiom-ratchet.sh
step "[6b/11] headless-engine severance (engine->shell)"
python3 .github/project/check-core-shell-severance.py --repo-root .
bash .github/project/test-check-core-shell-severance.sh
step "[6c/11] core platform leak vs upstream"
bash .github/project/check-core-platform-purity.sh
step "[6d/11] compilation carriers are module roots"
bash .github/project/check-module-carriers.sh
python3 .github/project/check-dead-force-imports.py --repo-root .
step "[6h/11] authored ABI surface"
python3 .github/project/check-authored-abi.py --repo-root .
step "[6h2/11] every governance gate is run by something"
# A gate that no workflow runs is checked only when somebody types this command,
# and a gate nothing runs at all checks nothing. This inventory makes the
# difference visible: a gate may be CI-exempt for a stated reason, but never run
# by nothing.
quiet python3 .github/project/check-gate-inventory.py --self-test
python3 .github/project/check-gate-inventory.py --repo-root .
bash .github/project/check-build-paths.sh
step "[6g0/11] imported tree matches its pinned SHA"
# The pin was an unverified claim until this gate existed: the tree had drifted
# to a stale bundled DMCP5 firmware and eleven missing example programs.
python3 .github/project/check-imported-tree-pin.py --repo-root .
bash .github/project/test-import-upstream-pin.sh
step "[6g1/11] destructive steps do not target z47-owned roots"
# `zig build clean` mirrors upstream's `make clean`, so its target list is in
# upstream's vocabulary -- and `rm -rf build` now names z47's build system.
python3 .github/project/check-clean-step-targets.py --repo-root .
step "[6g2/11] harness include paths resolve"
# A quoted #include in a parity oracle reaches the imported tree by relative
# path, so a layout change breaks it at COMPILE time in a lane that neither
# `zig build sim` nor `zig build test` runs. Costs milliseconds; catches all of
# them at once.
python3 .github/project/check-harness-includes.py --repo-root .
step "[6g2b/11] oracle provenance (no hand-written references, extractors fresh)"
# Five oracles were once hand-written C reproducing c43's behaviour, so the
# lane whose purpose is catching a c43 change was the reason nobody saw it. All
# five FILES now compile from c43 source and the frozen list is EMPTY.
#
# It also checks FUNCTIONS, which is where the remaining ones are. A file
# that #includes c43 source can still carry a hand-written oracle_<c43 name> body
# beside it, and such a file was never eligible for the frozen list -- which is how
# 1960 lines survived the first close-out. Ratcheted per file; the endpoint is zero.
# And it re-runs the one GENERATED oracle's extractor (charstring_diff).
quiet python3 .github/project/check-oracle-provenance.py --self-test
python3 .github/project/check-oracle-provenance.py --repo-root .
step "[6g2b2/11] every harness source is compiled by something"
# The lane gate asks whether a declared lane is RUN; the provenance gate asks where
# a reference CAME FROM. Neither asks whether a harness file is connected to
# anything, and four were not -- one of them a finished compile-from-c43 conversion
# sitting beside the 73 hand-written lines its lane was still using.
quiet python3 .github/project/check-harness-sources-compiled.py --self-test
python3 .github/project/check-harness-sources-compiled.py --repo-root .
step "[6g2b3/11] the fixture partition names the properties it partitions"
# A fixture table is an equivalence-class partition, and the full-core one was drawn
# over data TYPE alone: every shape in it was non-negative, while src/core/numeric/
# branches on sign at 265 sites. Deleting arctanReal's negative-infinity sign
# handling left the whole lane agreeing. Type was exhaustive because somebody listed
# the types; sign was empty because nobody listed the properties. This gate is that
# list -- and it fires in both directions, so a new shape cannot arrive without
# somebody saying what it is a representative OF.
quiet python3 .github/project/check-fixture-partition.py --self-test
python3 .github/project/check-fixture-partition.py --repo-root .
# The completeness half. The GAP is deliberately not gated at zero -- fixtures for
# branches nothing runs is this report's failure mode inverted -- but its BOOKKEEPING
# is: an OPEN row another lane demonstrably covers, or a COVERED/BLOCKED row whose
# evidence has moved, is a verdict outliving its reason. FLAG_CARRY sat in OPEN for a
# pass while rotate_bits_parity had been varying it in 38 cases all along.
quiet python3 .github/project/report-fixture-partition-gap.py --self-test
quiet python3 .github/project/report-fixture-partition-gap.py --repo-root . --check
step "[6g2b4/11] no unreachable code in the harness sources"
# A `configure*` fixture left behind when its cases moved to another lane is the
# only record of what that lane covered before the move, and a c43 mirror nothing
# calls drifts unseen. Two ratchets: the dead count, and the files this check
# cannot analyse -- otherwise the cheapest way to pass would be to make a file
# harder to compile.
# This check and 6g2c compile against the generated constantPointers.h and
# softmenuCatalogs.h, and refuse to measure without them; generate them first,
# as the CI jobs do.
zig build constants catalogs --summary none
quiet python3 .github/project/check-harness-dead-code.py --self-test
python3 .github/project/check-harness-dead-code.py --repo-root .
step "[6g2c/11] harness headers do not hand-copy c43 constants"
# The same defect one level down. A frozen oracle is caught by
# 6g2b; a frozen CONSTANT inside a harness c47.h is not, and it fails the same way
# -- c43 renumbers, the copy stays, the lane keeps agreeing with an unported owner.
# Compiles one _Static_assert per hand-declared constant against c43's own headers,
# so enum members and cross-referencing #defines are resolved by the compiler
# rather than guessed at by a regex.
# --require-tools, as CI passes it: without zig or the generated constantPointers.h
# every c43 name comes back undeclared and the downward-only ratchet passes on zero.
quiet python3 .github/project/check-harness-constant-copies.py --self-test --require-tools
python3 .github/project/check-harness-constant-copies.py --repo-root . --require-tools
step "[6g3/11] imported-tree paths not anchored to the repo root"
# Same class as 6g2, other language: a governance script reaching an upstream file
# as `repo_root / "COPYING"`. Found the dead notice-staging path and a dead
# charstring-oracle extractor, neither of which any local `zig build` step runs.
python3 .github/project/check-imported-root-references.py --repo-root .
step "[6g/11] module graph cycles"
python3 .github/project/check-module-graph.py --repo-root .
step "[6i/11] object graph cycles per target"
# The build declares the object set it links; the gate consumes the declaration.
# Scraping it instead would observe the truth in CI and NOTHING on a cached local
# build, since --verbose-link only emits when a link actually runs.
zig build object-manifest
python3 .github/project/check-object-graph.py --repo-root .
bash .github/project/test-check-object-graph.sh
step "[6f/11] item seam vs owner drift"
python3 .github/project/check-item-seam-drift.py --repo-root .
step "[6j/11] softmenu tables vs upstream softmenus.c"
python3 .github/project/audit-softmenu-table-parity.py --repo-root .
step "[6e/11] transliteration contract (hot 1:1 ports intact)"
python3 .github/project/check-transliteration-contract.py --repo-root .
step "[7/11] Phase I C dependency policy"
bash .github/project/check-c-dependency-phase-i-policy.sh .
step "[8/11] workflow script locality and action pins"
bash .github/project/check-ci-no-local-dev-scripts.sh
quiet python3 .github/project/check-action-pins.py --self-test
python3 .github/project/check-action-pins.py --repo-root .
bash .github/project/workflow-imported-root-paths.sh check-workflow
step "[8a/11] docs site nav and llms.txt follow the docs index"
quiet python3 .github/project/check-docs-site.py --self-test
python3 .github/project/check-docs-site.py --repo-root .
step "[9/11] portable integer widths (Windows LLP64 trap)"
bash .github/project/check-portable-int-widths.sh
bash .github/project/check-c-type-alias-widths.sh
python3 .github/project/check-extern-var-widths.py
step "[9a/11] generated font seams match their upstream tables"
python3 .github/project/generate-font-seams.py --repo-root . --check
step "[9b/11] extern declarations match their definitions"
# Owners reach each other through the C ABI, which no compiler checks across
# objects: a declaration claiming void over a bool, or u16 over u32, links and
# runs. ROM calls are judged against the SDK header that names their offset.
quiet python3 .github/project/check-extern-signatures.py --self-test
python3 .github/project/check-extern-signatures.py --repo-root .
step "[9c/11] upstream's t47, as upstream's make t47 builds it at the pin"
# The reference t47_product_parity measures z47's t47 against. The battery and
# the negative control both read it from UPSTREAM_T47.
if [[ -z "${UPSTREAM_T47:-}" ]]; then
  bash .github/project/build-upstream-t47.sh .zig-cache/upstream-t47
  export UPSTREAM_T47="$PWD/.zig-cache/upstream-t47/t47"
fi
step "[10/11] host-parity build/test/oracle battery"
bash .github/project/run-host-parity-battery.sh
step "[10c/11] every softmenu table was actually judged"
# 6j above runs before the battery, and a GENERATED catalog it cannot find is
# skipped while the verdict still reads OK -- how menu_FCNS once held a drift
# nobody saw. The battery has now populated the cache, so demand a verdict per menu.
python3 .github/project/audit-softmenu-table-parity.py --repo-root . --require-generated
step "[10a/11] malformed-input corpora through the real load paths"
# ~1 s each once built, and they are the ONLY adversarial coverage the load paths
# have: every other lane feeds them files the calculator itself just wrote.
zig build pgm_load_fuzz --summary none
zig build state_load_fuzz --summary none

step "[6g2d/11] owners do not change behaviour when they are being tested"
# A build-option conditional inside an owner is fine when it mirrors an upstream
# `#if` -- z47 is a 1:1 port of a C program full of them. It is a defect when it
# exists only because z47 has a harness: the lane then tests a program that does
# not ship. That is how four error codes came to differ between the harness and
# the product build while both sides agreed with each other.
quiet python3 .github/project/check-owner-build-conditionals.py --self-test
python3 .github/project/check-owner-build-conditionals.py --repo-root .

step "[6g2e/11] every varying upstream OPTION_* guard has a Zig consumer"
# Four owners deleted the calls an OPTION_IR_PRINTING block guards, each behind a
# comment asserting the option is never defined. It is. A deleted call compiles,
# links and passes every parity lane, because those owners are the ones no lane
# reaches -- so the only thing that can catch it is asking whether anybody reads
# the option at all.
python3 .github/project/check-option-guard-consumers.py

step "[10e/11] every parity lane the build declares is actually run"
# A CI job that runs `zig build` must provision what that build links. The gate
# inventory cannot see this: it asks whether a workflow names a script, not whether
# the job naming it can run it. Both questions have to be asked.
quiet python3 .github/project/check-ci-build-prerequisites.py --self-test
python3 .github/project/check-ci-build-prerequisites.py --repo-root .
# Long integer arithmetic goes through the width-checked operators. A raw GMP call
# inside a squaring loop does not produce a wrong answer when it skips the
# refusal -- it produces an allocation that ends the session.
quiet python3 .github/project/check-raw-gmp-call-sites.py --self-test
python3 .github/project/check-raw-gmp-call-sites.py --repo-root .
# Enumerates the lanes from `zig build --help` and diffs them against what the
# battery, this gate and the workflows run, because "they are all in there" is a
# claim nobody can check by reading.
python3 .github/project/check-parity-lanes-gated.py --repo-root .

step "[10d/11] the parity lanes still fail when the owner is wrong"
# The negative control for everything step 10 just ran green. Each lane above
# reports "all agree"; this asks whether it CAN report anything else, by breaking
# one behaviour in the Zig owner and requiring the lane to notice.
#
# Deliberately here and NOT in run-host-parity-battery.sh: every mutant costs a
# full rebuild of its lane, which is minutes rather than seconds, and the battery
# is what CI runs on every push. A pre-push gate is the right cadence for a check
# whose answer changes only when a lane's coverage changes.
python3 .github/project/check-oracle-negative-control.py --repo-root .

step "[10b/11] firmware link for every DMCP package variant"
# NOT redundant with `zig build dmcp` / `dmcp5`, and not optional. The OLD_HW
# package-3 layout asserts `_ebss <= 0x10002000` and sits EXACTLY on it, so a few
# bytes of static data anywhere in a firmware-linked owner fails the link -- and
# only in a package variant. When that happened (one @setRuntimeSafety(true) in
# shell/config.zig), every other lane here was green, as were dmcp and dmcp5.
# ~16 s cached, against a gate that already runs the whole testSuite.
zig build dmcp_pkgs_all --summary none

step "[11/11] tracked generated artifacts unchanged"
mapfile -t tracked_artifacts < <(bash .github/project/workflow-imported-root-paths.sh tracked-generated-artifacts)
git diff --exit-code -- "${tracked_artifacts[@]}"

printf '\n\033[1;32mLOCAL GATE PASSED\033[0m — the Linux governance, host-parity and firmware-link lanes.\n'
printf 'Still CI-only: the UBSan lanes (both_asan, test_asan), the memcheck lane (memcheck_suite), the coverage floor, the docs build, the developer docs site build (pages), the dmcp, dmcpr47, dmcp5 and dmcp5r47 links and all packaging, and the Windows (LLP64) and macOS host lanes.\n'
