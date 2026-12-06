// SPDX-License-Identifier: GPL-3.0-only
//
// WP34S forward-circular functions (reduceAngleToRange + the Cvt2RadSinCosTan /
// SinCosTanTaylor sin/cos/tan Taylor engine) behind wp34s.zig (the
// inverse-circular half is in trig/wp34s_atan.zig). The shared low-level
// helpers -- offset-bearing constant accessors, real primitives, BigReal,
// formatEminusD, and the two mod functions this half reaches (mod2Pi /
// WP34S_Mod) -- stay single-sourced in the owner and are aliased
// here via a benign circular import. The owner keeps three thin pub-export C-ABI
// wrappers and delegates; the four WP34S trig oracles gate byte-exactness.
// Transcription is verbatim (the three exported entry points drop their C-ABI
// qualifiers to become the plain pub fns the wrappers call).

const owner = @import("wp34s.zig");
const runtime = @import("../command_wrappers/runtime.zig");
// The 1071 digit Taylor polls the exit key on firmware only (!PC_BUILD); the host
// runs that loop to completion.
const is_dmcp_build = @import("builtin").target.os.tag == .freestanding;
const BigReal = owner.BigReal;
const ERROR_SOLVER_ABORT = owner.ERROR_SOLVER_ABORT;
const NIM_REGISTER_LINE = owner.NIM_REGISTER_LINE;
const REGISTER_T = owner.REGISTER_T;
const TaylorIterationMax = owner.TaylorIterationMax;
const WP34S_Mod = owner.WP34S_Mod;
const amDMS = owner.amDMS;
const amDegree = owner.amDegree;
const amGrad = owner.amGrad;
const amMultPi = owner.amMultPi;
const amRadian = owner.amRadian;
const angularMode_t = owner.angularMode_t;
const checkHalfSec = owner.checkHalfSec;
const const1071_pi = owner.const1071_pi;
const const1071_piOn2 = owner.const1071_piOn2;
const const1071_piOn4 = owner.const1071_piOn4;
const const39_root2on2 = owner.const39_root2on2;
const const75_pi = owner.const75_pi;
const const75_piOn2 = owner.const75_piOn2;
const const75_piOn4 = owner.const75_piOn4;
const const_0 = owner.const_0;
const const_1 = owner.const_1;
const const_100 = owner.const_100;
const const_180 = owner.const_180;
const const_1on2 = owner.const_1on2;
const const_1on4 = owner.const_1on4;
const const_2 = owner.const_2;
const const_30 = owner.const_30;
const const_200 = owner.const_200;
const const_360 = owner.const_360;
const const_400 = owner.const_400;
const const_45 = owner.const_45;
const const_50 = owner.const_50;
const const_90 = owner.const_90;
const convertAngleFromTo = owner.convertAngleFromTo;
const displayCalcErrorMessage = owner.displayCalcErrorMessage;
const exitKeyWaiting = owner.exitKeyWaiting;
const formatEminusD = owner.formatEminusD;
const halfSec_clearT = owner.halfSec_clearT;
const halfSec_clearZ = owner.halfSec_clearZ;
const halfSec_disp = owner.halfSec_disp;
const halfSec_force = owner.halfSec_force;
const halfSec_timed = owner.halfSec_timed;
const math_comparison_reals = owner.math_comparison_reals;
const maxI32 = owner.maxI32;
const mod2Pi = owner.mod2Pi;
const progressHalfSecUpdate_Integer = owner.progressHalfSecUpdate_Integer;
const realAdd = owner.realAdd;
const realChangeSign = owner.realChangeSign;
const realCompare = owner.realCompare;
const realContext_t = owner.realContext_t;
const realCopy = owner.realCopy;
const realCopyAbs = owner.realCopyAbs;
const realDivide = owner.realDivide;
const realGetExponent = owner.realGetExponent;
const realIsNaN = owner.realIsNaN;
const realIsNegative = owner.realIsNegative;
const realIsZero = owner.realIsZero;
const realMultiply = owner.realMultiply;
const realPlus = owner.realPlus;
const realSetNaN = owner.realSetNaN;
const realSetNegativeSign = owner.realSetNegativeSign;
const realSetOne = owner.realSetOne;
const realSetPositiveSign = owner.realSetPositiveSign;
const realSubtract = owner.realSubtract;
const realSquareRoot = owner.realSquareRoot;
const realSetZero = owner.realSetZero;
const realIsSpecial = owner.realIsSpecial;
const uInt32ToReal = owner.uInt32ToReal;
const xfn = @import("xfn.zig");
const realDivideRemainder = owner.realDivideRemainder;
const radianReduction2Pi = owner.radianReduction2Pi;
const mallocBigReal = owner.mallocBigReal;
const freeBigReal = owner.freeBigReal;
const const_4 = owner.const_4;
const const_8 = owner.const_8;
const real_t = owner.real_t;
const stringToReal = owner.stringToReal;

// ===========================================================================
// reduceAngleToRange
// ===========================================================================
pub fn reduceAngleToRange(
    angle: *real_t,
    angle45: *(*const real_t),
    angle90: *(*const real_t),
    angle180: *(*const real_t),
    angularMode: *angularMode_t,
    savedContextDigits: i32,
    realContext: *realContext_t,
) void {
    switch (angularMode.*) {
        amRadian => {
            if (savedContextDigits >= 1071) {
                angle45.* = const1071_piOn4();
                angle90.* = const1071_piOn2();
                angle180.* = const1071_pi();
            } else {
                angle45.* = const75_piOn4();
                angle90.* = const75_piOn2();
                angle180.* = const75_pi();
            }
            mod2Pi(angle, angle, realContext); // mod(angle, 2pi) --> angle
        },
        amMultPi => {
            angle45.* = const_1on4();
            angle90.* = const_1on2();
            angle180.* = const_1();
            WP34S_Mod(angle, const_2(), angle, realContext); // mod(angle, 2) --> angle
        },
        amGrad => {
            angle45.* = const_50();
            angle90.* = const_100();
            angle180.* = const_200();
            WP34S_Mod(angle, const_400(), angle, realContext); // mod(angle, 400g) --> angle
        },
        amDegree, amDMS => {
            angle45.* = const_45();
            angle90.* = const_90();
            angle180.* = const_180();
            WP34S_Mod(angle, const_360(), angle, realContext); // mod(angle, 360) --> angle
            angularMode.* = amDegree;
        },
        else => {},
    }
}

// ===========================================================================
// reduceRadianToFirstOctant (static)
// ===========================================================================
// The radian reduction runs at a width that covers the 1001-digit input cap: the
// DM42 reduces with the 2139-digit 2pi, since the 12321-digit one NaNs on the
// DM42 decNumber at that context; every other target takes the wider one.
const radian_reduction_digits: u32 = if (runtime.wp34s_mod_small_buffers) 2139 else 12321;

// Reduces a nonnegative radian angle to the first octant without shortening it
// before the quadrant subtraction: the remainder modulo 2pi is taken at the full
// reduction width, four times it names the quadrant, its upper half is folded,
// and only the final division by eight rounds to the caller's context. The
// working real comes off the heap; without one the angle becomes NaN.
fn reduceRadianToFirstOctant(angle: *real_t, sinNeg: *bool, cosNeg: *bool, swap: *bool, realContext: *realContext_t) void {
    const work_buffer = mallocBigReal(radian_reduction_digits);
    defer freeBigReal(work_buffer);
    var c: realContext_t = realContext.*;
    var quadrant: u32 = 0;

    const work = work_buffer orelse {
        displayCalcErrorMessage(runtime.ERROR_RAM_FULL, runtime.ERR_REGISTER_LINE);
        realSetNaN(angle);
        return;
    };
    const two_pi = radianReduction2Pi();

    c.digits = @intCast(radian_reduction_digits);
    realDivideRemainder(angle, two_pi, work, &c);
    if (realIsNaN(work)) {
        realCopy(work, angle);
        return;
    }

    // Four times the remainder identifies its quadrant without shortening a value close to a multiple of pi/2.
    realMultiply(work, const_4(), work, &c);
    while (math_comparison_reals.realCompareGreaterEqual(work, two_pi)) {
        realSubtract(work, two_pi, work, &c);
        quadrant += 1;
    }

    switch (quadrant) {
        1 => {
            swap.* = !swap.*;
            cosNeg.* = !cosNeg.*;
        },
        2 => {
            sinNeg.* = !sinNeg.*;
            cosNeg.* = !cosNeg.*;
        },
        3 => {
            swap.* = !swap.*;
            sinNeg.* = !sinNeg.*;
        },
        else => {},
    }

    // The value is now four times an angle in [0, pi/2). Fold its upper half before shortening it.
    realMultiply(work, const_2(), work, &c);
    if (math_comparison_reals.realCompareGreaterThan(work, two_pi)) {
        realSubtract(work, two_pi, work, &c);
        realSubtract(two_pi, work, work, &c);
        swap.* = !swap.*;
    }
    realDivide(work, const_8(), angle, realContext);
}

// ===========================================================================
// doWP34S_SinCosTanTaylor (static)
// ===========================================================================
fn doWP34S_SinCosTanTaylor(
    angle: *real_t,
    sinNeg: *bool,
    cosNeg: *bool,
    swap: *bool,
    sinOut: ?*real_t,
    cosOut: ?*real_t,
    tanOut: ?*real_t,
    angularMode_arg: angularMode_t,
    savedContextDigits: i32,
    realContext: *realContext_t,
) void {
    var angularMode = angularMode_arg;
    var angle45: *const real_t = const_0();
    var angle90: *const real_t = const_0();
    var angle180: *const real_t = const_0();

    // sin(-x) = -sin(x), cos(-x) = cos(x)
    if (realIsNegative(angle)) {
        sinNeg.* = true;
        realSetPositiveSign(angle);
    }

    if (angularMode == amRadian) {
        reduceRadianToFirstOctant(angle, sinNeg, cosNeg, swap, realContext);
    } else {
        reduceAngleToRange(angle, &angle45, &angle90, &angle180, &angularMode, savedContextDigits, realContext);
    }

    // The quadrant folds below are for the units reduceAngleToRange returns in
    // [0, 360); a radian angle already arrives in the first octant.
    // sin(180+x) = -sin(x), cos(180+x) = -cos(x)
    if (angularMode != amRadian and math_comparison_reals.realCompareGreaterEqual(angle, angle180)) { // angle >= 180
        realSubtract(angle, angle180, angle, realContext); // angle - 180 --> angle
        sinNeg.* = !(sinNeg.*);
        cosNeg.* = !(cosNeg.*);
    }

    // sin(90+x) = cos(x), cos(90+x) = -sin(x)
    if (angularMode != amRadian and math_comparison_reals.realCompareGreaterEqual(angle, angle90)) { // angle >= 90
        realSubtract(angle, angle90, angle, realContext); // angle - 90 --> angle
        swap.* = true;
        cosNeg.* = !(cosNeg.*);
    }

    // sin(90-x) = cos(x), cos(90-x) = sin(x)
    if (angularMode != amRadian and math_comparison_reals.realCompareEqual(angle, angle45)) { // angle == 45
        if (savedContextDigits <= 39) {
            if (sinOut) |s| {
                realCopy(const39_root2on2(), s);
            }
            if (cosOut) |c| {
                realCopy(const39_root2on2(), c);
            }
        } else {
            realSquareRoot(const_1on2(), angle, realContext);
            if (sinOut) |s| {
                realCopy(angle, s);
            }
            if (cosOut) |c| {
                realCopy(angle, c);
            }
        }
        if (tanOut) |t| {
            realSetOne(t);
        }
    } else { // angle < 90
        if (angularMode != amRadian and math_comparison_reals.realCompareGreaterThan(angle, angle45)) { // angle > 45
            realSubtract(angle90, angle, angle, realContext); // 90 - angle --> angle
            swap.* = !(swap.*);
        }
        const angle30 = (angularMode == amDegree and math_comparison_reals.realCompareEqual(angle, const_30())); // exactly 30 degrees: its sine is 1/2
        if (angularMode != amRadian) {
            convertAngleFromTo(angle, angularMode, amRadian, realContext);
        }
        // The Taylor series runs at 51 digits for a caller that asked for 51 or fewer.
        if (savedContextDigits <= 51) {
            realContext.digits = 51;
        }
        if (runtime.option_xfn_1000 and savedContextDigits >= 1071) {
            C47_WP34S_SinCosTanTaylor_temp1071(angle, swap.*, if (swap.*) cosOut else sinOut, if (swap.*) sinOut else cosOut, tanOut, realContext);
        } else {
            C47_WP34S_SinCosTanTaylor_temp75(angle, swap.*, if (swap.*) cosOut else sinOut, if (swap.*) sinOut else cosOut, tanOut, realContext);
        }
        if (angle30) {
            if (if (swap.*) cosOut else sinOut) |sinOfAngle| {
                realCopy(const_1on2(), sinOfAngle);
            }
        }
    }

    realContext.digits = savedContextDigits;

    if (sinOut) |s| {
        if (sinNeg.*) {
            realSetNegativeSign(s);
            if (tanOut) |t| {
                realSetNegativeSign(t);
            }
        }
        if (realIsZero(s)) {
            realSetPositiveSign(s);
            if (tanOut) |t| {
                realSetPositiveSign(t);
            }
        }
        realPlus(s, s, realContext);
    }

    if (cosOut) |c| {
        if (cosNeg.*) {
            realSetNegativeSign(c);
            if (tanOut) |t| {
                realChangeSign(t);
            }
        }
        if (realIsZero(c)) {
            realSetPositiveSign(c);
        }
        realPlus(c, c, realContext);
    }

    // No cosOut guard, as the C has none: realIsZero dereferences it whatever
    // tanOut is, so a caller asking for a tangent without a cosine faults.
    if (tanOut != null and realIsZero(cosOut.?)) {
        realSetPositiveSign(tanOut.?);
        realPlus(tanOut.?, tanOut.?, realContext);
    }
}

// ===========================================================================
// C47_WP34S_Cvt2RadSinCosTan_75_helper (static)
// ===========================================================================
fn C47_WP34S_Cvt2RadSinCosTan_75_helper(an: *const real_t, angularMode: angularMode_t, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    var sinNeg: bool = false;
    var cosNeg: bool = false;
    var swap: bool = false;
    var angle: real_t = undefined;
    // The reduction and the series run on a copy of the caller's context, at 75
    // digits; the results are rounded back to the caller's digits at the end.
    var c: realContext_t = realContext.*;

    if (realIsNaN(an)) {
        if (sinOut) |s| realSetNaN(s);
        if (cosOut) |co| realSetNaN(co);
        if (tanOut) |t| realSetNaN(t);
        return;
    }

    realCopy(an, &angle);

    const savedContextDigits = c.digits;

    c.digits = 75;

    doWP34S_SinCosTanTaylor(&angle, &sinNeg, &cosNeg, &swap, sinOut, cosOut, tanOut, angularMode, savedContextDigits, &c);
}

// ===========================================================================
// doTaylorIterations (static)
// ===========================================================================
fn doTaylorIterations(
    a: *const real_t,
    angle: *real_t,
    a2: *real_t,
    t: *real_t,
    j: *real_t,
    z: *real_t,
    sin: *real_t,
    cos: *real_t,
    sinOut: ?*real_t,
    cosOut: ?*real_t,
    epsilonOrCompare: *real_t,
    doEpsilon: bool,
    epsilonDigits: i32,
    realContext: *realContext_t,
) void {
    var tmpEpsilon: [16]u8 = undefined;
    var endSin: bool = (sinOut == null);
    var endCos: bool = (cosOut == null);

    if (doEpsilon) {
        stringToReal(formatEminusD(&tmpEpsilon, epsilonDigits), epsilonOrCompare, realContext);
    }
    realCopy(a, angle);
    realMultiply(angle, angle, a2, realContext);
    realSetOne(j);
    realSetOne(t);
    realSetOne(sin);
    realSetOne(cos);

    var i: i32 = 1;
    while (!(endSin and endCos) and i < TaylorIterationMax) : (i += 1) {
        realAdd(j, const_1(), j, realContext);
        realDivide(a2, j, z, realContext);
        realMultiply(t, z, t, realContext);
        realChangeSign(t);
        var tExp = realGetExponent(t);

        if (!endCos) {
            realCopy(cos, z);
            realAdd(cos, t, cos, realContext);
            if (doEpsilon) {
                realCopyAbs(t, z);
            } else {
                realCompare(cos, z, epsilonOrCompare, realContext);
            }
            endCos = (!doEpsilon and realIsZero(epsilonOrCompare)) or (doEpsilon and math_comparison_reals.realCompareLessThan(z, epsilonOrCompare));
        }

        realAdd(j, const_1(), j, realContext);
        realDivide(t, j, t, realContext);
        tExp = maxI32(tExp, realGetExponent(t));

        if (!endSin) {
            realCopy(sin, z);
            realAdd(sin, t, sin, realContext);
            if (doEpsilon) {
                realCopyAbs(t, z);
            } else {
                realCompare(sin, z, epsilonOrCompare, realContext);
            }
            endSin = (!doEpsilon and realIsZero(epsilonOrCompare)) or (doEpsilon and math_comparison_reals.realCompareLessThan(z, epsilonOrCompare));
        }

        if (owner.explicitTaylorIterVisibilitySelection and checkHalfSec()) {
            var ss: [41]u8 = undefined; // hard limit to what the screen shows
            const text = runtime.bufPrintZ(&ss, "Taylor Iter: {d}/{d}; Dig: {d}/", .{ i, TaylorIterationMax, -@as(i16, @truncate(tExp)) }) catch unreachable;
            _ = progressHalfSecUpdate_Integer(halfSec_timed, text.ptr, epsilonDigits, halfSec_clearZ, halfSec_clearT, halfSec_disp);
        }
        if (exitKeyWaiting()) {
            _ = progressHalfSecUpdate_Integer(halfSec_force + 1, "Interrupted Iter:", i, halfSec_clearZ, halfSec_clearT, halfSec_disp);
            displayCalcErrorMessage(ERROR_SOLVER_ABORT, REGISTER_T);
            break;
        }
    }

    if (realIsZero(cos)) {
        realSetPositiveSign(cos);
    }
    if (realIsZero(sin)) {
        realSetPositiveSign(sin);
    }
    realMultiply(sin, angle, sin, realContext);
    owner.explicitTaylorIterVisibilitySelection = false;
}

// ===========================================================================
// C47_WP34S_SinCosTanTaylor_temp75
// ===========================================================================
pub fn C47_WP34S_SinCosTanTaylor_temp75(a: *const real_t, swap: bool, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    var doEpsilon: bool = false;
    var epsilonDigits: i32 = undefined;

    // The eight working reals come from the heap, not the frame: eight
    // decNumbers at 60 bytes is 480 of this function's 672 byte frame, and it
    // sits on the integrand path of a plotted integral. The 1071 digit twin
    // below is untouched. Mirrors upstream's REAL_T_ALLOC(name, 75) block --
    // REAL_SIZE_IN_BYTES(75) is @sizeOf(real_t), the 75-digit decNumber.
    const angle_p = runtime.mallocReal();
    const a2_p = runtime.mallocReal();
    const t_p = runtime.mallocReal();
    const j_p = runtime.mallocReal();
    const z_p = runtime.mallocReal();
    const sin_p = runtime.mallocReal();
    const cos_p = runtime.mallocReal();
    const epsilonOrCompare_p = runtime.mallocReal();
    defer {
        runtime.freeReal(angle_p);
        runtime.freeReal(a2_p);
        runtime.freeReal(t_p);
        runtime.freeReal(j_p);
        runtime.freeReal(z_p);
        runtime.freeReal(sin_p);
        runtime.freeReal(cos_p);
        runtime.freeReal(epsilonOrCompare_p);
    }
    if (angle_p == null or a2_p == null or t_p == null or j_p == null or
        z_p == null or sin_p == null or cos_p == null or epsilonOrCompare_p == null)
    {
        runtime.displayCalcErrorMessage(runtime.ERROR_RAM_FULL, runtime.ERR_REGISTER_LINE);
        return;
    }
    const angle = angle_p.?;
    const a2 = a2_p.?;
    const t = t_p.?;
    const j = j_p.?;
    const z = z_p.?;
    const sin = sin_p.?;
    const cos = cos_p.?;
    const epsilonOrCompare = epsilonOrCompare_p.?;

    const savedContextDigits = realContext.digits;

    if (realContext.digits > 51) {
        realContext.digits = 75;
        epsilonDigits = 72;
        doEpsilon = true;
    } else {
        realContext.digits = 51;
        epsilonDigits = 39;
        doEpsilon = false;
    }

    doTaylorIterations(a, angle, a2, t, j, z, sin, cos, sinOut, cosOut, epsilonOrCompare, doEpsilon, epsilonDigits, realContext);

    realContext.digits = savedContextDigits;

    if (sinOut) |s| {
        realPlus(sin, s, realContext);
    }

    if (cosOut) |c| {
        realPlus(cos, c, realContext);
    }

    if (tanOut) |tn| {
        if (sinOut == null or cosOut == null) {
            realSetNaN(tn);
        } else {
            if (swap) {
                realDivide(cos, sin, tn, realContext);
            } else {
                realDivide(sin, cos, tn, realContext);
            }
        }
    }
}

// ===========================================================================
// C47_WP34S_Cvt2RadSinCosTan_1071temp (static)
// ===========================================================================
fn C47_WP34S_Cvt2RadSinCosTan_1071_helper(an: *const real_t, angularMode: angularMode_t, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    var sinNeg: bool = false;
    var cosNeg: bool = false;
    var swap: bool = false;
    // One 1071-digit decNumber at 724 bytes, of this function's 752-byte frame.
    const angle_p = owner.mallocBigReal(1071);
    defer owner.freeBigReal(angle_p);
    const angle = angle_p orelse {
        runtime.displayCalcErrorMessage(runtime.ERROR_RAM_FULL, runtime.ERR_REGISTER_LINE);
        return;
    };

    if (realIsNaN(an)) {
        if (sinOut) |s| realSetNaN(s);
        if (cosOut) |c| realSetNaN(c);
        if (tanOut) |t| realSetNaN(t);
        return;
    }

    realCopy(an, angle);

    const savedContextDigits = realContext.digits;

    doWP34S_SinCosTanTaylor(angle, &sinNeg, &cosNeg, &swap, sinOut, cosOut, tanOut, angularMode, savedContextDigits, realContext);
}

// ===========================================================================
// C47_WP34S_Cvt2RadSinCosTan
// ===========================================================================
pub fn C47_WP34S_Cvt2RadSinCosTan(an: *const real_t, angularMode: angularMode_t, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    // wp34s.c wraps the 1071-digit arm and the helper it calls in
    // `#if defined(OPTION_XFN_1000)`, so without the option the dispatcher is an
    // unconditional 75-digit call. defines.h #undef's OPTION_XFN_1000 for every
    // DM42 build ("does not work on DM42, due to stack constraint").
    if (runtime.option_xfn_1000 and realContext.digits >= 1071) {
        C47_WP34S_Cvt2RadSinCosTan_1071_helper(an, angularMode, sinOut, cosOut, tanOut, realContext);
    } else {
        C47_WP34S_Cvt2RadSinCosTan_75_helper(an, angularMode, sinOut, cosOut, tanOut, realContext);
    }
}

// ===========================================================================
// C47_WP34S_SinCosTanTaylor_temp1071
// ===========================================================================
// Compiled only when OPTION_XFN_1000 is on (see runtime.option_xfn_1000). The
// `if (!option) return` head is a comptime-known branch, so with the option off
// the whole 1071-digit body is unreachable and dropped, which is what upstream's
// `#if defined(OPTION_XFN_1000)` around this function achieves.
// The context digits select this 1071 engine at the shared dispatch, so they are
// kept at 1071 and the working width is taken from xfnWorkingDigits(), the XSDIGS
// setting. Only XFN produces a 1071 digit context: a non-XFN sin, cos or tan
// arrives at 75 digits or fewer and takes the 75 digit Taylor, so the XSDIGS
// width narrows XFN alone. The long integer angle reduction is a WP34S_Mod
// elsewhere, not this Taylor.
fn C47_WP34S_SinCosTanTaylor_temp1071(a: *const real_t, swap: bool, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    if (comptime !runtime.option_xfn_1000) return;
    // The eight working reals come from the heap, not the frame: eight 1089-digit
    // decNumbers at 736 bytes each would be nearly all of this function's frame on
    // an arm build with OPTION_XFN_1000 forced on, and that frame is the stack
    // reason XFN 1000 is kept off the DM42.
    const angle_p = owner.mallocBigReal(1089);
    const a2_p = owner.mallocBigReal(1089);
    const t_p = owner.mallocBigReal(1089);
    const j_p = owner.mallocBigReal(1089);
    const z_p = owner.mallocBigReal(1089);
    const sin_p = owner.mallocBigReal(1089);
    const cos_p = owner.mallocBigReal(1089);
    const epsilon_p = owner.mallocBigReal(1089);
    defer {
        owner.freeBigReal(angle_p);
        owner.freeBigReal(a2_p);
        owner.freeBigReal(t_p);
        owner.freeBigReal(j_p);
        owner.freeBigReal(z_p);
        owner.freeBigReal(sin_p);
        owner.freeBigReal(cos_p);
        owner.freeBigReal(epsilon_p);
    }
    if (angle_p == null or a2_p == null or t_p == null or j_p == null or
        z_p == null or sin_p == null or cos_p == null or epsilon_p == null)
    {
        runtime.displayCalcErrorMessage(runtime.ERROR_RAM_FULL, runtime.ERR_REGISTER_LINE);
        return;
    }

    const angle = angle_p.?;
    const a2 = a2_p.?;
    const t = t_p.?;
    const j = j_p.?;
    const z = z_p.?;
    const sin = sin_p.?;
    const cos = cos_p.?;
    const epsilonOrCompare = epsilon_p.?;

    const workDigits: i32 = xfn.xfnWorkingDigits() + 15; // XFN-only wide Taylor at the XSDIGS working width plus 15 guard digits; default 1034 keeps the 1086 of 1071
    var workCtx: realContext_t = rampedContext(realContext, workDigits);
    var termCtx: realContext_t = workCtx;
    var halvings: i32 = 0;

    realCopy(a, angle);
    if (!realIsZero(angle) and !realIsSpecial(angle) and realGetExponent(angle) >= -3) {
        halvings = 10;
        uInt32ToReal(9765625, z); // 2^-10 = 9765625 * 10^-10
        z.exponent += -10;
        realMultiply(angle, z, angle, &workCtx);
    }

    const needSin = (sinOut != null) or (tanOut != null) or (halvings > 0);
    const needCos = (cosOut != null) or (tanOut != null) or (halvings > 0);

    if (realIsZero(angle)) {
        realSetZero(sin);
        realSetOne(cos);
    } else {
        realMultiply(angle, angle, a2, &workCtx);
        realChangeSign(a2);
        realSetOne(t);
        realSetOne(sin);
        realSetOne(cos);
        var endSin = !needSin;
        var endCos = !needCos;

        var m: u32 = 1;
        while (!(endSin and endCos) and m < @as(u32, @intCast(TaylorIterationMax))) : (m += 1) {
            const curExp: i32 = if (realIsZero(t)) -workDigits else realGetExponent(t);
            var td: i32 = workDigits + curExp + 8;
            if (td < 12) {
                td = 12;
            } else if (td > workDigits) {
                td = workDigits;
            }
            termCtx.digits = td;

            const cosDiv: u32 = (2 * m - 1) * (2 * m);
            uInt32ToReal(cosDiv, j);
            realMultiply(t, a2, t, &termCtx);
            realDivide(t, j, t, &termCtx);
            const tExp: i32 = if (realIsZero(t)) -(workDigits + 4) else realGetExponent(t);

            if (!endCos) {
                if (tExp < -workDigits - 1) {
                    endCos = true;
                } else {
                    realAdd(cos, t, cos, &workCtx);
                }
            }

            if (!endSin) {
                uInt32ToReal(2 * m + 1, j);
                realDivide(t, j, z, &termCtx);
                const zExp: i32 = if (realIsZero(z)) -(workDigits + 4) else realGetExponent(z);
                if (zExp < -workDigits - 1) {
                    endSin = true;
                } else {
                    realAdd(sin, z, sin, &workCtx);
                }
            }

            if (owner.explicitTaylorIterVisibilitySelection and checkHalfSec()) {
                var ss: [41]u8 = undefined; // hard limit to what the screen shows
                const text = runtime.bufPrintZ(&ss, "Taylor Iter: {d}/{d}; Dig: {d}/", .{ m, TaylorIterationMax, -tExp }) catch unreachable;
                _ = progressHalfSecUpdate_Integer(halfSec_timed, text.ptr, 1040, halfSec_clearZ, halfSec_clearT, halfSec_disp);
            }
            // Firmware only: the host build runs the Taylor loop to completion.
            if (comptime is_dmcp_build) {
                if (exitKeyWaiting()) {
                    _ = progressHalfSecUpdate_Integer(halfSec_force + 1, "Interrupted Iter:", @intCast(m), halfSec_clearZ, halfSec_clearT, halfSec_disp);
                    displayCalcErrorMessage(ERROR_SOLVER_ABORT, REGISTER_T);
                    break;
                }
            }
        }

        if (needSin) {
            realMultiply(sin, angle, sin, &workCtx);
        }
        var k: i32 = 0;
        while (k < halvings) : (k += 1) {
            realMultiply(sin, cos, z, &workCtx);
            realAdd(z, z, z, &workCtx);
            realMultiply(cos, cos, epsilonOrCompare, &workCtx);
            realMultiply(sin, sin, t, &workCtx);
            realSubtract(epsilonOrCompare, t, cos, &workCtx);
            realCopy(z, sin);
        }
        if (realIsZero(cos)) {
            realSetPositiveSign(cos);
        }
        if (realIsZero(sin)) {
            realSetPositiveSign(sin);
        }
        owner.explicitTaylorIterVisibilitySelection = false;
    }

    if (sinOut) |s| {
        realPlus(sin, s, realContext);
    }
    if (cosOut) |c| {
        realPlus(cos, c, realContext);
    }
    if (tanOut) |tn| {
        if (sinOut == null or cosOut == null) {
            realSetNaN(tn);
        } else {
            if (swap) {
                realDivide(cos, sin, tn, realContext);
            } else {
                realDivide(sin, cos, tn, realContext);
            }
        }
    }
}

// realType.h rampedContext: a copy of the base context at the given digits, with
// its status cleared.
fn rampedContext(base: *const realContext_t, digits: i32) realContext_t {
    var c: realContext_t = base.*;
    c.digits = digits;
    c.status = 0;
    return c;
}

// ===========================================================================
// C47_WP34S_SinCosTanTaylor (dispatcher) - not in wp34s.h but defined in C
// ===========================================================================
pub fn C47_WP34S_SinCosTanTaylor(a: *const real_t, swap: bool, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) void {
    if (runtime.option_xfn_1000 and realContext.digits >= 1071) {
        C47_WP34S_SinCosTanTaylor_temp1071(a, swap, sinOut, cosOut, tanOut, realContext);
    } else {
        C47_WP34S_SinCosTanTaylor_temp75(a, swap, sinOut, cosOut, tanOut, realContext);
    }
}
