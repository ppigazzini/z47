// SPDX-License-Identifier: GPL-3.0-only
// Zig port of src/c47/mathematics/multiplication.c (dispatch matrix, cells and
// fnMultiply).

const std = @import("std");
const abi = @import("abi");
const build_options = @import("math_command_wrappers_build_options");
const runtime = @import("../command_wrappers/runtime.zig");
const unit_hooks = @import("../units/unit_hooks.zig");
const support = @import("dispatch_cells_runtime.zig");
const addition = @import("addition_cells.zig");

const dm42_pkg_xip = build_options.dm42_pkg_xip;
const table_section: ?[]const u8 = if (dm42_pkg_xip) ".qspi_data" else null;

// multiplication.c guards mulComplexComplex159 and mulComplexReal159 with
// `OPTION_CUBIC_159 || OPTION_SQUARE_159 || OPTION_EIGEN_159`. OPTION_SQUARE_159
// is #undef'd at the top of defines.h and never defined again in any
// configuration, so the disjunction is the other two terms.
const arm_159 = runtime.option_cubic_159 or runtime.option_eigen_159;

const CellFn = *const fn () callconv(.c) void;

const REGISTER_X = runtime.REGISTER_X;
const REGISTER_Y = runtime.REGISTER_Y;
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

fn significantDigitsOr34() i32 {
    return if (runtime.significantDigits == 0) 34 else runtime.significantDigits;
}

fn realElem(matrix: *runtime.real34Matrix_t, index: i32) *runtime.real34_t {
    return &abi.matrixRealElems(matrix)[@intCast(index)];
}

fn cplxElem(matrix: *runtime.complex34Matrix_t, index: i32) *runtime.complex34_t {
    return &abi.matrixComplexElems(matrix)[@intCast(index)];
}

fn elementCount(header: anytype) i32 {
    return @as(i32, header.matrixColumns) * @as(i32, header.matrixRows);
}

// realSetPlusInfinity / realSetMinusInfinity are decNumber macros over the
// bits field: an infinity carries DECINF (0x40), with DECNEG (0x80) for the
// negative one, a zero exponent and a single zero digit.
fn realSetPlusInfinity(value: *runtime.real_t) void {
    value.bits = 0x40;
    value.exponent = 0;
    value.digits = 1;
    value.lsu[0] = 0;
}

fn realSetMinusInfinity(value: *runtime.real_t) void {
    value.bits = 0x80 | 0x40;
    value.exponent = 0;
    value.digits = 1;
    value.lsu[0] = 0;
}

// One matrix element times a long integer: exact where the element is finite,
// otherwise the 39-digit real product rounded to the significant digits.
fn multiplyLongIntegerMatrixElement(integer_register: runtime.calcRegister_t, integer: *const runtime.real_t, element: *runtime.real34_t) void {
    if (!runtime.multiplyLongIntegerReal34(integer_register, element, element)) {
        var value: runtime.real_t = undefined;

        runtime.real34ToReal(element, &value);
        runtime.realMultiply(integer, &value, &value, &runtime.ctxtReal39);
        runtime.roundToSignificantDigits(&value, &value, @intCast(significantDigitsOr34()), &runtime.ctxtReal39);
        runtime.realToReal34(&value, element);
    }
}

// regX = column, regY = row; layout copied verbatim from multiplication.c.
pub const multiplication_table: [10][10]CellFn = .{
    // regX |    regY ==>  1            2            3            4            5         6         7            8            9             10
    //      V              Long integer Real34       Complex34    Time         Date      String    Real34 mat   Complex34 m  Short integer Config data
    .{ &mulLonILonI, &mulRealLonI, &mulCplxLonI, &mulTimeLonI, &mulError, &mulError, &mulRemaLonI, &mulCxmaLonI, &mulShoILonI, &mulError }, //  1 Long integer
    .{ &mulLonIReal, &mulRealReal, &mulCplxReal, &mulTimeReal, &mulError, &mulError, &mulRemaReal, &mulCxmaReal, &mulShoIReal, &mulError }, //  2 Real34
    .{ &mulLonICplx, &mulRealCplx, &mulCplxCplx, &mulError, &mulError, &mulError, &mulRemaCplx, &mulCxmaCplx, &mulShoICplx, &mulError }, //  3 Complex34
    .{ &mulLonITime, &mulRealTime, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulShoITime, &mulError }, //  4 Time
    .{ &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError }, //  5 Date
    .{ &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError }, //  6 String
    .{ &mulLonIRema, &mulRealRema, &mulCplxRema, &mulError, &mulError, &mulError, &mulRemaRema, &mulCxmaRema, &mulShoIRema, &mulError }, //  7 Real34 mat
    .{ &mulLonICxma, &mulRealCxma, &mulCplxCxma, &mulError, &mulError, &mulError, &mulRemaCxma, &mulCxmaCxma, &mulShoICxma, &mulError }, //  8 Complex34 mat
    .{ &mulLonIShoI, &mulRealShoI, &mulCplxShoI, &mulTimeShoI, &mulError, &mulError, &mulRemaShoI, &mulCxmaShoI, &mulShoIShoI, &mulError }, //  9 Short integer
    .{ &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError, &mulError }, // 10 Config data
};

comptime {
    @export(&multiplication_table, .{ .name = "multiplication", .section = table_section });
}

pub export fn mulError() linksection(runtime.code_section) callconv(.c) void {
    var message1_buffer: [192]u8 = undefined;
    var message2_buffer: [192]u8 = undefined;
    const y_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_Y, true, false));
    const x_type_name = std.mem.span(runtime.getRegisterDataTypeName(REGISTER_X, true, false));
    const message1 = bufPrintZ(&message1_buffer, "cannot multiply {s}", .{y_type_name});
    const message2 = bufPrintZ(&message2_buffer, "by {s}", .{x_type_name});

    runtime.displayCalcErrorMessage(support.ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    runtime.moreInfoOnError("In function fnMultiply:", message1, message2, null);
}

pub export fn fnMultiply(unused_but_mandatory_parameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    if (unit_hooks.dispatchDyadic(abi.units.UNIT_DYA_MUL, null)) return;
    multiplication_table[runtime.getRegisterDataType(REGISTER_X)][runtime.getRegisterDataType(REGISTER_Y)]();

    runtime.adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, no_register);
}

pub export fn mulComplexi(in: *const runtime.cplx_t, product: *runtime.cplx_t) linksection(runtime.code_section) callconv(.c) void {
    var tmp_i: runtime.real_t = undefined;

    _ = support.decNumberCopy(&tmp_i, &in.Imag);
    runtime.realChangeSign(&tmp_i);
    _ = support.decNumberCopy(&product.Imag, &in.Real);
    _ = support.decNumberCopy(&product.Real, &tmp_i);
}

pub export fn mulComplexComplex(factor1: *const runtime.cplx_t, factor2: *const runtime.cplx_t, product: *runtime.cplx_t, real_context: *runtime.realContext_t) linksection(runtime.code_section) callconv(.c) void {
    var a: runtime.real_t = undefined;
    var b: runtime.real_t = undefined;
    var c: runtime.real_t = undefined;
    var d: runtime.real_t = undefined;
    var p: runtime.real_t = undefined;
    var t: runtime.real_t = undefined;
    var infinite_result = false;

    _ = support.decNumberCopy(&a, &factor1.Real);
    const a_is_zero = runtime.realIsZero(&a);
    const a_is_infinite = runtime.realIsInfinite(&a);

    _ = support.decNumberCopy(&b, &factor1.Imag);
    const b_is_zero = runtime.realIsZero(&b);
    const b_is_infinite = runtime.realIsInfinite(&b);

    _ = support.decNumberCopy(&c, &factor2.Real);
    const c_is_zero = runtime.realIsZero(&c);
    const c_is_infinite = runtime.realIsInfinite(&c);

    _ = support.decNumberCopy(&d, &factor2.Imag);
    const d_is_zero = runtime.realIsZero(&d);
    const d_is_infinite = runtime.realIsInfinite(&d);

    if (runtime.realIsNaN(&a) or runtime.realIsNaN(&b) or runtime.realIsNaN(&c) or runtime.realIsNaN(&d) or
        (a_is_zero and b_is_zero and (c_is_infinite or d_is_infinite)) or
        (c_is_zero and d_is_zero and (a_is_infinite or b_is_infinite)))
    {
        runtime.realSetNaN(&product.Real);
        runtime.realSetNaN(&product.Imag);
        return;
    }

    if ((a_is_infinite or b_is_infinite) and (c_is_infinite or d_is_infinite)) { // perform multiplication in polar form
        runtime.setInfiniteComplexAngle((runtime.getInfiniteComplexAngle(factor1) + runtime.getInfiniteComplexAngle(factor2)) % 8, product);
    }
    // Not sure the following lines are needed
    //else if(aIsInfinite || bIsInfinite || cIsInfinite || dIsInfinite) {
    //  realRectangularToPolar(&a, &b, &a, &b, realContext);
    //  realRectangularToPolar(&c, &d, &c, &d, realContext);
    //  realMultiply(&a, &c, &a, realContext);
    //  realAdd(&b, &d, &b, realContext);
    //  realPolarToRectangular(&a, &b, productReal, productImag, realContext);
    //}
    else { // perform multiplication in rectangular form using numerically stable approach
        if (a_is_infinite or b_is_infinite) {
            if (a_is_infinite) {
                runtime.int32ToReal(if (runtime.realIsNegative(&a)) -1 else 1, &a);
            } else {
                runtime.realSetZero(&a);
            }
            if (b_is_infinite) {
                runtime.int32ToReal(if (runtime.realIsNegative(&b)) -1 else 1, &b);
            } else {
                runtime.realSetZero(&b);
            }
            infinite_result = true;
        } else if (c_is_infinite or d_is_infinite) {
            if (c_is_infinite) {
                runtime.int32ToReal(if (runtime.realIsNegative(&c)) -1 else 1, &c);
            } else {
                runtime.realSetZero(&c);
            }
            if (d_is_infinite) {
                runtime.int32ToReal(if (runtime.realIsNegative(&d)) -1 else 1, &d);
            } else {
                runtime.realSetZero(&d);
            }
            infinite_result = true;
        }

        // real part
        runtime.realMultiply(&a, &c, &p, real_context); // RN(ac)
        runtime.realChangeSign(&b);
        runtime.realFMA(&b, &d, &p, &t, real_context); // RN(p - bd)
        runtime.realChangeSign(&b);
        runtime.realChangeSign(&p);
        runtime.realFMA(&a, &c, &p, &product.Real, real_context); // RN(ac - p)
        runtime.realAdd(&product.Real, &t, &product.Real, real_context); // RN(RN(p - bd) + RN(ac - p))

        // imaginary part
        runtime.realMultiply(&a, &d, &p, real_context); // RN(ad)
        runtime.realFMA(&b, &c, &p, &t, real_context); // RN(bc + p)
        runtime.realChangeSign(&p);
        runtime.realFMA(&a, &d, &p, &product.Imag, real_context); // RN(ad - p)
        runtime.realAdd(&product.Imag, &t, &product.Imag, real_context); // RN(RN(bc + p) + RN(ad - p))

        if (infinite_result) {
            if (!runtime.realIsZero(&product.Real)) {
                if (runtime.realIsNegative(&product.Real)) {
                    realSetMinusInfinity(&product.Real);
                } else {
                    realSetPlusInfinity(&product.Real);
                }
            }
            if (!runtime.realIsZero(&product.Imag)) {
                if (runtime.realIsNegative(&product.Imag)) {
                    realSetMinusInfinity(&product.Imag);
                } else {
                    realSetPlusInfinity(&product.Imag);
                }
            }
        }
    }
}

// This re-write is needed as the mixing of decNumber types cannot deal with the
// real_t temporary variable within mulComplexComplex(). The 159 series is
// needed for 39 digit precision in cuberoots and the cubic formula solver.
fn mulComplexComplex159Impl(factor1: *const runtime.cplx159_t, factor2: *const runtime.cplx159_t, product: *runtime.cplx159_t, real_context: *runtime.realContext_t) callconv(.c) void {
    var a_data: support.real159_t = undefined;
    var b_data: support.real159_t = undefined;
    var c_data: support.real159_t = undefined;
    var d_data: support.real159_t = undefined;
    var p_data: support.real159_t = undefined;
    // t is zeroed and never read, exactly as upstream leaves it: the
    // compensated body that used it is commented out there.
    var t_data: support.real159_t = undefined;

    const a = support.asReal(&a_data);
    const b = support.asReal(&b_data);
    const c = support.asReal(&c_data);
    const d = support.asReal(&d_data);
    const p = support.asReal(&p_data);
    const t = support.asReal(&t_data);

    runtime.realSetZero(a);
    runtime.realSetZero(b);
    runtime.realSetZero(c);
    runtime.realSetZero(d);
    runtime.realSetZero(p);
    runtime.realSetZero(t);
    _ = support.decNumberCopy(a, factor1.Real.constPtr());
    _ = support.decNumberCopy(b, factor1.Imag.constPtr());
    _ = support.decNumberCopy(c, factor2.Real.constPtr());
    _ = support.decNumberCopy(d, factor2.Imag.constPtr());

    // Real part: ac - bd
    runtime.realMultiply(a, c, p, real_context);
    runtime.realChangeSign(b);
    runtime.realFMA(b, d, p, product.Real.ptr(), real_context);
    runtime.realChangeSign(b);

    // Imaginary part: ad + bc
    runtime.realMultiply(a, d, p, real_context);
    runtime.realFMA(b, c, p, product.Imag.ptr(), real_context);
}

// mulComplexReal for 159 digit values in a cplx159_t.
fn mulComplexReal159Impl(factor1: *const runtime.cplx159_t, factor2: *const runtime.real_t, product: *runtime.cplx159_t, real_context: *runtime.realContext_t) callconv(.c) void {
    runtime.realMultiply(factor1.Real.constPtr(), factor2, product.Real.ptr(), real_context);
    runtime.realMultiply(factor1.Imag.constPtr(), factor2, product.Imag.ptr(), real_context);
}

comptime {
    if (arm_159) {
        @export(&mulComplexComplex159Impl, .{ .name = "mulComplexComplex159" });
        @export(&mulComplexReal159Impl, .{ .name = "mulComplexReal159" });
    }
}

pub export fn mulComplexReal(factor1: *const runtime.cplx_t, factor2: *const runtime.real_t, product: *runtime.cplx_t, real_context: *runtime.realContext_t) linksection(runtime.code_section) callconv(.c) void {
    runtime.realMultiply(&factor1.Real, factor2, &product.Real, real_context);
    runtime.realMultiply(&factor1.Imag, factor2, &product.Imag, real_context);
}

// ===== long integer × ... =====

pub export fn mulLonILonI() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.longInteger_t = undefined;
    var x: runtime.longInteger_t = undefined;

    runtime.convertLongIntegerRegisterToLongInteger(REGISTER_Y, &y[0]);
    runtime.convertLongIntegerRegisterToLongInteger(REGISTER_X, &x[0]);

    support.longIntegerMultiply(&y[0], &x[0], &x[0]);

    runtime.convertLongIntegerToLongIntegerRegister(&x[0], REGISTER_X);

    runtime.__gmpz_clear(&y[0]);
    runtime.__gmpz_clear(&x[0]);
}

pub export fn mulLonITime() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);

    runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
    runtime.realToReal34(&x, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn mulTimeLonI() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.convertLongIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    _ = runtime.reallocateRegister(REGISTER_X, runtime.dtTime, 0, @intCast(runtime.amNone));

    runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
    runtime.realToReal34(&x, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn mulLonIRema() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.real34Matrix_t = undefined;
    var y: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.linkToRealMatrixRegister(REGISTER_X, &matrix);
    var i: i32 = 0;
    while (i < elementCount(matrix.header)) : (i += 1) {
        multiplyLongIntegerMatrixElement(REGISTER_Y, &y, realElem(&matrix, i));
    }
}

pub export fn mulRemaLonI() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.real34Matrix_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    runtime.linkToRealMatrixRegister(REGISTER_Y, &matrix);
    var i: i32 = 0;
    while (i < elementCount(matrix.header)) : (i += 1) {
        multiplyLongIntegerMatrixElement(REGISTER_X, &x, realElem(&matrix, i));
    }
    runtime.fnSwapXY(support.NOPARAM);
}

pub export fn mulLonICxma() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.complex34Matrix_t = undefined;
    var y: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.linkToComplexMatrixRegister(REGISTER_X, &matrix);
    var i: i32 = 0;
    while (i < elementCount(matrix.header)) : (i += 1) {
        multiplyLongIntegerMatrixElement(REGISTER_Y, &y, &cplxElem(&matrix, i).real);
        multiplyLongIntegerMatrixElement(REGISTER_Y, &y, &cplxElem(&matrix, i).imag);
    }
}

pub export fn mulCxmaLonI() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.complex34Matrix_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertLongIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    runtime.linkToComplexMatrixRegister(REGISTER_Y, &matrix);
    var i: i32 = 0;
    while (i < elementCount(matrix.header)) : (i += 1) {
        multiplyLongIntegerMatrixElement(REGISTER_X, &x, &cplxElem(&matrix, i).real);
        multiplyLongIntegerMatrixElement(REGISTER_X, &x, &cplxElem(&matrix, i).imag);
    }
    runtime.fnSwapXY(support.NOPARAM);
}

pub export fn mulLonIShoI() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.longInteger_t = undefined;
    var x: runtime.longInteger_t = undefined;

    support.convertShortIntegerRegisterToLongIntegerRegister(REGISTER_X, REGISTER_X);

    runtime.convertLongIntegerRegisterToLongInteger(REGISTER_Y, &y[0]);
    runtime.convertLongIntegerRegisterToLongInteger(REGISTER_X, &x[0]);

    support.longIntegerMultiply(&y[0], &x[0], &x[0]);

    runtime.convertLongIntegerToLongIntegerRegister(&x[0], REGISTER_X);

    runtime.__gmpz_clear(&y[0]);
    runtime.__gmpz_clear(&x[0]);
}

pub export fn mulShoILonI() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.longInteger_t = undefined;
    var x: runtime.longInteger_t = undefined;

    runtime.convertShortIntegerRegisterToLongInteger(REGISTER_Y, &y[0]);
    runtime.convertLongIntegerRegisterToLongInteger(REGISTER_X, &x[0]);

    support.longIntegerMultiply(&y[0], &x[0], &x[0]);

    runtime.convertLongIntegerToLongIntegerRegister(&x[0], REGISTER_X);

    runtime.__gmpz_clear(&y[0]);
    runtime.__gmpz_clear(&x[0]);
}

pub export fn mulLonIReal() linksection(runtime.code_section) callconv(.c) void {
    addition.lonIRealOp(&addition.mulFastLonIReal, &runtime.realMultiplyOp);
}

pub export fn mulRealLonI() linksection(runtime.code_section) callconv(.c) void {
    addition.realLonIOp(&addition.mulFastLonIReal, &runtime.realMultiplyOp);
}

pub export fn mulLonICplx() linksection(runtime.code_section) callconv(.c) void {
    var a: runtime.real_t = undefined;
    var x: runtime.cplx_t = undefined;
    var real: runtime.real34_t = undefined;
    var imag: runtime.real34_t = undefined;

    if (runtime.multiplyLongIntegerReal34(REGISTER_Y, runtime.registerReal34Ptr(REGISTER_X), &real) and
        runtime.multiplyLongIntegerReal34(REGISTER_Y, runtime.registerImag34Ptr(REGISTER_X), &imag))
    {
        runtime.registerReal34Ptr(REGISTER_X).* = real;
        runtime.registerImag34Ptr(REGISTER_X).* = imag;
    } else {
        runtime.convertLongIntegerRegisterToReal(REGISTER_Y, &a, &runtime.ctxtReal39);
        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x.Real);
        runtime.real34ToReal(runtime.registerImag34Ptr(REGISTER_X), &x.Imag);
        runtime.realMultiply(&x.Real, &a, &x.Real, &runtime.ctxtReal39);
        runtime.realMultiply(&x.Imag, &a, &x.Imag, &runtime.ctxtReal39);
        runtime.convertComplexToResultRegister(&x, REGISTER_X);
    }
}

pub export fn mulCplxLonI() linksection(runtime.code_section) callconv(.c) void {
    var c: runtime.real_t = undefined;
    var y: runtime.cplx_t = undefined;
    var real: runtime.real34_t = undefined;
    var imag: runtime.real34_t = undefined;

    if (runtime.multiplyLongIntegerReal34(REGISTER_X, runtime.registerReal34Ptr(REGISTER_Y), &real) and
        runtime.multiplyLongIntegerReal34(REGISTER_X, runtime.registerImag34Ptr(REGISTER_Y), &imag))
    {
        runtime.convertReal34ToComplex34Register(&real, &imag, REGISTER_X);
    } else {
        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y.Real);
        runtime.real34ToReal(runtime.registerImag34Ptr(REGISTER_Y), &y.Imag);
        runtime.convertLongIntegerRegisterToReal(REGISTER_X, &c, &runtime.ctxtReal39);
        runtime.realMultiply(&y.Real, &c, &y.Real, &runtime.ctxtReal39);
        runtime.realMultiply(&y.Imag, &c, &y.Imag, &runtime.ctxtReal39);
        _ = runtime.reallocateRegister(REGISTER_X, runtime.dtComplex34, 0, @intCast(runtime.amNone));
        runtime.convertComplexToResultRegister(&y, REGISTER_X);
    }
}

// ===== time × ... =====

pub export fn mulTimeShoI() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
    runtime.convertShortIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
    _ = runtime.reallocateRegister(REGISTER_X, runtime.dtTime, 0, @intCast(runtime.amNone));

    runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
    runtime.realToReal34(&x, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn mulShoITime() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.real_t = undefined;
    var x: runtime.real_t = undefined;

    runtime.convertShortIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);

    runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
    runtime.realToReal34(&x, runtime.registerReal34Ptr(REGISTER_X));
}

pub export fn mulTimeReal() linksection(runtime.code_section) callconv(.c) void {
    const x_angular_mode = runtime.getRegisterAngularMode(REGISTER_X);

    if (x_angular_mode == runtime.amNone) {
        var b: runtime.real34_t = undefined;

        b = runtime.registerReal34Ptr(REGISTER_X).*;
        _ = runtime.reallocateRegister(REGISTER_X, runtime.dtTime, 0, @intCast(runtime.amNone));
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), &b, runtime.registerReal34Ptr(REGISTER_X));
    } else {
        mulError();
    }
}

pub export fn mulRealTime() linksection(runtime.code_section) callconv(.c) void {
    const y_angular_mode = runtime.getRegisterAngularMode(REGISTER_Y);

    if (y_angular_mode == runtime.amNone) {
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X));
    } else {
        mulError();
    }
}

// ===== real34 matrix × ... =====

pub export fn mulRemaRema() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.real34Matrix_t = undefined;
    var x: runtime.real34Matrix_t = undefined;
    var res: runtime.real34Matrix_t = undefined;

    runtime.linkToRealMatrixRegister(REGISTER_Y, &y);
    runtime.linkToRealMatrixRegister(REGISTER_X, &x);

    support.multiplyRealMatrices(&y, &x, &res);
    if (abi.matrixHasElements(&res)) {
        runtime.convertReal34MatrixToReal34MatrixRegister(&res, REGISTER_X);
        runtime.realMatrixFree(&res);
    } else {
        runtime.displayCalcErrorMessage(support.ERROR_MATRIX_MISMATCH, ERR_REGISTER_LINE);
        var message_buffer: [196]u8 = undefined;
        const message = bufPrintZ(
            &message_buffer,
            "cannot multiply {d}" ++ support.STD_CROSS ++ "{d}-matrix and {d}" ++ support.STD_CROSS ++ "{d}-matrix",
            .{ @as(u16, y.header.matrixRows), @as(u16, y.header.matrixColumns), @as(u16, x.header.matrixRows), @as(u16, x.header.matrixColumns) },
        );
        runtime.moreInfoOnError("In function mulRemaRema:", message, null, null);
    }
}

pub export fn mulRemaCxma() linksection(runtime.code_section) callconv(.c) void {
    runtime.convertReal34MatrixRegisterToComplex34MatrixRegister(REGISTER_Y, REGISTER_Y);
    if (runtime.lastErrorCode != 0) {
        return;
    }
    mulCxmaCxma();
}

pub export fn mulCxmaRema() linksection(runtime.code_section) callconv(.c) void {
    runtime.convertReal34MatrixRegisterToComplex34MatrixRegister(REGISTER_X, REGISTER_X);
    if (runtime.lastErrorCode != 0) {
        return;
    }
    mulCxmaCxma();
}

pub export fn mulRemaShoI() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_X, REGISTER_X);
    mulRemaReal();
}

pub export fn mulShoIRema() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
    mulRealRema();
}

pub export fn mulRemaReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.getRegisterAngularMode(REGISTER_X) == runtime.amNone) {
        var matrix: runtime.real34Matrix_t = undefined;

        runtime.linkToRealMatrixRegister(REGISTER_Y, &matrix);
        support.multiplyRealMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_X), &matrix);
        runtime.convertReal34MatrixToReal34MatrixRegister(&matrix, REGISTER_X);
    } else {
        runtime.elementwiseRemaReal(&mulRealReal);
    }
}

pub export fn mulRealRema() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.getRegisterAngularMode(REGISTER_Y) == runtime.amNone) {
        var matrix: runtime.real34Matrix_t = undefined;

        runtime.linkToRealMatrixRegister(REGISTER_X, &matrix);
        support.multiplyRealMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_Y), &matrix);
    } else {
        support.elementwiseRealRema(&mulRealReal);
    }
}

pub export fn mulRemaCplx() linksection(runtime.code_section) callconv(.c) void {
    runtime.convertReal34MatrixRegisterToComplex34MatrixRegister(REGISTER_Y, REGISTER_Y);
    if (runtime.lastErrorCode != 0) {
        return;
    }
    mulCxmaCplx();
}

pub export fn mulCplxRema() linksection(runtime.code_section) callconv(.c) void {
    runtime.convertReal34MatrixRegisterToComplex34MatrixRegister(REGISTER_X, REGISTER_X);
    if (runtime.lastErrorCode != 0) {
        return;
    }
    mulCplxCxma();
}

// ===== complex34 matrix × ... =====

pub export fn mulCxmaCxma() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.complex34Matrix_t = undefined;
    var x: runtime.complex34Matrix_t = undefined;
    var res: runtime.complex34Matrix_t = undefined;

    runtime.linkToComplexMatrixRegister(REGISTER_Y, &y);
    runtime.linkToComplexMatrixRegister(REGISTER_X, &x);

    support.multiplyComplexMatrices(&y, &x, &res);
    if (abi.matrixHasElements(&res)) {
        runtime.convertComplex34MatrixToComplex34MatrixRegister(&res, REGISTER_X);
        runtime.complexMatrixFree(&res);
    } else {
        runtime.displayCalcErrorMessage(support.ERROR_MATRIX_MISMATCH, ERR_REGISTER_LINE);
        var message_buffer: [196]u8 = undefined;
        const message = bufPrintZ(
            &message_buffer,
            "cannot multiply {d}" ++ support.STD_CROSS ++ "{d}-matrix and {d}" ++ support.STD_CROSS ++ "{d}-matrix",
            .{ @as(u16, y.header.matrixRows), @as(u16, y.header.matrixColumns), @as(u16, x.header.matrixRows), @as(u16, x.header.matrixColumns) },
        );
        runtime.moreInfoOnError("In function mulCxmaCxma:", message, null, null);
    }
}

pub export fn mulCxmaShoI() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_X, REGISTER_X);
    mulCxmaReal();
}

pub export fn mulShoICxma() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
    mulRealCxma();
}

pub export fn mulCxmaReal() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.getRegisterAngularMode(REGISTER_X) == runtime.amNone) {
        var matrix: runtime.complex34Matrix_t = undefined;
        var zero34: runtime.real34_t = undefined;

        _ = support.decQuadZero(&zero34);
        runtime.linkToComplexMatrixRegister(REGISTER_Y, &matrix);
        support.multiplyComplexMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_X), &zero34, &matrix);
        runtime.convertComplex34MatrixToComplex34MatrixRegister(&matrix, REGISTER_X);
    } else {
        support.elementwiseCxmaReal(&mulCplxReal);
    }
}

pub export fn mulRealCxma() linksection(runtime.code_section) callconv(.c) void {
    if (runtime.getRegisterAngularMode(REGISTER_Y) == runtime.amNone) {
        var matrix: runtime.complex34Matrix_t = undefined;
        var zero34: runtime.real34_t = undefined;

        _ = support.decQuadZero(&zero34);
        runtime.linkToComplexMatrixRegister(REGISTER_X, &matrix);
        support.multiplyComplexMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_Y), &zero34, &matrix);
    } else {
        support.elementwiseRealCxma(&mulRealCplx);
    }
}

pub export fn mulCxmaCplx() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.complex34Matrix_t = undefined;

    runtime.linkToComplexMatrixRegister(REGISTER_Y, &matrix);
    support.multiplyComplexMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_X), runtime.registerImag34Ptr(REGISTER_X), &matrix);
    runtime.convertComplex34MatrixToComplex34MatrixRegister(&matrix, REGISTER_X);
}

pub export fn mulCplxCxma() linksection(runtime.code_section) callconv(.c) void {
    var matrix: runtime.complex34Matrix_t = undefined;

    runtime.linkToComplexMatrixRegister(REGISTER_X, &matrix);
    support.multiplyComplexMatrix(&matrix, runtime.registerReal34Ptr(REGISTER_Y), runtime.registerImag34Ptr(REGISTER_Y), &matrix);
}

// ===== short integer × ... =====

pub export fn mulShoIShoI() linksection(runtime.code_section) callconv(.c) void {
    runtime.setRegisterTag(REGISTER_X, runtime.getRegisterTag(REGISTER_Y));
    const x_data = runtime.registerShortIntegerPtr(REGISTER_X);
    const y_data = runtime.registerShortIntegerPtr(REGISTER_Y);
    x_data.* = runtime.WP34S_intMultiply(y_data.*, x_data.*);
}

pub export fn mulShoIReal() linksection(runtime.code_section) callconv(.c) void {
    const x_angular_mode = runtime.getRegisterAngularMode(REGISTER_X);

    if (x_angular_mode == runtime.amNone) {
        support.convertShortIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X));
    } else {
        var y: runtime.real_t = undefined;
        var x: runtime.real_t = undefined;

        runtime.convertShortIntegerRegisterToReal(REGISTER_Y, &y, &runtime.ctxtReal39);
        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
        runtime.convertAngleFromTo(&x, x_angular_mode, runtime.currentAngularMode, &runtime.ctxtReal39);
        runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
        runtime.convertRealToReal34ResultRegister(&x, REGISTER_X);
        runtime.setRegisterAngularMode(REGISTER_X, runtime.currentAngularMode);
    }
}

pub export fn mulRealShoI() linksection(runtime.code_section) callconv(.c) void {
    const y_angular_mode = runtime.getRegisterAngularMode(REGISTER_Y);

    if (y_angular_mode == runtime.amNone) {
        support.convertShortIntegerRegisterToReal34Register(REGISTER_X, REGISTER_X);
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X));
    } else {
        var y: runtime.real_t = undefined;
        var x: runtime.real_t = undefined;

        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
        runtime.convertShortIntegerRegisterToReal(REGISTER_X, &x, &runtime.ctxtReal39);
        _ = runtime.reallocateRegister(REGISTER_X, runtime.dtReal34, 0, @intCast(runtime.amNone));
        runtime.convertAngleFromTo(&y, y_angular_mode, runtime.currentAngularMode, &runtime.ctxtReal39);
        runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);
        runtime.convertRealToReal34ResultRegister(&x, REGISTER_X);
        runtime.setRegisterAngularMode(REGISTER_X, runtime.currentAngularMode);
    }
}

pub export fn mulShoICplx() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X)); // real part
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerImag34Ptr(REGISTER_X), runtime.registerImag34Ptr(REGISTER_X)); // imaginary part
}

pub export fn mulCplxShoI() linksection(runtime.code_section) callconv(.c) void {
    support.convertShortIntegerRegisterToReal34Register(REGISTER_X, REGISTER_X);
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_Y)); // real part
    runtime.real34Multiply(runtime.registerImag34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerImag34Ptr(REGISTER_Y)); // imaginary part
    runtime.convertReal34ToComplex34Register(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerImag34Ptr(REGISTER_Y), REGISTER_X);
}

// ===== real34 × ... =====

pub export fn mulRealReal() linksection(runtime.code_section) callconv(.c) void {
    const y_angular_mode = runtime.getRegisterAngularMode(REGISTER_Y);
    const x_angular_mode = runtime.getRegisterAngularMode(REGISTER_X);

    if (y_angular_mode == runtime.amNone and x_angular_mode == runtime.amNone) { // Neither is an angle
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X));
    } else if (y_angular_mode != runtime.amNone and x_angular_mode != runtime.amNone) { // Both are angles
        runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X));
        runtime.setRegisterAngularMode(REGISTER_X, runtime.amNone);
    } else { // One and only one is an angle
        var y: runtime.real_t = undefined;
        var x: runtime.real_t = undefined;

        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y);
        runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x);
        runtime.realMultiply(&y, &x, &x, &runtime.ctxtReal39);

        runtime.convertAngleFromTo(&x, if (y_angular_mode != runtime.amNone) y_angular_mode else x_angular_mode, runtime.currentAngularMode, &runtime.ctxtReal39);

        runtime.convertRealToReal34ResultRegister(&x, REGISTER_X);
        runtime.setRegisterAngularMode(REGISTER_X, runtime.currentAngularMode);
    }
}

pub export fn mulRealCplx() linksection(runtime.code_section) callconv(.c) void {
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_X)); // real part
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerImag34Ptr(REGISTER_X), runtime.registerImag34Ptr(REGISTER_X)); // imaginary part
}

pub export fn mulCplxReal() linksection(runtime.code_section) callconv(.c) void {
    runtime.real34Multiply(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerReal34Ptr(REGISTER_Y)); // real part
    runtime.real34Multiply(runtime.registerImag34Ptr(REGISTER_Y), runtime.registerReal34Ptr(REGISTER_X), runtime.registerImag34Ptr(REGISTER_Y)); // imaginary part
    runtime.convertReal34ToComplex34Register(runtime.registerReal34Ptr(REGISTER_Y), runtime.registerImag34Ptr(REGISTER_Y), REGISTER_X); // imaginary part
}

// ===== complex34 × ... =====

pub export fn mulCplxCplx() linksection(runtime.code_section) callconv(.c) void {
    var y: runtime.cplx_t = undefined;
    var x: runtime.cplx_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_Y), &y.Real);
    runtime.real34ToReal(runtime.registerImag34Ptr(REGISTER_Y), &y.Imag);
    runtime.real34ToReal(runtime.registerReal34Ptr(REGISTER_X), &x.Real);
    runtime.real34ToReal(runtime.registerImag34Ptr(REGISTER_X), &x.Imag);

    mulComplexComplex(&y, &x, &x, &runtime.ctxtReal39);

    runtime.convertComplexToResultRegister(&x, REGISTER_X);
}
