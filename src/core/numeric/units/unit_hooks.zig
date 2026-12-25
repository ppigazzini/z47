// SPDX-License-Identifier: GPL-3.0-only
//
// unitAlgebra.h as the math owners read it: the algebra's entry points under
// OPTION_UNIT_ALGEBRA, and without it the header's macros, which answer that no
// operand has a unit. The engine is not in such a build.

const abi = @import("abi");
const runtime = @import("../command_wrappers/runtime.zig");
const algebra = if (runtime.option_unit_algebra) @import("unit_algebra.zig") else struct {};

const calcRegister_t = runtime.calcRegister_t;
const real_t = runtime.real_t;
const units = abi.units;
/// badTypeError of registerValueConversions.c, for the arms only a unit operand takes.
pub extern fn badTypeError(reg: calcRegister_t) void;
const option_unit_algebra = runtime.option_unit_algebra;

/// UNIT_DYADIC: Y op X with a unit operand is done, or refused; the caller returns.
/// `op` is one of UNIT_DYA_*; the sum passes its string arms.
pub fn dispatchDyadic(op: u8, string_sums: ?*const units.StringSums) bool {
    return if (comptime option_unit_algebra) algebra.unitDispatchDyadic(op, string_sums) else false;
}

/// unitDyadicCoreFor for a caller that knows its operation: Y op X with a unit
/// operand is done into X in Y's units, without stack bookkeeping; the caller skips
/// its cell.
pub fn dyadicCore(op: u8, string_sums: ?*const units.StringSums) bool {
    return if (comptime option_unit_algebra) algebra.unitDyadicCore(op, false, string_sums) else false;
}

/// The engine's text of a unit value; only the engine asks for it.
pub const valueToDisplayString = algebra.unitValueToDisplayString;

/// UNIT_BLOCKS_XY: a unit value in X or Y is a type error here; the caller returns.
pub fn blocksXY() bool {
    return if (comptime option_unit_algebra) algebra.unitBlocksAndUndoes(runtime.REGISTER_X, runtime.REGISTER_Y) else false;
}

/// UNIT_BLOCKS_X: a unit value in X is a type error here; the caller returns.
pub fn blocksX() bool {
    return if (comptime option_unit_algebra) algebra.unitBlocksAndUndoes(runtime.REGISTER_X, runtime.REGISTER_X) else false;
}

pub fn dispatchPower() bool {
    return if (comptime option_unit_algebra) algebra.unitDispatchPower() else false;
}

pub fn dispatchSqrt() bool {
    return if (comptime option_unit_algebra) algebra.unitDispatchSqrt() else false;
}

/// unitMonadicPowerOp: `op` ran on the number of a unit value in X and every exponent
/// of its unit scaled by num/den; the caller returns.
pub fn monadicPowerOp(num: i32, den: i32, op: *const fn () callconv(.c) void) bool {
    return if (comptime option_unit_algebra) algebra.unitMonadicPowerOp(num, den, op) else false;
}

/// unitMonadicValueOp: as monadicPowerOp with the unit expression kept.
pub fn monadicValueOp(op: *const fn () callconv(.c) void) bool {
    return monadicPowerOp(1, 1, op);
}

/// unitStripToReal: the unit expression of a register, its number left as a plain
/// real; null when it has none. rewrap gives it back.
pub fn stripToReal(reg: calcRegister_t) ?units.UnitBlob {
    return if (comptime option_unit_algebra) algebra.unitStripToReal(reg) else null;
}

/// The `if(hadUnit) unitRewrap(...)` that ends a stripToReal; a null `saved` is a
/// register that had no unit.
pub fn rewrap(reg: calcRegister_t, saved: ?units.UnitBlob) void {
    if (comptime option_unit_algebra) {
        if (saved) |blob| algebra.unitRewrap(reg, &blob);
    }
}

/// Whether fnXthRoot goes on, and the unit its result takes.
pub const RootPeel = if (option_unit_algebra) algebra.RootPeel else union(enum) { none };

/// unitPeelXthRoot: Y's unit set aside for the root of its plain number.
pub fn peelXthRoot() RootPeel {
    return if (comptime option_unit_algebra) algebra.unitPeelXthRoot() else .none;
}

/// The unit a peeled root or its restored operand takes back.
pub fn rewrapPeeled(root: *const RootPeel) void {
    if (comptime option_unit_algebra) {
        switch (root.*) {
            // The root is in X; after an error Y takes its unit back, because a
            // program runs no undo. LASTx is the root order, a plain number.
            .peeled => |*peeled| algebra.unitRewrapPeeled(if (runtime.lastErrorCode == runtime.ERROR_NONE) runtime.REGISTER_X else runtime.REGISTER_Y, peeled),
            .none, .refused => {},
        }
    }
}

/// unitCompareSI: one of UNIT_CMP_*.
pub fn compareSI(r1: calcRegister_t, r2: calcRegister_t, v1: *real_t, v2: *real_t) u8 {
    return if (comptime option_unit_algebra) algebra.unitCompareSI(r1, r2, v1, v2) else units.UNIT_CMP_NONE;
}

/// unitCompareOrder: one of UNIT_CMP_*.
pub fn compareOrder(r1: calcRegister_t, r2: calcRegister_t, v1: *real_t, v2: *real_t) u8 {
    return if (comptime option_unit_algebra) algebra.unitCompareOrder(r1, r2, v1, v2) else units.UNIT_CMP_NONE;
}
