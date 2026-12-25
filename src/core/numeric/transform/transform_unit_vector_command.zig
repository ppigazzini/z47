// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi = @import("abi");
const build_options = @import("math_command_wrappers_build_options");
const runtime = @import("../command_wrappers/runtime.zig");
const unit_hooks = @import("../units/unit_hooks.zig");

const no_register = @as(runtime.calcRegister_t, -1);

fn realMatrixElementCount(matrix: *const runtime.real34Matrix_t) usize {
    return @as(usize, matrix.header.matrixRows) * @as(usize, matrix.header.matrixColumns);
}

fn complexMatrixElementCount(matrix: *const runtime.complex34Matrix_t) usize {
    return @as(usize, matrix.header.matrixRows) * @as(usize, matrix.header.matrixColumns);
}

fn realMatrixElementPtr(matrix: *runtime.real34Matrix_t, index: usize) *runtime.real34_t {
    if (build_options.use_fake_wp34s_model) {
        return &matrix.matrixElements[index];
    }

    return &abi.matrixRealElems(matrix)[index];
}

fn complexMatrixElementPtr(matrix: *runtime.complex34Matrix_t, index: usize) *runtime.complex34_t {
    if (build_options.use_fake_wp34s_model) {
        return &matrix.matrixElements[index];
    }

    return &abi.matrixComplexElems(matrix)[index];
}

fn complexMatrixRealPtr(matrix: *runtime.complex34Matrix_t, index: usize) *runtime.real34_t {
    return &complexMatrixElementPtr(matrix, index).real;
}

fn complexMatrixImagPtr(matrix: *runtime.complex34Matrix_t, index: usize) *runtime.real34_t {
    return &complexMatrixElementPtr(matrix, index).imag;
}

fn unitVectorError() void {
    runtime.displayCalcErrorMessage(runtime.ERROR_INVALID_DATA_TYPE_FOR_OP, runtime.ERR_REGISTER_LINE);
    if (runtime.extra_info_on_calc_error) {
        // ERROR_MESSAGE_LENGTH is 512 (defines.h); upstream formats this hint
        // into the shared errorMessage buffer of that size, so no data-type
        // name can truncate it.
        var message_buffer: [512]u8 = undefined;
        const type_name = std.mem.span(runtime.getRegisterDataTypeName(runtime.REGISTER_X, true, false));
        const message = runtime.bufPrintZ(&message_buffer, "cannot calculate the unit vector of {s}", .{type_name}) catch "";
        runtime.moreInfoOnError("In function fnUnitVector:", message, null, null);
    }
}

fn unitVectorComplex() void {
    var norm: runtime.real_t = undefined;
    var x: runtime.cplx_t = undefined;

    runtime.real34ToReal(runtime.registerReal34Ptr(runtime.REGISTER_X), &x.Real);
    runtime.real34ToReal(runtime.registerImag34Ptr(runtime.REGISTER_X), &x.Imag);

    runtime.realMultiply(&x.Real, &x.Real, &norm, &runtime.ctxtReal39);
    runtime.realFMA(&x.Imag, &x.Imag, &norm, &norm, &runtime.ctxtReal39);
    runtime.realSquareRoot(&norm, &norm, &runtime.ctxtReal39);
    runtime.realDivide(&x.Real, &norm, &x.Real, &runtime.ctxtReal39);
    runtime.realDivide(&x.Imag, &norm, &x.Imag, &runtime.ctxtReal39);
    runtime.convertComplexToResultRegister(&x, runtime.REGISTER_X);
}

// linkTo*MatrixRegister aliases the register's own storage, so both workers below
// edit it in place and unitVector.c's unitVectorRema and unitVectorCxma end at
// their loops. No write-back: convert*MatrixTo*MatrixRegister sets the header's
// mtag to amNone (matrix.c), which DESTROYS the angular mode a polar vector
// carries -- c43 leaves it standing.
fn unitVectorRema() void {
    var matrix: runtime.real34Matrix_t = undefined;
    var element: runtime.real_t = undefined;
    var sum: runtime.real_t = undefined;

    runtime.linkToRealMatrixRegister(runtime.REGISTER_X, &matrix);
    runtime.realSetZero(&sum);

    const count = realMatrixElementCount(&matrix);

    for (0..count) |index| {
        runtime.real34ToReal(realMatrixElementPtr(&matrix, index), &element);
        runtime.realMultiply(&element, &element, &element, &runtime.ctxtReal39);
        runtime.realAdd(&sum, &element, &sum, &runtime.ctxtReal39);
    }

    runtime.realSquareRoot(&sum, &sum, &runtime.ctxtReal39);

    for (0..count) |index| {
        runtime.real34ToReal(realMatrixElementPtr(&matrix, index), &element);
        runtime.realDivide(&element, &sum, &element, &runtime.ctxtReal39);
        runtime.realToReal34(&element, realMatrixElementPtr(&matrix, index));
    }
}

fn unitVectorCxma() void {
    var matrix: runtime.complex34Matrix_t = undefined;
    var elem: runtime.cplx_t = undefined;
    var sum: runtime.cplx_t = undefined;

    runtime.linkToComplexMatrixRegister(runtime.REGISTER_X, &matrix);
    runtime.realSetZero(&sum.Real);

    const count = complexMatrixElementCount(&matrix);

    for (0..count) |index| {
        runtime.real34ToReal(complexMatrixRealPtr(&matrix, index), &elem.Real);
        runtime.realMultiply(&elem.Real, &elem.Real, &elem.Real, &runtime.ctxtReal39);
        runtime.realAdd(&sum.Real, &elem.Real, &sum.Real, &runtime.ctxtReal39);
        runtime.real34ToReal(complexMatrixImagPtr(&matrix, index), &elem.Imag);
        runtime.realMultiply(&elem.Imag, &elem.Imag, &elem.Imag, &runtime.ctxtReal39);
        runtime.realAdd(&sum.Real, &elem.Imag, &sum.Real, &runtime.ctxtReal39);
    }
    runtime.realSquareRoot(&sum.Real, &sum.Real, &runtime.ctxtReal39);
    runtime.realSetZero(&sum.Imag);

    // The norm is real, so a finite element divides part by part; a special
    // element or norm goes through the complex division for its special results.
    for (0..count) |index| {
        runtime.real34ToReal(complexMatrixRealPtr(&matrix, index), &elem.Real);
        runtime.real34ToReal(complexMatrixImagPtr(&matrix, index), &elem.Imag);
        if (runtime.realIsSpecial(&elem.Real) or runtime.realIsSpecial(&elem.Imag) or runtime.realIsSpecial(&sum.Real)) {
            runtime.divComplexComplex(&elem, &sum, &elem, &runtime.ctxtReal39);
        } else {
            runtime.realDivide(&elem.Real, &sum.Real, &elem.Real, &runtime.ctxtReal39);
            runtime.realDivide(&elem.Imag, &sum.Real, &elem.Imag, &runtime.ctxtReal39);
        }
        runtime.realToReal34(&elem.Real, complexMatrixRealPtr(&matrix, index));
        runtime.realToReal34(&elem.Imag, complexMatrixImagPtr(&matrix, index));
    }
}

pub fn unitVector(unused_but_mandatory_parameter: u16) void {
    _ = unused_but_mandatory_parameter;

    if (!runtime.saveLastX()) {
        return;
    }

    if (unit_hooks.blocksX()) return;
    switch (runtime.getRegisterDataType(runtime.REGISTER_X)) {
        runtime.dtComplex34 => unitVectorComplex(),
        runtime.dtReal34Matrix => unitVectorRema(),
        runtime.dtComplex34Matrix => unitVectorCxma(),
        else => unitVectorError(),
    }

    runtime.adjustResult(runtime.REGISTER_X, false, true, runtime.REGISTER_X, no_register, no_register);
}
