// SPDX-License-Identifier: GPL-3.0-only
// Zig owner for src/c47/mathematics/comparisonReals.c.
//
// Defines the canonical comparison/tolerance symbols at the C export
// boundary.  This file must only be analyzed in product builds (gated in
// math_command_wrappers.zig on !use_fake_wp34s_harness_surface) because the
// parity fake runtime defines several of these symbols itself.
//
// The realIsAnInteger temporary is 159 digits wide when either 159-digit
// option is compiled in (ALLOW_159) and 75 otherwise.  The same switch sets
// the width the bug screen refuses above and the number it prints, so the
// narrower builds -- every DMCP package, where defines.h #undef's both
// options -- refuse a 76-digit operand instead of computing it.  The
// realCompareAbs copy is sized by its operands instead, and keeps to the frame
// up to that same width.

const std = @import("std");
const abi = @import("abi");
const runtime = @import("../command_wrappers/runtime.zig");
const math_real_predicates = @import("real_predicates.zig");
const math_runtime_helpers = @import("../command_wrappers/helpers.zig");
// Product ABI global (uint8_t in src/c47/c47.c).
extern var fractionDigits: u8;
extern var errorMessage: [*c]u8;

const displayBugScreen = abi.host.showBugScreen; // routed through the host-callback boundary
extern fn realToIntegralValue(
    source: *const runtime.real_t,
    destination: *runtime.real_t,
    mode: runtime.rounding_t,
    real_context: *runtime.realContext_t,
) void;
extern fn decNumberCopy(result: *runtime.real_t, rhs: *const runtime.real_t) *runtime.real_t;
extern fn decNumberCopySign(result: *runtime.real_t, lhs: *const runtime.real_t, rhs: *const runtime.real_t) *runtime.real_t;
extern fn decQuadCompare(
    result: *runtime.real34_t,
    lhs: *const runtime.real34_t,
    rhs: *const runtime.real34_t,
    context: *runtime.realContext_t,
) *runtime.real34_t;
extern fn decQuadCopyAbs(result: *runtime.real34_t, source: *const runtime.real34_t) *runtime.real34_t;
extern fn decQuadZero(result: *runtime.real34_t) *runtime.real34_t;

// 159-digit decNumber storage (REAL_T_PTR(name, 159), 116 bytes); layout +
// ptr/constPtr accessors centralized in abi (size asserted there).
const Real159 = abi.Real159;

// decNumber packs DECDPUN decimal digits into each decNumberUnit.
const DECDPUN: i32 = 3;

// ALLOW_159 (comparisonReals.c).
const allow_159 = runtime.option_cubic_159 or runtime.option_eigen_159;
const max_compare_digits: i32 = if (allow_159) 159 else 75;

/// The `REAL_T_PTR(name, k)` scratch of realIsAnInteger, k digits wide, which
/// also holds a realCompareAbs copy of up to k digits.
const CompareScratch = extern struct {
    storage: if (allow_159) Real159 else runtime.real_t,

    fn ptr(self: *CompareScratch) *runtime.real_t {
        return if (allow_159) self.storage.ptr() else &self.storage;
    }
    fn constPtr(self: *const CompareScratch) *const runtime.real_t {
        return if (allow_159) self.storage.constPtr() else &self.storage;
    }
};

fn maxI32(lhs: i32, rhs: i32) i32 {
    return if (lhs > rhs) lhs else rhs;
}

fn minI32(lhs: i32, rhs: i32) i32 {
    return if (lhs < rhs) lhs else rhs;
}

fn bugScreen(comptime message: [:0]const u8) void {
    const destination = errorMessage[0 .. message.len + 1];
    @memcpy(destination, message[0 .. message.len + 1]);
    displayBugScreen(errorMessage);
}

fn realCompare(
    operand1: *const runtime.real_t,
    operand2: *const runtime.real_t,
    res: *runtime.real_t,
    real_context: *runtime.realContext_t,
) void {
    _ = runtime.decNumberCompare(res, operand1, operand2, real_context);
}

const realIsPositive = math_real_predicates.realIsPositive;

fn real34Compare(
    operand1: *const runtime.real34_t,
    operand2: *const runtime.real34_t,
    res: *runtime.real34_t,
) void {
    _ = decQuadCompare(res, operand1, operand2, &runtime.ctxtReal34);
}

fn real34CopyAbs(source: *const runtime.real34_t, destination: *runtime.real34_t) void {
    _ = decQuadCopyAbs(destination, source);
}

fn real34IsPositive(value: *const runtime.real34_t) bool {
    return (value.bytes[15] & 0x80) == 0x00;
}

pub export fn irfractionTolerence(ii: i32, tol: *runtime.real_t) callconv(.c) void {
    math_runtime_helpers.int32ToReal(ii, tol);
    const digits: i32 = fractionDigits;
    tol.exponent -= if (digits == 0 or digits >= 34) 34 else digits;
}

pub export fn fractionTolerence(tol: *runtime.real_t) callconv(.c) void {
    irfractionTolerence(2, tol);
}

// Helper to make the exponent -999999 when the input is 0.
// This is used where the exponent is used to determine convergence close to
// 0, hence 0 is seen as a tiny power of ten.
pub export fn realGetExponentComp(val: *const runtime.real_t) callconv(.c) i32 {
    if (runtime.realIsZero(val)) {
        return -999999;
    }
    return val.digits + val.exponent - 1;
}

/// Compares one finite Real34 register with one long-integer register exactly:
/// the Real34 as a scaled long integer against the integer scaled to the same
/// power of ten. comparison is negative, zero or positive when first is less
/// than, equal to or greater than second. True for a supported finite pair.
pub export fn compareFiniteReal34LongIntegerRegisters(first: runtime.calcRegister_t, second: runtime.calcRegister_t, comparison: *i32) callconv(.c) bool {
    const first_type = runtime.getRegisterDataType(first);
    const second_type = runtime.getRegisterDataType(second);
    var real_register: runtime.calcRegister_t = undefined;
    var integer_register: runtime.calcRegister_t = undefined;
    var exponent: i32 = undefined;
    var coefficient: runtime.mpz_struct = undefined;
    var integer: runtime.mpz_struct = undefined;
    var scale: runtime.mpz_struct = undefined;

    if (first_type == runtime.dtReal34 and second_type == runtime.dtLongInteger) {
        real_register = first;
        integer_register = second;
    } else if (first_type == runtime.dtLongInteger and second_type == runtime.dtReal34) {
        real_register = second;
        integer_register = first;
    } else {
        return false;
    }

    if (runtime.real34IsSpecial(runtime.registerReal34Ptr(real_register))) {
        return false;
    }

    _ = runtime.convertReal34ToScaledLongInteger(runtime.registerReal34Ptr(real_register), &coefficient, &exponent);
    runtime.convertLongIntegerRegisterToLongInteger(integer_register, &integer);
    runtime.__gmpz_init(&scale);
    defer runtime.__gmpz_clear(&coefficient);
    defer runtime.__gmpz_clear(&integer);
    defer runtime.__gmpz_clear(&scale);

    if (exponent > 0) {
        runtime.__gmpz_ui_pow_ui(&scale, 10, @intCast(exponent));
        runtime.__gmpz_mul(&coefficient, &coefficient, &scale);
    } else if (exponent < 0) {
        runtime.__gmpz_ui_pow_ui(&scale, 10, @intCast(-exponent));
        runtime.__gmpz_mul(&integer, &integer, &scale);
    }

    const value: i32 = runtime.__gmpz_cmp(&coefficient, &integer);
    const sign: i32 = if (value < 0) -1 else if (value > 0) 1 else 0;
    comparison.* = if (first_type == runtime.dtReal34) sign else -sign;
    return true;
}

pub export fn real34CompareAbsGreaterThan(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var num1: runtime.real34_t = undefined;
    var num2: runtime.real34_t = undefined;

    real34CopyAbs(number1, &num1);
    real34CopyAbs(number2, &num2);
    real34Compare(&num1, &num2, &num2);
    return !runtime.real34IsNaN(&num2) and real34IsPositive(&num2) and !runtime.real34IsZero(&num2);
}

pub export fn real34CompareAbsLessThan(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var num1: runtime.real34_t = undefined;
    var num2: runtime.real34_t = undefined;

    real34CopyAbs(number1, &num1);
    real34CopyAbs(number2, &num2);
    real34Compare(&num1, &num2, &num2);
    return !runtime.real34IsNaN(&num2) and runtime.real34IsNegative(&num2) and !runtime.real34IsZero(&num2);
}

pub export fn real34CompareEqual(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;

    real34Compare(number1, number2, &compare);
    return runtime.real34IsZero(&compare);
}

pub export fn real34CompareAbsEqual(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;
    var num1: runtime.real34_t = undefined;
    var num2: runtime.real34_t = undefined;

    real34CopyAbs(number1, &num1);
    real34CopyAbs(number2, &num2);

    real34Compare(&num1, &num2, &compare);
    return runtime.real34IsZero(&compare);
}

pub export fn real34CompareGreaterEqual(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;

    real34Compare(number1, number2, &compare);
    return !runtime.real34IsNaN(&compare) and (real34IsPositive(&compare) or runtime.real34IsZero(&compare));
}

pub export fn real34CompareGreaterThan(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;

    real34Compare(number1, number2, &compare);
    return !runtime.real34IsNaN(&compare) and real34IsPositive(&compare) and !runtime.real34IsZero(&compare);
}

pub export fn real34CompareLessEqual(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;

    real34Compare(number1, number2, &compare);
    return !runtime.real34IsNaN(&compare) and (runtime.real34IsNegative(&compare) or runtime.real34IsZero(&compare));
}

pub export fn real34CompareLessThan(number1: *const runtime.real34_t, number2: *const runtime.real34_t) callconv(.c) bool {
    var compare: runtime.real34_t = undefined;

    real34Compare(number1, number2, &compare);
    return !runtime.real34IsNaN(&compare) and runtime.real34IsNegative(&compare) and !runtime.real34IsZero(&compare);
}

// Returns -1, 0 or 1 as |number1| is less than, equal to or greater than |number2|, and 2 when an operand is NaN, without writing an operand. With opposite
// signs the operand of fewer digits is copied and given the sign of the other. With a common sign the operands compare in place, reversed when negative.
// The comparison result is written over the copy buffer, which decNumber permits for an operand. The buffer is sized at run time to the operand of fewer
// digits, and to no less than the context digits, as a NaN result takes the NaN operand's payload up to that many digits. A width the frame scratch
// holds stays on the frame and a wider one comes from the heap; when the heap has no room the RAM-full error is reported and the operands are unordered.
fn realCompareAbs(number1: *const runtime.real_t, number2: *const runtime.real_t) i32 {
    var context: runtime.realContext_t = runtime.ctxtReal39;
    const k: i32 = maxI32(context.digits, minI32(number1.digits, number2.digits));
    var frame_copy: CompareScratch = undefined;
    const heap_copy: ?*runtime.real_t = if (k > max_compare_digits) runtime.mallocRealDigits(@intCast(k)) else null;
    defer runtime.freeReal(heap_copy);
    const copy: *runtime.real_t = if (k <= max_compare_digits) frame_copy.ptr() else heap_copy orelse {
        runtime.displayCalcErrorMessage(runtime.ERROR_RAM_FULL, runtime.ERR_REGISTER_LINE);
        return 2;
    };
    var operand1: *const runtime.real_t = number1;
    var operand2: *const runtime.real_t = number2;
    if (runtime.realIsNegative(number1) != runtime.realIsNegative(number2)) {
        if (number1.digits <= number2.digits) {
            _ = decNumberCopy(copy, number1);
            _ = decNumberCopySign(copy, copy, number2);
            operand1 = copy;
        } else {
            _ = decNumberCopy(copy, number2);
            _ = decNumberCopySign(copy, copy, number1);
            operand2 = copy;
        }
    }
    if (runtime.realIsNegative(operand1)) {
        realCompare(operand2, operand1, copy, &context);
    } else {
        realCompare(operand1, operand2, copy, &context);
    }
    if (runtime.realIsNaN(copy)) {
        return 2;
    }
    if (runtime.realIsZero(copy)) {
        return 0;
    }
    return if (runtime.realIsNegative(copy)) -1 else 1;
}

pub export fn realCompareAbsGreaterThan(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    return realCompareAbs(number1, number2) == 1;
}

pub export fn realCompareAbsLessThan(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    return realCompareAbs(number1, number2) == -1;
}

/// Tests |err| < 10^tolExponent |scale| without rounding, by moving the exponent
/// of err: err no longer holds the error afterwards. scale is const_1 for an
/// absolute test.
pub export fn errorBelowTolerance(err: *runtime.real_t, scale: *const runtime.real_t, tolExponent: i32) callconv(.c) bool {
    err.exponent -= tolExponent;
    return realCompareAbsLessThan(err, scale);
}

/// Tests |err| <= 10^tolExponent |scale| the way errorBelowTolerance tests <.
pub export fn errorAtOrBelowTolerance(err: *runtime.real_t, scale: *const runtime.real_t, tolExponent: i32) callconv(.c) bool {
    err.exponent -= tolExponent;
    return !realCompareAbsGreaterThan(err, scale);
}

pub export fn realCompareEqual(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    var compare: runtime.real_t = undefined;
    var context: runtime.realContext_t = runtime.ctxtReal39;

    realCompare(number1, number2, &compare, &context);
    return runtime.realIsZero(&compare);
}

// True when both real_t are identical: equal digits, exponent and bits, then equal units up to the digit count. A 39-digit
// value tests 26 of its 36 bytes instead of 60. Faster than realCompareEqual, which subtracts. -0 and +0 differ, and 1 and
// 1.0 return false: this is a byte compare, not a numeric one.
pub export fn realCompareIdentical(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    if (number1.digits != number2.digits or number1.exponent != number2.exponent or number1.bits != number2.bits) {
        return false;
    }
    if (math_real_predicates.realIsSpecial(number1)) {
        return true;
    }
    const units: usize = @intCast(@divTrunc(number1.digits + DECDPUN - 1, DECDPUN));
    for (number1.lsu[0..units], number2.lsu[0..units]) |a, b| {
        if (a != b) {
            return false;
        }
    }
    return true;
}

pub export fn realCompareAbsEqual(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    return realCompareAbs(number1, number2) == 0;
}

pub export fn realCompareGreaterEqual(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    var compare: runtime.real_t = undefined;
    var context: runtime.realContext_t = runtime.ctxtReal39;

    realCompare(number1, number2, &compare, &context);
    return !runtime.realIsNaN(&compare) and (realIsPositive(&compare) or runtime.realIsZero(&compare));
}

pub export fn realCompareGreaterThan(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    var compare: runtime.real_t = undefined;
    var context: runtime.realContext_t = runtime.ctxtReal39;

    realCompare(number1, number2, &compare, &context);
    return !runtime.realIsNaN(&compare) and realIsPositive(&compare) and !runtime.realIsZero(&compare);
}

pub export fn realCompareLessEqual(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    var compare: runtime.real_t = undefined;
    var context: runtime.realContext_t = runtime.ctxtReal39;

    realCompare(number1, number2, &compare, &context);
    return !runtime.realIsNaN(&compare) and (runtime.realIsNegative(&compare) or runtime.realIsZero(&compare));
}

pub export fn realCompareLessThan(number1: *const runtime.real_t, number2: *const runtime.real_t) callconv(.c) bool {
    var compare: runtime.real_t = undefined;
    var context: runtime.realContext_t = runtime.ctxtReal39;

    realCompare(number1, number2, &compare, &context);
    return !runtime.realIsNaN(&compare) and runtime.realIsNegative(&compare) and !runtime.realIsZero(&compare);
}

pub export fn real34IsAnInteger(x: *const runtime.real34_t) callconv(.c) bool {
    var y: runtime.real34_t = undefined;
    var zero34: runtime.real34_t = undefined;

    if (runtime.real34IsNaN(x) or runtime.real34IsInfinite(x)) {
        return false;
    }

    runtime.real34ToIntegralValue(x, &y, runtime.DEC_ROUND_DOWN);
    runtime.real34Subtract(x, &y, &y);

    // Upstream compares against const34_0; an explicitly zeroed decQuad is
    // numerically identical for this value comparison.
    _ = decQuadZero(&zero34);
    return real34CompareEqual(&y, &zero34);
}

pub export fn realIsAnInteger(x: *const runtime.real_t) callconv(.c) bool {
    var c: runtime.realContext_t = runtime.ctxtReal75;
    var y: CompareScratch = undefined;

    c.digits = maxI32(75, x.digits);
    if (c.digits > max_compare_digits) {
        bugScreen(std.fmt.comptimePrint("Exceed {d} digits :realIsAnInteger", .{max_compare_digits}));
    }
    if (runtime.realIsNaN(x)) {
        return false;
    }

    if (runtime.realIsInfinite(x)) {
        return true;
    }

    realToIntegralValue(x, y.ptr(), runtime.DEC_ROUND_DOWN, &c);
    _ = runtime.decNumberSubtract(y.ptr(), x, y.constPtr(), &c);

    return realCompareEqual(y.constPtr(), math_runtime_helpers.z47_math_wrappers_const_0());
}
