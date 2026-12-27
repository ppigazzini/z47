#!/usr/bin/env bash
#
# The Linux host-parity build/test/generated-artifact battery: the exact command
# sequence the "Run Linux host build, tests, and generated artifacts" step of
# .github/workflows/upstream-oracle.yml runs. Extracted into a committed script
# so CI and a local pre-push gate execute IDENTICAL steps and cannot drift.
#
# Two of the four host-parity failures in the first all-Zig upstream resync
# (0caee2adc) were "green sim+test:unit locally, red CI": a parity ORACLE that
# stopped COMPILING (math_command_wrappers_parity) and a STALE generated artifact
# (res/testPgms/testPgms.bin). Neither `zig build sim` nor `zig build test:unit`
# runs this battery, so both slipped through the local gate. Run this script (or
# run-local-gate.sh, which wraps it) before pushing a resync.
#
# Usage:
#   bash .github/project/run-host-parity-battery.sh
# Environment:
#   XVFB   command prefix for the lanes that need a display, `zig build test`,
#          `zig build t47_spec`, `zig build t47dm42_spec`,
#          `zig build t47_dsl_parity`,
#          `zig build t47_trace_spec` and `zig build t47_product_parity`
#          (default none).
#          CI and headless Linux set XVFB="xvfb-run --auto-servernum".
#   UPSTREAM_T47
#          upstream's t47, as .github/project/build-upstream-t47.sh builds it
#          at the pin (required).
set -euo pipefail

zig build logical_shortint_parity
zig build rotate_bits_parity
zig build logical_boolean_ops_suite
zig build stack_state_parity
zig build register_metadata_parity
zig build flags_parity
zig build memory_parity
zig build program_serialization_parity
zig build calc_state_parity
# The matrix-editor differential: c43's own ui/matrixEditor.c beside the Zig
# owners in a full core, compared on the editor's state.
zig build matrix_editor_parity
# Save/load golden + round-trip harness. It existed but was wired into no
# battery, so its golden silently rotted out of date; run it here.
zig build saveload_roundtrip
zig build math_command_wrappers_parity
# The full-core math-wrapper differential: c43's own mathematics/*.c compiled
# beside the Zig owners on real decNumber and the real register file. It breaks
# when a rename stops taking, which still LINKS, so nothing else catches it.
zig build math_wrappers_full_core_parity
zig build math_random_parity
# The focused math lanes. Six are differentials: each compiles c43's own ln.c,
# toPolar.c or wp34s.c beside the Zig owner, renamed to oracle_* by a reference
# shim, so the expected value is c43's code. eigen_golden checks hand-verified
# values. They break at LINK time when an owner starts exporting a symbol one of
# their stub files also defines, and nothing else in this battery builds them, so
# a duplicate-symbol regression is invisible unless they run here.
zig build math_ln_complex_oracle
zig build eigen_golden
zig build math_real_rectangular_to_polar_oracle
zig build math_atan2_oracle
zig build math_atan_oracle
zig build math_real_trig_primitives_oracle
zig build math_circular_trig_oracle
# The distribution differential. Its expected values are derived from each
# distribution's closed form, which makes it a specified oracle. It is sensitive
# to the module rooting of src/shell/distributions: an @import there that escapes
# the harness module's path breaks this lane and nothing else.
zig build distribution_spec
# Format-equivalence spec: each (C spec -> Zig fmt) pair in format_spec.zig's
# TABLE must match libc byte for byte over its value range. Nothing ties a
# product call site to the table, so a migrated site is covered only when its
# pair is listed there.
zig build format_spec
# Constant-offset oracle: every abi/constants.zig typed
# accessor's blob offset must match the C constantPointers.h ground truth, so the
# offset-crash class stays caught after each pin advance. constantPointers.h is a
# gitignored generateConstants output, so refresh it into src/generated first.
zig build constants
python3 .github/project/check-constant-offsets.py
# Constant-parity audit: every defines.h/enum value an owner hardcodes (ITM_*,
# ERROR_*, FLAG_*, dt*, ...) must match upstream C. Catches the stale-mirror class
# (TM_CMP was 10021, dtReal34 was 0) the behavioral oracle does not cover.
python3 .github/project/audit-constant-parity.py
# Item-table parity audit: items.zig's hand-mirrored indexOfItems must
# match the C-compiled items.c byte-for-byte. Catches the exact class that crashed
# a pin advance (LAST_ITEM grew, the Zig table went out of bounds) before merge.
python3 .github/project/audit-item-table-parity.py --require-deps
# abi struct-layout oracle: the abi/types.zig numeric mirrors must match the
# translate-c'd upstream decNumber-family layout, so a wrong layout (silent
# corruption) fails here.
zig build abi-layout-parity
zig build keyboard_state_parity
# Four lanes that existed and ran in NO gate -- not here, not in the local gate,
# not in CI. They were found by enumerating the build's own lane list and diffing
# it against this file, which is what check-parity-lanes-gated.py now does on
# every run so the next one cannot hide the same way.
zig build keyboard_entry_spec
zig build charstring_diff
zig build constants_parity
zig build tone_parity
# Zig test roots with their own step. The DMCP key ring buffer needs the
# keyboard_state build options, so test:unit cannot compile it and this is the
# only place its tests run; the other two re-run test:unit roots under their own
# names, so the step stays meaningful if a root leaves that list.
zig build keyboard_ringbuffer_test
zig build state-progmem-test
zig build idiom-test
# Jim Tcl, the T47 DSL's interpreter, built as upstream's meson builds it and
# run through z47's binding under UBSan.
zig build jim_test
# Jim's own test suite, by a jimsh over Jim as the products link it, against
# the failures recorded for this OS.
zig build jim_suite
# Upstream's C DSL on z47's host layer, running the T47 spec scripts. The
# simulator starts GTK even headless, so it takes the display prefix too.
${XVFB:-} zig build t47_spec
# The simulator with the memory of the DM42: a recursion fills it, and the
# calculator computes afterwards.
${XVFB:-} zig build t47dm42_spec
# The Zig owner of upstream's value.c against value.c itself, in one full core.
zig build t47_value_parity
# Upstream's C DSL against z47's Zig DSL, each in a simulator, on the same
# scripts and commands. Both start GTK, so it takes the display prefix.
${XVFB:-} zig build t47_dsl_parity
# t47 against the R47 simulator on the same inputs: the same output less the
# traces -DT47 switches off. Platform-independent, so Linux runs it alone.
${XVFB:-} zig build t47_trace_spec
# z47's t47 against upstream's own, built by upstream's make t47 at the pin.
${XVFB:-} zig build t47_product_parity -Dupstream-t47="${UPSTREAM_T47:?is not set: bash .github/project/build-upstream-t47.sh builds it}"
zig build both
# The headless GUI smoke. simulator_smoke.sh itself tolerates exactly one end:
# the simulator dying of SIGSEGV, the pixman SSE2 composite over-read under Xvfb
# software rendering. Every other failure fails this line.
zig build simulator_smoke
zig build testPgms
${XVFB:-} zig build test
zig build generated
