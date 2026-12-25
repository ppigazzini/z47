// SPDX-License-Identifier: GPL-3.0-only
// Zig port of src/c47/mathematics/idiv.c, idivr.c, dblMultiplication.c,
// dblDivision.c, round.c and decomp.c: the dispatch tables and cells, and the
// IDIV, IDIVR, DBL and ROUND commands.

const std = @import("std");
const abi = @import("abi");
const build_options = @import("math_command_wrappers_build_options");
const runtime = @import("../command_wrappers/runtime.zig");
const unit_hooks = @import("../units/unit_hooks.zig");
const math_real_predicates = @import("../compare/real_predicates.zig");
const support = @import("dispatch_cells_runtime.zig");

const dm42_pkg_xip = build_options.dm42_pkg_xip;
const table_section: ?[]const u8 = if (dm42_pkg_xip) ".qspi_data" else null;

const CellFn = *const fn () callconv(.c) void;

const REGISTER_X = runtime.REGISTER_X;
const REGISTER_Y = runtime.REGISTER_Y;
const REGISTER_Z = runtime.REGISTER_Z;
const REGISTER_T = runtime.REGISTER_T;
const ERR_REGISTER_LINE = runtime.ERR_REGISTER_LINE;
const no_register = @as(runtime.calcRegister_t, -1);

// Every format below is bounded well under the buffer, so the unreachable
// overflow arm yields the empty string rather than the buffer's uninitialised
// bytes.
fn bufPrintZ(buffer: []u8, comptime format: []const u8, args: anytype) [:0]const u8 {
    const slice = std.mem.print(buffer[0 .. buffer.len - 1], format, args) catch buffer[0..0];
    buffer[slice.len] = 0;
    return buffer[0..slice.len :0];
}

fn domainError(comptime function_name: [:0]const u8, comptime message: [:0]const u8) void {
    runtime.displayCalcErrorMessage(support.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
    runtime.moreInfoOnError(function_name, message, null, null);
}

const longIntegerIsZero = math_real_predicates.longIntegerIsZero;

// The conversion that reads an operand into a long integer, so that one body
// serves the long and short integer pairs in both orders.
const registerToLongInteger_t = *const fn (regist: runtime.calcRegister_t, lg_int: *runtime.mpz_struct) callconv(.c) void;

fn longIntegerSetPositiveSign(value: *runtime.mpz_struct) void {
    value._mp_size = @intCast(@abs(value._mp_size));
}

fn longIntegerSetNegativeSign(value: *runtime.mpz_struct) void {
    value._mp_size = -@as(c_int, @intCast(@abs(value._mp_size)));
}

// longIntegerSetZero (longIntegerType.h): mpz_clear + mpz_init.
fn longIntegerSetZero(value: *runtime.mpz_struct) void {
    runtime.__gmpz_clear(value);
    runtime.__gmpz_init(value);
}

// longInteger2Pow (longIntegerType.h): result must be zero beforehand.
fn longInteger2Pow(exponent: c_ulong, result: *runtime.mpz_struct) void {
    support.__gmpz_setbit(result, exponent);
}

// ===== idiv.c =====

// regX = column, regY = row; layout copied verbatim from idiv.c.
const idiv_table: [10][10]CellFn = .{
    // regX |    regY ==>  1             2             3          4          5          6          7          8          9             10
    //      V              Long integer  Real34        Complex34  Time       Date       String     Real34 mat Cxma       Short integer Config data
    .{ &idivLonILonI, &idivRealLonI, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivShoILonI, &idivError }, //  1 Long integer
    .{ &idivLonIReal, &idivRealReal, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivShoIReal, &idivError }, //  2 Real34
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  3 Complex34
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  4 Time
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  5 Date
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  6 String
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  7 Real34 mat
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, //  8 Complex34 mat
    .{ &idivLonIShoI, &idivRealShoI, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivShoIShoI, &idivError }, //  9 Short integer
    .{ &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError, &idivError }, // 10 Config data
};

comptime {
    @export(&idiv_table, .{ .name = "idiv", .section = table_section });
}

pub export fn idivError() linksection(runtime.code_section) callconv(.c) void {
    var message1_buffer: [192]u8 = undefined;
    var message2_buffer: [192]u8 = undefined;
    const y_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_Y, true, false));
    const x_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_X, true, false));
    const message1 = bufPrintZ(&message1_buffer, "cannot IDIV {s}", .{y_type_name});
    const message2 = bufPrintZ(&message2_buffer, "by {s}", .{x_type_name});

    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    runtime.moreInfoOnError("In function fnIDiv:", message1, message2, null);
}

pub export fn fnIDiv(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    if (unit_hooks.blocksXY()) return;
    idiv_table[runtime.getRegisterDataType(REGISTER_X)][runtime.getRegisterDataType(REGISTER_Y)]();

    runtime.adjustResult(REGISTER_X, true, false, REGISTER_X, REGISTER_Y, no_register);
}

/// Computes exact integer division for finite integer and Real34 registers.
/// `return_remainder` asks for the Real34 remainder in Y as well. Answers true
/// when both registers are finite supported values, false when a special
/// Real34 needs the decimal path.
pub export fn integerDivideFiniteRegisters(return_remainder: bool) linksection(runtime.code_section) callconv(.c) bool {
    var exponent_y: i32 = 0;
    var exponent_x: i32 = 0;
    var remainder_exponent: i32 = 0;
    var y: runtime.longInteger_t = undefined;
    var x: runtime.longInteger_t = undefined;
    var quotient: runtime.longInteger_t = undefined;
    var remainder: runtime.longInteger_t = undefined;

    if (!runtime.convertRegisterToScaledLongInteger(REGISTER_Y, &y[0], &exponent_y)) {
        return false;
    }
    if (!runtime.convertRegisterToScaledLongInteger(REGISTER_X, &x[0], &exponent_x)) {
        runtime.__gmpz_clear(&y[0]);
        return false;
    }

    runtime.__gmpz_init(&quotient[0]);
    runtime.__gmpz_init(&remainder[0]);
    runtime.longIntegerScaledDivide(&y[0], exponent_y, &x[0], exponent_x, &quotient[0], &remainder[0], &remainder_exponent);
    runtime.convertLongIntegerToLongIntegerRegister(&quotient[0], REGISTER_X);

    if (return_remainder) {
        _ = runtime.reallocateRegister(REGISTER_Y, runtime.dtReal34, 0, @intCast(runtime.amNone));
        runtime.convertScaledLongIntegerToReal34(&remainder[0], remainder_exponent, runtime.registerReal34Ptr(REGISTER_Y));
    }

    runtime.__gmpz_clear(&remainder[0]);
    runtime.__gmpz_clear(&quotient[0]);
    runtime.__gmpz_clear(&x[0]);
    runtime.__gmpz_clear(&y[0]);
    return true;
}

// The three integer IDIV routines differ only in the conversion that reads each operand.
fn idivIntInt(cvt_x: registerToLongInteger_t, cvt_y: registerToLongInteger_t) void {
    var x: runtime.longInteger_t = undefined;

    cvt_x(REGISTER_X, &x[0]);

    if (longIntegerIsZero(&x[0])) {
        domainError("In function idivIntInt:", "cannot IDIV an integer by 0");
    } else {
        var y: runtime.longInteger_t = undefined;

        cvt_y(REGISTER_Y, &y[0]);
        support.__gmpz_tdiv_q(&x[0], &y[0], &x[0]);
        runtime.convertLongIntegerToLongIntegerRegister(&x[0], REGISTER_X);

        runtime.__gmpz_clear(&y[0]);
    }

    runtime.__gmpz_clear(&x[0]);
}

pub export fn idivLonILonI() linksection(runtime.code_section) callconv(.c) void {
    idivIntInt(&runtime.convertLongIntegerRegisterToLongInteger, &runtime.convertLongIntegerRegisterToLongInteger);
}

pub export fn idivLonIShoI() linksection(runtime.code_section) callconv(.c) void {
    idivIntInt(&runtime.convertShortIntegerRegisterToLongInteger, &runtime.convertLongIntegerRegisterToLongInteger);
}

pub export fn idivShoILonI() linksection(runtime.code_section) callconv(.c) void {
    idivIntInt(&runtime.convertLongIntegerRegisterToLongInteger, &runtime.convertShortIntegerRegisterToLongInteger);
}

pub export fn idivLonIReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivLonIReal:", "cannot IDIV a long integer by 0");
        return;
    }

    if (integerDivideFiniteRegisters(false)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &x, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&x, REGISTER_X, runtime.DEC_ROUND_DOWN);
}

pub export fn idivRealLonI() linksection(runtime.code_section) callconv(.c) void {
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    if (runtime.realIsZero(&x)) {
        domainError("In function idivRealLonI:", "cannot IDIV a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(false)) {
        return;
    }

    var y: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.realDivide(&y, &x, &x, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&x, REGISTER_X, runtime.DEC_ROUND_DOWN);
}

pub export fn idivShoIShoI() linksection(runtime.code_section) callconv(.c) void {
    var sign: i16 = 0;
    var value: u64 = 0;

    runtime.convertShortIntegerRegisterToUInt64(REGISTER_X, &sign, &value);
    if (value == 0) {
        domainError("In function idivShoIShoI:", "cannot IDIV a short integer by 0");
    } else {
        const x_data = runtime.registerShortIntegerPtr(REGISTER_X);
        const y_data = runtime.registerShortIntegerPtr(REGISTER_Y);
        x_data.* = runtime.WP34S_intDivide(y_data.*, x_data.*);
        runtime.setRegisterTag(REGISTER_X, runtime.getRegisterShortIntegerBase(REGISTER_Y));
    }
}

pub export fn idivShoIReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivShoIReal:", "cannot IDIV a short integer by 0");
        return;
    }

    if (integerDivideFiniteRegisters(false)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertShortIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &x, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&x, REGISTER_X, runtime.DEC_ROUND_DOWN);
}

pub export fn idivRealShoI() linksection(runtime.code_section) callconv(.c) void {
    var x: runtime.real_t = undefined;

    runtime.convertShortIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    if (runtime.realIsZero(&x)) {
        domainError("In function idivRealShoI:", "cannot IDIV a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(false)) {
        return;
    }

    var y: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.realDivide(&y, &x, &x, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&x, REGISTER_X, runtime.DEC_ROUND_DOWN);
}

pub export fn idivRealReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivRealReal:", "cannot IDIV a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(false)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &x, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&x, REGISTER_X, runtime.DEC_ROUND_DOWN);
}

// ===== idivr.c =====

// regX = column, regY = row; layout copied verbatim from idivr.c.
const idivr_table: [10][10]CellFn = .{
    // regX |    regY ==>  1              2              3           4           5           6           7           8           9              10
    //      V              Long integer   Real34         Complex34   Time        Date        String      Real34 mat  Cxma        Short integer  Config data
    .{ &idivrLonILonI, &idivrRealLonI, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrShoILonI, &idivrError }, //  1 Long integer
    .{ &idivrLonIReal, &idivrRealReal, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrShoIReal, &idivrError }, //  2 Real34
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  3 Complex34
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  4 Time
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  5 Date
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  6 String
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  7 Real34 mat
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, //  8 Complex34 mat
    .{ &idivrLonIShoI, &idivrRealShoI, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrShoIShoI, &idivrError }, //  9 Short integer
    .{ &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError, &idivrError }, // 10 Config data
};

comptime {
    @export(&idivr_table, .{ .name = "idivr", .section = table_section });
}

pub export fn idivrError() linksection(runtime.code_section) callconv(.c) void {
    var message1_buffer: [192]u8 = undefined;
    var message2_buffer: [192]u8 = undefined;
    const y_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_Y, true, false));
    const x_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_X, true, false));
    const message1 = bufPrintZ(&message1_buffer, "cannot IDIVR {s}", .{y_type_name});
    const message2 = bufPrintZ(&message2_buffer, "by {s}", .{x_type_name});

    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    runtime.moreInfoOnError("In function fnIDivR:", message1, message2, null);
}

pub export fn fnIDivR(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    if (unit_hooks.blocksXY()) return;
    idivr_table[runtime.getRegisterDataType(REGISTER_X)][runtime.getRegisterDataType(REGISTER_Y)]();

    runtime.adjustResult(REGISTER_X, false, false, REGISTER_X, REGISTER_Y, no_register);
    runtime.adjustResult(REGISTER_Y, false, false, REGISTER_X, REGISTER_Y, no_register);
}

// The four integer IDIVR routines differ in the conversion that reads each
// operand and in how the two answers go back. The remainder takes Y's type, and
// the quotient is a short integer only when both operands are.
fn idivrIntInt(cvt_x: registerToLongInteger_t, cvt_y: registerToLongInteger_t, quotient_in_base_y: bool, remainder_in_base_y: bool) void {
    var x: runtime.longInteger_t = undefined;

    cvt_x(REGISTER_X, &x[0]);

    if (longIntegerIsZero(&x[0])) {
        domainError("In function idivrIntInt:", "cannot IDIVR an integer by 0");
    } else {
        var y: runtime.longInteger_t = undefined;
        var quotient: runtime.longInteger_t = undefined;
        var remainder: runtime.longInteger_t = undefined;
        var base_y: u32 = 0;

        if (quotient_in_base_y or remainder_in_base_y) {
            base_y = runtime.getRegisterShortIntegerBase(REGISTER_Y);
        }
        cvt_y(REGISTER_Y, &y[0]);

        runtime.__gmpz_init(&quotient[0]);
        runtime.__gmpz_init(&remainder[0]);
        runtime.__gmpz_tdiv_qr(&quotient[0], &remainder[0], &y[0], &x[0]);

        if (quotient_in_base_y) {
            runtime.convertLongIntegerToShortIntegerRegister(&quotient[0], base_y, REGISTER_X);
        } else {
            runtime.convertLongIntegerToLongIntegerRegister(&quotient[0], REGISTER_X);
        }
        if (remainder_in_base_y) {
            runtime.convertLongIntegerToShortIntegerRegister(&remainder[0], base_y, REGISTER_Y);
        } else {
            runtime.convertLongIntegerToLongIntegerRegister(&remainder[0], REGISTER_Y);
        }

        runtime.__gmpz_clear(&y[0]);
        runtime.__gmpz_clear(&quotient[0]);
        runtime.__gmpz_clear(&remainder[0]);
    }

    runtime.__gmpz_clear(&x[0]);
}

pub export fn idivrLonILonI() linksection(runtime.code_section) callconv(.c) void {
    idivrIntInt(&runtime.convertLongIntegerRegisterToLongInteger, &runtime.convertLongIntegerRegisterToLongInteger, false, false);
}

pub export fn idivrLonIShoI() linksection(runtime.code_section) callconv(.c) void {
    idivrIntInt(&runtime.convertShortIntegerRegisterToLongInteger, &runtime.convertLongIntegerRegisterToLongInteger, false, false);
}

pub export fn idivrShoILonI() linksection(runtime.code_section) callconv(.c) void {
    idivrIntInt(&runtime.convertLongIntegerRegisterToLongInteger, &runtime.convertShortIntegerRegisterToLongInteger, false, true);
}

pub export fn idivrLonIReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivrLonIReal:", "cannot IDIVR a long integer by 0");
        return;
    }

    if (integerDivideFiniteRegisters(true)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;
    var q: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &q, &runtime.ctxtReal39);
    runtime.realToIntegralValue(&q, &q, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&q, REGISTER_X, runtime.DEC_ROUND_DOWN);

    runtime.WP34S_Mod(&y, &x, &y, &runtime.ctxtReal39);
    runtime.convertRealToResultRegister(&y, REGISTER_Y, runtime.amNone);
}

pub export fn idivrRealLonI() linksection(runtime.code_section) callconv(.c) void {
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    if (runtime.realIsZero(&x)) {
        domainError("In function idivrRealLonI:", "cannot IDIVR a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(true)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var q: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.realDivide(&y, &x, &q, &runtime.ctxtReal39);
    runtime.realToIntegralValue(&q, &q, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&q, REGISTER_X, runtime.DEC_ROUND_DOWN);

    runtime.WP34S_Mod(&y, &x, &y, &runtime.ctxtReal39);
    runtime.convertRealToReal34ResultRegister(&y, REGISTER_Y);
    runtime.setRegisterAngularMode(REGISTER_Y, runtime.amNone);
}

pub export fn idivrShoIShoI() linksection(runtime.code_section) callconv(.c) void {
    idivrIntInt(&runtime.convertShortIntegerRegisterToLongInteger, &runtime.convertShortIntegerRegisterToLongInteger, true, true);
}

pub export fn idivrShoIReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivrShoIReal:", "cannot IDIVR a short integer by 0");
        return;
    }

    if (integerDivideFiniteRegisters(true)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;
    var q: runtime.real_t = undefined;

    runtime.convertShortIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &q, &runtime.ctxtReal39);
    runtime.realToIntegralValue(&q, &q, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&q, REGISTER_X, runtime.DEC_ROUND_DOWN);

    runtime.WP34S_Mod(&y, &x, &y, &runtime.ctxtReal39);
    runtime.convertRealToResultRegister(&y, REGISTER_Y, runtime.amNone);
}

pub export fn idivrRealShoI() linksection(runtime.code_section) callconv(.c) void {
    var x: runtime.real_t = undefined;

    runtime.convertShortIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    if (runtime.realIsZero(&x)) {
        domainError("In function idivrRealShoI:", "cannot IDIVR a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(true)) {
        return;
    }

    var y: runtime.real_t = undefined;
    var q: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.realDivide(&y, &x, &q, &runtime.ctxtReal39);
    runtime.realToIntegralValue(&q, &q, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&q, REGISTER_X, runtime.DEC_ROUND_DOWN);

    runtime.WP34S_Mod(&y, &x, &y, &runtime.ctxtReal39);
    runtime.convertRealToReal34ResultRegister(&y, REGISTER_Y);
    runtime.setRegisterAngularMode(REGISTER_Y, runtime.amNone);
}

pub export fn idivrRealReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.real34IsZero(runtime.registerReal34Ptr(REGISTER_X))) {
        domainError("In function idivrRealReal:", "cannot IDIVR a real34 by 0");
        return;
    }

    if (integerDivideFiniteRegisters(true)) {
        return;
    }

    var x: runtime.real_t = undefined;
    var y: runtime.real_t = undefined;
    var q: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
    runtime.realDivide(&y, &x, &q, &runtime.ctxtReal39);
    runtime.realToIntegralValue(&q, &q, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
    runtime.convertRealToLongIntegerRegister(&q, REGISTER_X, runtime.DEC_ROUND_DOWN);

    runtime.WP34S_Mod(&y, &x, &y, &runtime.ctxtReal39);
    runtime.convertRealToReal34ResultRegister(&y, REGISTER_Y);
    runtime.setRegisterAngularMode(REGISTER_Y, runtime.amNone);
}

// ===== dblMultiplication.c =====

fn dblTypeError(comptime function_name: [:0]const u8, comptime operator_glyph: []const u8, regist: runtime.calcRegister_t) void {
    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    var message_buffer: [160]u8 = undefined;
    const type_name = std.mem.span(support.getDataTypeName(@intCast(runtime.getRegisterDataType(regist)), false, false));
    const message = bufPrintZ(&message_buffer, "the input type {s} is not allowed for DBL" ++ operator_glyph ++ "!", .{type_name});
    runtime.moreInfoOnError(function_name, message, null, null);
}

pub export fn fnDblMultiply(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    const sim = runtime.shortIntegerMode;

    if (runtime.getRegisterDataType(REGISTER_X) != runtime.dtShortInteger) {
        dblTypeError("In function fnDblMultiply:", support.STD_CROSS, REGISTER_X);
        return;
    }
    if (runtime.getRegisterDataType(REGISTER_Y) != runtime.dtShortInteger) {
        dblTypeError("In function fnDblMultiply:", support.STD_CROSS, REGISTER_Y);
        return;
    }

    if (!runtime.saveLastX()) {
        return;
    }

    var y: runtime.longInteger_t = undefined;
    var x: runtime.longInteger_t = undefined;
    var ans: runtime.longInteger_t = undefined;
    var wd: runtime.longInteger_t = undefined;

    runtime.__gmpz_init(&wd[0]);
    longInteger2Pow(runtime.shortIntegerWordSize, &wd[0]);

    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_Y, &y[0]);
    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_X, &x[0]);
    const base = runtime.getRegisterShortIntegerBase(REGISTER_Y);

    runtime.__gmpz_init(&ans[0]);
    support.longIntegerMultiply(&y[0], &x[0], &ans[0]);
    if (sim == runtime.SIM_1COMPL) {
        if ((runtime.registerShortIntegerPtr(REGISTER_Y).* & runtime.shortIntegerSignBit) != (runtime.registerShortIntegerPtr(REGISTER_X).* & runtime.shortIntegerSignBit)) {
            runtime.__gmpz_sub_ui(&ans[0], &ans[0], 1);
        }
        runtime.shortIntegerMode = runtime.SIM_2COMPL;
    } else if (sim == runtime.SIM_SIGNMT) {
        longIntegerSetPositiveSign(&ans[0]);
        runtime.shortIntegerMode = runtime.SIM_UNSIGN;
    }

    support.__gmpz_mod(&y[0], &ans[0], &wd[0]); // longIntegerModulo(ans, wd, y)
    support.longIntegerSubtract(&ans[0], &y[0], &x[0]);
    support.__gmpz_tdiv_q(&x[0], &x[0], &wd[0]); // longIntegerDivide(x, wd, x)

    if (sim == runtime.SIM_SIGNMT) {
        runtime.shortIntegerMode = runtime.SIM_SIGNMT;
        if ((runtime.registerShortIntegerPtr(REGISTER_Y).* & runtime.shortIntegerSignBit) != (runtime.registerShortIntegerPtr(REGISTER_X).* & runtime.shortIntegerSignBit)) {
            longIntegerSetNegativeSign(&x[0]);
        }
    }

    runtime.convertLongIntegerToShortIntegerRegister(&y[0], base, REGISTER_Y);
    runtime.convertLongIntegerToShortIntegerRegister(&x[0], base, REGISTER_X);

    runtime.shortIntegerMode = sim;

    runtime.__gmpz_clear(&x[0]);
    runtime.__gmpz_clear(&y[0]);
    runtime.__gmpz_clear(&ans[0]);
    runtime.__gmpz_clear(&wd[0]);

    runtime.clearSystemFlag(support.FLAG_OVERFLOW);
}

// ===== dblDivision.c =====

fn dblDivideImpl(remainder_mode: bool) void {
    const sim = runtime.shortIntegerMode;

    if (runtime.getRegisterDataType(REGISTER_X) != runtime.dtShortInteger) {
        dblTypeError("In function dblDivide:", support.STD_DIVIDE, REGISTER_X);
        return;
    }
    if (runtime.getRegisterDataType(REGISTER_Y) != runtime.dtShortInteger) {
        dblTypeError("In function dblDivide:", support.STD_DIVIDE, REGISTER_Y);
        return;
    }
    if (runtime.getRegisterDataType(REGISTER_Z) != runtime.dtShortInteger) {
        dblTypeError("In function dblDivide:", support.STD_DIVIDE, REGISTER_Z);
        return;
    }

    var x: runtime.longInteger_t = undefined;
    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_X, &x[0]);
    if (longIntegerIsZero(&x[0])) {
        runtime.displayCalcErrorMessage(support.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        runtime.moreInfoOnError("In function dblDivide:", "cannot divide a short integer by 0", null, null);
        runtime.__gmpz_clear(&x[0]);
        return;
    }

    // Every path from here reaches the C's cleanup label, including the two
    // saveLastX refusals.
    defer runtime.__gmpz_clear(&x[0]);

    var wd: runtime.longInteger_t = undefined;
    runtime.__gmpz_init(&wd[0]);
    defer runtime.__gmpz_clear(&wd[0]);
    longInteger2Pow(runtime.shortIntegerWordSize, &wd[0]);

    var z: runtime.longInteger_t = undefined;
    var y: runtime.longInteger_t = undefined;
    runtime.shortIntegerMode = runtime.SIM_UNSIGN;
    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_Z, &z[0]);
    defer runtime.__gmpz_clear(&z[0]);
    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_Y, &y[0]);
    defer runtime.__gmpz_clear(&y[0]);
    runtime.shortIntegerMode = sim;
    const base = runtime.getRegisterShortIntegerBase(REGISTER_Y);

    var dividend: runtime.longInteger_t = undefined;
    runtime.__gmpz_init(&dividend[0]);
    defer runtime.__gmpz_clear(&dividend[0]);
    support.longIntegerMultiply(&y[0], &wd[0], &dividend[0]);
    support.longIntegerAdd(&dividend[0], &z[0], &dividend[0]);

    if (sim != runtime.SIM_UNSIGN) {
        longIntegerSetZero(&wd[0]);
        longInteger2Pow(@as(c_ulong, runtime.shortIntegerWordSize) * 2 - 1, &wd[0]);
        if (runtime.__gmpz_cmp(&dividend[0], &wd[0]) >= 0) { // negative
            if (sim == runtime.SIM_SIGNMT) {
                support.longIntegerSubtract(&dividend[0], &wd[0], &dividend[0]);
                longIntegerSetNegativeSign(&dividend[0]);
            } else {
                longIntegerSetZero(&wd[0]);
                longInteger2Pow(@as(c_ulong, runtime.shortIntegerWordSize) * 2, &wd[0]);
                if (sim == runtime.SIM_1COMPL) {
                    runtime.__gmpz_sub_ui(&wd[0], &wd[0], 1);
                }
                support.longIntegerSubtract(&wd[0], &dividend[0], &dividend[0]);
                longIntegerSetNegativeSign(&dividend[0]);
            }
        }
        longIntegerSetZero(&wd[0]);
        longInteger2Pow(@as(c_ulong, runtime.shortIntegerWordSize) - 1, &wd[0]);
    }

    runtime.__gmpz_tdiv_qr(&z[0], &y[0], &dividend[0], &x[0]); // longIntegerDivideQuotientRemainder(dividend, x, z, y)

    var quotient_overflow = false;

    if (remainder_mode) {
        if (!runtime.saveLastX()) {
            return;
        }
        runtime.convertLongIntegerToShortIntegerRegister(&y[0], base, REGISTER_X);
    } else {
        longIntegerSetPositiveSign(&wd[0]);
        quotient_overflow = check: {
            if (runtime.__gmpz_cmp(&z[0], &wd[0]) >= 0) { // check for positive quotient overflow
                break :check true;
            }
            if (sim != runtime.SIM_UNSIGN) {
                longIntegerSetNegativeSign(&wd[0]);
                if (runtime.__gmpz_cmp(&z[0], &wd[0]) < 0) { // check for negative quotient overflow
                    break :check true;
                } else if (sim != runtime.SIM_2COMPL and runtime.__gmpz_cmp(&z[0], &wd[0]) == 0) {
                    break :check true;
                }
            }
            break :check false;
        };

        if (!quotient_overflow) {
            if (!runtime.saveLastX()) {
                return;
            }
            runtime.convertLongIntegerToShortIntegerRegister(&z[0], base, REGISTER_X);

            if (longIntegerIsZero(&y[0])) {
                runtime.clearSystemFlag(support.FLAG_CARRY);
            } else {
                runtime.setSystemFlag(support.FLAG_CARRY);
            }

            runtime.clearSystemFlag(support.FLAG_OVERFLOW);
        } else {
            runtime.displayCalcErrorMessage(support.ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            runtime.moreInfoOnError("In function dblDivide:", "quotient overflow", null, null);
        }
    }

    if (!quotient_overflow) {
        runtime.fnDropY(support.NOPARAM);
        if (runtime.lastErrorCode == support.ERROR_NONE) {
            runtime.fnDropY(support.NOPARAM);
        }
    }
}

pub export fn dblDivide(remainder_mode: bool) linksection(runtime.code_section) callconv(.c) void {
    dblDivideImpl(remainder_mode);
}

pub export fn fnDblDivide(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;
    dblDivideImpl(false);
}

pub export fn fnDblDivideRemainder(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;
    dblDivideImpl(true);
}

// ===== round.c =====

// A special real34 is refused unless SPCRES allows it through untouched.
fn roundSpecial(x: *const runtime.real34_t) bool {
    var error_code: u16 = 0;

    if (!runtime.real34IsSpecial(x)) {
        return false;
    }

    if (!runtime.getSystemFlag(support.FLAG_SPCRES)) {
        if (runtime.real34IsNaN(x)) {
            error_code = runtime.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN;
        } else {
            error_code = if (runtime.real34IsNegative(x)) runtime.ERROR_OVERFLOW_MINUS_INF else runtime.ERROR_OVERFLOW_PLUS_INF;
        }
        runtime.displayCalcErrorMessage(@intCast(error_code), ERR_REGISTER_LINE);
    }
    return true;
}

// regX index; layout copied verbatim from round.c.
const round_table: [10]CellFn = .{
    // regX ==> 1            2          3          4          5          6           7          8           9             10
    //          Long integer Real34     Complex34  Time       Date       String      Real34 mat Complex34 m Short integer Config data
    &support.doNothing, &roundReal, &roundCplx, &roundTime, &roundDate, &roundError, &roundRema, &roundCxma, &support.doNothing, &roundError,
};

comptime {
    @export(&round_table, .{ .name = "Round", .section = table_section });
}

pub export fn roundError() linksection(runtime.code_section) callconv(.c) void {
    var message_buffer: [192]u8 = undefined;
    const type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_X, true, false));
    const message = bufPrintZ(&message_buffer, "cannot calculate ROUND for {s}", .{type_name});

    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    runtime.moreInfoOnError("In function roundError:", message, null, null);
}

pub export fn fnRound(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    // The value rounds, the unit expression stays.
    const saved_unit = if (comptime runtime.option_unit_algebra) unit_hooks.stripToReal(REGISTER_X) else null;
    round_table[runtime.getRegisterDataType(REGISTER_X)]();
    unit_hooks.rewrap(REGISTER_X, saved_unit);

    runtime.adjustResult(REGISTER_X, false, false, REGISTER_X, no_register, no_register);
}
pub export fn roundTime() linksection(runtime.code_section) callconv(.c) void {
    var real: runtime.real_t = undefined;

    if (roundSpecial(runtime.registerReal34Ptr(REGISTER_X))) {
        return;
    }

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &real);

    switch (support.timeDisplayFormatDigits) {
        0 => { // no rounding
            return;
        },
        1, 2 => { // round to minutes
            var sixty: runtime.real_t = undefined;
            runtime.int32ToReal(60, &sixty); // exponent 0: const_60 is stored as 6E+1, which gives the seconds exponent 1
            runtime.realDivide(&real, abi.constants.const_60(), &real, &runtime.ctxtReal39);
            runtime.realToIntegralValue(&real, &real, runtime.DEC_ROUND_DOWN, &runtime.ctxtReal39);
            runtime.realMultiply(&real, &sixty, &real, &runtime.ctxtReal39);
        },
        else => { // round to seconds, milliseconds, microseconds, ...
            // round to timeDisplayFormatDigits decimal places via scaleB (exponent shift)
            const n: i32 = @as(i32, support.timeDisplayFormatDigits) - 3;
            real.exponent += n;
            runtime.realToIntegralValue(&real, &real, support.roundingModeTable[runtime.displayRoundingMode], &runtime.ctxtReal39); // the last unit is rounded by DRM, as ROUND rounds a number
            real.exponent -= n;
        },
    }

    runtime.realToReal34(&real, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn roundDate() linksection(runtime.code_section) callconv(.c) void {
    // For the case accidentally added fractions of a day. It should not occur.
    var real: runtime.real_t = undefined;
    var offset: runtime.real_t = undefined;

    if (roundSpecial(runtime.registerReal34Ptr(REGISTER_X))) {
        return;
    }

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &real);
    runtime.int32ToReal(43200, &offset);

    runtime.realSubtract(&real, &offset, &real, &runtime.ctxtReal39);
    runtime.realDivide(&real, abi.constants.const_86400(), &real, &runtime.ctxtReal39);

    runtime.realToIntegralValue(&real, &real, support.roundingModeTable[support.roundingMode], &runtime.ctxtReal39);

    runtime.realMultiply(&real, abi.constants.const_86400(), &real, &runtime.ctxtReal39);
    runtime.realAdd(&real, &offset, &real, &runtime.ctxtReal39);

    runtime.realToReal34(&real, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn roundRema() linksection(runtime.code_section) callconv(.c) void {
    if (!runtime.getSystemFlag(support.FLAG_SPCRES)) {
        var x: runtime.real34Matrix_t = undefined;

        runtime.linkToRealMatrixRegister(REGISTER_X, &x);
        const elements: u32 = @as(u32, x.header.matrixRows) * @as(u32, x.header.matrixColumns);
        const elems = abi.matrixRealElems(&x);
        var i: u32 = 0;
        while (i < elements) : (i += 1) {
            if (roundSpecial(&elems[i])) {
                return;
            }
        }
    }
    runtime.elementwiseRema(&roundReal);
}

pub export fn roundCxma() linksection(runtime.code_section) callconv(.c) void {
    if (!runtime.getSystemFlag(support.FLAG_SPCRES)) {
        var x: runtime.complex34Matrix_t = undefined;

        runtime.linkToComplexMatrixRegister(REGISTER_X, &x);
        const elements: u32 = @as(u32, x.header.matrixRows) * @as(u32, x.header.matrixColumns);
        const elems = abi.matrixComplexElems(&x);
        var i: u32 = 0;
        while (i < elements) : (i += 1) {
            if (roundSpecial(&elems[i].real) or roundSpecial(&elems[i].imag)) {
                return;
            }
        }
    }
    support.elementwiseCxma(&roundCplx);
}

// The text of displayValueX from offset on, up to the terminator the display
// writes inside the array.
fn displayValueXCString(offset: i32) [*:0]const u8 {
    const text = support.displayValueX[@intCast(offset)..];
    return text[0..std.mem.findScalar(u8, text, 0).? :0].ptr;
}

pub export fn roundReal() linksection(runtime.code_section) callconv(.c) void {
    if (roundSpecial(runtime.registerReal34Ptr(REGISTER_X))) {
        return;
    }

    support.updateDisplayValueX = true;
    support.displayValueX[0] = 0;
    support.refreshRegisterLine(REGISTER_X);
    support.updateDisplayValueX = false;

    const dvx: [*]u8 = &support.displayValueX;

    if (runtime.getSystemFlag(support.FLAG_FRACT)) {
        var end_of_integer_part: i32 = -1;
        var value: runtime.real_t = undefined;
        var numerator: runtime.real_t = undefined;
        var denominator: runtime.real_t = undefined;

        if (runtime.getSystemFlag(support.FLAG_PROPFR) and std.mem.indexOfScalar(u8, std.mem.sliceTo(&support.displayValueX, 0), ' ') != null) { // a b/c; below 1 the line shows d/c
            while (true) {
                end_of_integer_part += 1;
                if (dvx[@intCast(end_of_integer_part)] == ' ') {
                    break;
                }
            }
            dvx[@intCast(end_of_integer_part)] = 0;
            _ = runtime.decNumberFromString(&value, displayValueXCString(0), &runtime.ctxtReal39);
        } else { // FT_IMPROPER d/c
            runtime.realSetZero(&value);
            if (dvx[0] == '-') {
                end_of_integer_part = 0; // the numerator starts after the minus sign
            }
        }

        var slash_pos: i32 = end_of_integer_part;
        end_of_integer_part += 1;
        while (true) {
            slash_pos += 1;
            if (dvx[@intCast(slash_pos)] == '/') {
                break;
            }
        }
        dvx[@intCast(slash_pos)] = 0;
        slash_pos += 1;
        runtime.int32ToReal(support.stringToInt32(displayValueXCString(end_of_integer_part)), &numerator);
        runtime.int32ToReal(support.stringToInt32(displayValueXCString(slash_pos)), &denominator);
        runtime.realMultiply(&value, &denominator, &value, &runtime.ctxtReal39); // a b/c is (a c + b)/c: exact integers, divided once
        if (dvx[0] == '-') {
            runtime.realSubtract(&value, &numerator, &value, &runtime.ctxtReal39);
        } else {
            runtime.realAdd(&value, &numerator, &value, &runtime.ctxtReal39);
        }
        runtime.realDivide(&value, &denominator, &value, &runtime.ctxtReal34);
        runtime.realToReal34(&value, runtime.registerReal34Ptr(REGISTER_X));
    } else {
        _ = support.decQuadFromString(runtime.registerReal34Ptr(REGISTER_X), displayValueXCString(0), &runtime.ctxtReal34);
    }
}

pub export fn roundCplx() linksection(runtime.code_section) callconv(.c) void {
    var polar = false;

    if (roundSpecial(runtime.registerReal34Ptr(REGISTER_X)) or roundSpecial(runtime.registerImag34Ptr(REGISTER_X))) {
        return;
    }

    support.updateDisplayValueX = true;
    support.displayValueX[0] = 0;
    support.refreshRegisterLine(REGISTER_X);
    support.updateDisplayValueX = false;

    const dvx: [*]u8 = &support.displayValueX;

    var pos_i: i32 = support.DISPLAY_VALUE_LEN - 1;
    var pos: i32 = 0;
    while (dvx[@intCast(pos)] != 0) {
        if (dvx[@intCast(pos)] == 'i') {
            pos_i = pos;
            break;
        }
        pos += 1;
    }

    if (pos_i == support.DISPLAY_VALUE_LEN - 1) {
        pos = 0;
        while (dvx[@intCast(pos)] != 0) {
            if (dvx[@intCast(pos)] == 'j') {
                pos_i = pos;
                polar = true;
                break;
            }
            pos += 1;
        }
    }

    dvx[@intCast(pos_i)] = 0;
    pos_i += 1;
    if (polar) {
        var z: runtime.cplx_t = undefined;

        _ = runtime.decNumberFromString(z.mag(), displayValueXCString(0), &runtime.ctxtReal39);
        _ = runtime.decNumberFromString(z.arg(), displayValueXCString(pos_i), &runtime.ctxtReal39);
        runtime.convertAngleFromTo(z.arg(), runtime.getComplexRegisterAngularMode(REGISTER_X), runtime.amRadian, &runtime.ctxtReal39); // the angle is shown in the unit of the register
        runtime.realPolarToRectangular(z.mag(), z.arg(), &z, &runtime.ctxtReal39);
        runtime.realToReal34(&z.Real, runtime.registerReal34Ptr(REGISTER_X));
        runtime.realToReal34(&z.Imag, runtime.registerImag34Ptr(REGISTER_X));
    } else {
        _ = support.decQuadFromString(runtime.registerReal34Ptr(REGISTER_X), displayValueXCString(0), &runtime.ctxtReal34);
        _ = support.decQuadFromString(runtime.registerImag34Ptr(REGISTER_X), displayValueXCString(pos_i), &runtime.ctxtReal34);
    }
}

// ===== decomp.c =====

// regX index; layout copied verbatim from decomp.c.
const decomp_table: [10]CellFn = .{
    // regX ==> 1            2           3            4            5            6            7            8            9             10
    //          Long integer Real34      Complex34    Time         Date         String       Real34 mat   Complex34 m  Short integer Config data
    &decompLonI, &decompReal, &decompError, &decompError, &decompError, &decompError, &decompError, &decompError, &decompError, &decompError,
};

comptime {
    @export(&decomp_table, .{ .name = "Decomp", .section = table_section });
}

pub export fn decompError() linksection(runtime.code_section) callconv(.c) void {
    var message_buffer: [192]u8 = undefined;
    const type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_X, true, false));
    const message = bufPrintZ(&message_buffer, "cannot calculate Decomp for {s}", .{type_name});

    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    runtime.moreInfoOnError("In function fnDecomp:", message, null, null);
}

pub export fn fnDecomp(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    if (unit_hooks.blocksX()) return;
    decomp_table[runtime.getRegisterDataType(REGISTER_X)]();

    runtime.adjustResult(REGISTER_X, false, false, REGISTER_X, no_register, no_register);
    runtime.adjustResult(REGISTER_Y, false, false, REGISTER_Y, no_register, no_register);
}

pub export fn decompLonI() linksection(runtime.code_section) callconv(.c) void {
    var lg_int: runtime.longInteger_t = undefined;

    runtime.liftStack();
    runtime.__gmpz_init(&lg_int[0]);
    runtime.__gmpz_set_ui(&lg_int[0], 1);
    runtime.convertLongIntegerToLongIntegerRegister(&lg_int[0], REGISTER_X);
    runtime.__gmpz_clear(&lg_int[0]);
}

pub export fn decompReal() linksection(runtime.code_section) callconv(.c) void {
    var x: runtime.real34_t = undefined;

    x = runtime.registerReal34Ptr(REGISTER_X).*;
    runtime.setSystemFlag(support.FLAG_ASLIFT);
    runtime.liftStack();

    if (runtime.real34IsNaN(&x)) {
        runtime.convertRealToLongIntegerRegister(runtime.z47_math_wrappers_const_0(), REGISTER_X, runtime.DEC_ROUND_HALF_DOWN); // Denominator = 0
        runtime.convertRealToLongIntegerRegister(runtime.z47_math_wrappers_const_0(), REGISTER_Y, runtime.DEC_ROUND_HALF_DOWN); // Numerator = 0
    } else if (runtime.real34IsInfinite(&x)) {
        runtime.convertRealToLongIntegerRegister(runtime.z47_math_wrappers_const_0(), REGISTER_X, runtime.DEC_ROUND_HALF_DOWN); // Denominator = 0
        runtime.convertRealToLongIntegerRegister(
            if ((x.bytes[15] & 0x80) == 0x80) runtime.z47_math_wrappers_const_minus_1() else runtime.z47_math_wrappers_const_1(),
            REGISTER_Y,
            runtime.DEC_ROUND_HALF_DOWN,
        ); // Numerator = +/- 1
    } else {
        const ssf0 = runtime.systemFlags0;
        const ssf1 = runtime.systemFlags1;
        var fraction_sign: i16 = 0;
        var less_equal_greater: i16 = 0;
        var fraction_int_part: u64 = 0;
        var numer: u64 = 0;
        var denom: u64 = 0;
        var abs_x: runtime.real34_t = undefined;
        var int_part: runtime.real34_t = undefined;
        var frac_part: runtime.real34_t = undefined;
        var lg_int: runtime.longInteger_t = undefined;

        // real34CopyAbs is a decQuad macro: the copy with its sign bit cleared.
        abs_x = x;
        abs_x.bytes[15] &= 0x7f;
        runtime.real34ToIntegralValue(&abs_x, &int_part, runtime.DEC_ROUND_DOWN);
        runtime.real34Subtract(&abs_x, &int_part, &frac_part);
        runtime.registerReal34Ptr(REGISTER_Y).* = frac_part;

        runtime.clearSystemFlag(support.FLAG_PROPFR); // set improper fraction mode
        _ = runtime.fraction(REGISTER_Y, &fraction_sign, &fraction_int_part, &numer, &denom, &less_equal_greater);
        runtime.systemFlags0 = ssf0;
        runtime.systemFlags1 = ssf1;

        runtime.convertReal34ToLongInteger(&int_part, &lg_int[0], runtime.DEC_ROUND_DOWN);
        runtime.__gmpz_mul_ui(&lg_int[0], &lg_int[0], @as(c_ulong, @as(u32, @truncate(denom))));
        runtime.__gmpz_add_ui(&lg_int[0], &lg_int[0], @as(c_ulong, @as(u32, @truncate(numer))));
        if (runtime.real34IsNegative(&x)) {
            longIntegerSetNegativeSign(&lg_int[0]);
        }
        runtime.convertLongIntegerToLongIntegerRegister(&lg_int[0], REGISTER_Y);

        runtime.__gmpz_set_ui(&lg_int[0], @as(c_ulong, @as(u32, @truncate(denom))));
        runtime.convertLongIntegerToLongIntegerRegister(&lg_int[0], REGISTER_X);

        runtime.__gmpz_clear(&lg_int[0]);
    }
}
