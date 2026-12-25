// SPDX-License-Identifier: GPL-3.0-only
const runtime = @import("command_wrappers/runtime.zig");

const real_t = runtime.real_t;
const cplx_t = runtime.cplx_t;
const realContext_t = runtime.realContext_t;

fn copyReal(destination: *real_t, source: *const real_t) void {
    destination.* = source.*;
}

/// ln z in the caller's context: the polar magnitude and angle land in ln, and
/// the magnitude is replaced by its logarithm in place.
pub fn lnComplex(
    z: *const cplx_t,
    ln: *cplx_t,
    real_context: *realContext_t,
) void {
    if (runtime.realIsZero(&z.Real) and runtime.realIsZero(&z.Imag)) {
        copyReal(&ln.Real, runtime.z47_math_wrappers_const_minus_infinity());
        runtime.realSetZero(&ln.Imag);
        return;
    }

    runtime.realRectangularToPolar(z, ln.mag(), ln.arg(), real_context);
    runtime.WP34S_Ln(ln.mag(), &ln.Real, real_context);
}

/// ln z for a result register: 39 digits, except that a modulus between 1/2
/// and 2 takes ln(1 + (|z|^2 - 1)) / 2 at 75 digits, where the direct logarithm
/// of a modulus near one loses the digits the subtraction cancels.
pub fn lnComplexDirect(z: *const cplx_t, ln: *cplx_t) void {
    var w: cplx_t = undefined;

    copyReal(&w.Real, &z.Real);
    copyReal(&w.Imag, &z.Imag);
    runtime.realRectangularToPolar(&w, ln.mag(), ln.arg(), &runtime.ctxtReal39);
    if (runtime.realCompareGreaterThan(ln.mag(), runtime.z47_math_wrappers_const_1on2()) and runtime.realCompareLessThan(ln.mag(), runtime.z47_math_wrappers_const_2())) {
        var near_unit_context: realContext_t = runtime.ctxtReal75;
        if (runtime.realCompareAbsLessThan(&w.Real, &w.Imag)) {
            runtime.realSubtract(&w.Imag, runtime.z47_math_wrappers_const_1(), &ln.Real, &near_unit_context);
            runtime.realAdd(&w.Imag, runtime.z47_math_wrappers_const_1(), &w.Imag, &near_unit_context);
            runtime.realMultiply(&ln.Real, &w.Imag, &ln.Real, &near_unit_context);
            runtime.realFMA(&w.Real, &w.Real, &ln.Real, &ln.Real, &near_unit_context);
        } else {
            runtime.realSubtract(&w.Real, runtime.z47_math_wrappers_const_1(), &ln.Real, &near_unit_context);
            runtime.realAdd(&w.Real, runtime.z47_math_wrappers_const_1(), &w.Real, &near_unit_context);
            runtime.realMultiply(&ln.Real, &w.Real, &ln.Real, &near_unit_context);
            runtime.realFMA(&w.Imag, &w.Imag, &ln.Real, &ln.Real, &near_unit_context);
        }
        runtime.WP34S_Ln1P(&ln.Real, &ln.Real, &near_unit_context);
        runtime.realMultiply(&ln.Real, runtime.z47_math_wrappers_const_1on2(), &ln.Real, &near_unit_context);
    } else {
        runtime.WP34S_Ln(ln.mag(), &ln.Real, &runtime.ctxtReal39);
    }
}
