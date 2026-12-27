// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/mathematics/bessel.c: the Bessel J and Y commands
// (fnBesselJ / fnBesselY) and their engine. bessel_jy selects between the power
// series of J, Temme's series for Y, Hankel's and Debye's expansions and the
// recurrence upwards. Every real_t operation keeps the C's order (bessel_j.txt and
// bessel_y.txt check the results). Only the two commands are exported; the engine
// has no caller outside this file.
//
// OPTION_BESSEL is LIVE: upstream drops it for some DM42 packages, where it
// empties fnBesselJ/fnBesselY rather than removing them. The two commands return
// immediately when option_bessel is false, which is that empty body. Do not read
// the gate as dead code.
//
// The `noinline` functions are the ones the C keeps out of line: their working
// reals leave the stack before the next one runs.

const abi = @import("abi");
const runtime = @import("../command_wrappers/runtime.zig");
const math_comparison_reals = @import("../compare/comparison_reals.zig");
const math_inverse_trig_command = @import("../trig/inverse_trig_command.zig");
const math_wp34s = @import("wp34s.zig");
const real_t = runtime.real_t;
const cplx_t = runtime.cplx_t;
const realContext_t = runtime.realContext_t;

const consts = abi.constants;
const const__1 = consts.const__1;
const const_0 = consts.const_0;
const const_1on2 = consts.const_1on2;
const const_1 = consts.const_1;
const const_2 = consts.const_2;
const const_3 = consts.const_3;
const const_4 = consts.const_4;
const const_5 = consts.const_5;
const const_60 = consts.const_60;
const const_90 = consts.const_90;
const const_100 = consts.const_100;
const const_200 = consts.const_200;
const const_1000 = consts.const_1000;
const const_1e_24 = consts.const_1e_24;
const const75_pi = consts.const75_pi;
const const75_piOn2 = consts.const75_piOn2;
const const75_piOn4 = consts.const75_piOn4;
const const75_2pi = consts.const75_2pi;
const const75_egamma = consts.const75_egamma;

const realAdd = runtime.realAdd;
const realSubtract = runtime.realSubtract;
const realMultiply = runtime.realMultiply;
const realDivide = runtime.realDivide;
const realFMA = runtime.realFMA;
const realSquareRoot = runtime.realSquareRoot;
const realMinus = runtime.realMinus;
const realPower = runtime.realPower;
const realExp = runtime.realExp;
const realChangeSign = runtime.realChangeSign;
const realSetPositiveSign = runtime.realSetPositiveSign;
const realSetMinusInfinity = runtime.realSetMinusInfinity;
const realSetZero = runtime.realSetZero;
const realSetOne = runtime.realSetOne;
const realSetNaN = runtime.realSetNaN;
const realIsZero = runtime.realIsZero;
const realIsNaN = runtime.realIsNaN;
const realIsNegative = runtime.realIsNegative;
const realIsInfinite = runtime.realIsInfinite;
const realIsAnInteger = runtime.realIsAnInteger;
const realToIntegralValue = runtime.realToIntegralValue;
const int32ToReal = runtime.int32ToReal;
const realCompareEqual = math_comparison_reals.realCompareEqual;
const realCompareLessThan = math_comparison_reals.realCompareLessThan;
const realCompareGreaterThan = math_comparison_reals.realCompareGreaterThan;
const realCompareGreaterEqual = math_comparison_reals.realCompareGreaterEqual;
const realCompareAbsLessThan = math_comparison_reals.realCompareAbsLessThan;
const realCompareAbsGreaterThan = math_comparison_reals.realCompareAbsGreaterThan;

const REGISTER_X = runtime.REGISTER_X;
const REGISTER_Y = runtime.REGISTER_Y;
const ERR_REGISTER_LINE = runtime.ERR_REGISTER_LINE;
const ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN = runtime.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN;
const ERROR_RAM_FULL = runtime.ERROR_RAM_FULL;
const ERROR_SOLVER_ABORT: u8 = 60;
const amNone = runtime.amNone;
const amMultPi = runtime.amMultPi;
const dtReal34 = runtime.dtReal34;
const dtComplex34 = runtime.dtComplex34;
const DEC_ROUND_HALF_EVEN = runtime.DEC_ROUND_HALF_EVEN;

const displayCalcErrorMessage = runtime.displayCalcErrorMessage;

const REAL_SIZE_IN_BLOCKS_75: usize = 15;

extern fn decNumberCopy(res: *real_t, source: *const real_t) *real_t;
fn realCopy(source: *const real_t, destination: *real_t) void {
    _ = decNumberCopy(destination, source);
}

extern fn monitorExit(loop: *i32, str: [*:0]const u8) bool;

/// J or Y of the order in register Y and the argument in register X. For a
/// negative argument and x > 0: J(n, -x) = exp(i n pi) J(n, x) and
/// Y(n, -x) = exp(-i n pi) Y(n, x) + 2 i cos(n pi) J(n, x).
fn besselOfRegisters(is_y: bool) linksection(runtime.code_section) void {
    const ctxt = &runtime.ctxtReal75;
    var x: real_t = undefined;
    var n: real_t = undefined;
    var res: cplx_t = undefined;

    if (!runtime.saveLastX()) {
        return;
    }

    if (runtime.getRegisterAsReal(REGISTER_X, &x) and runtime.getRegisterAsReal(REGISTER_Y, &n)) {
        const negative = realIsNegative(&x) and !realIsZero(&x);
        const isReal = !negative or (!is_y and realIsAnInteger(&n));
        if (isReal or runtime.getSystemFlag(runtime.FLAG_CPXRES)) {
            realSetPositiveSign(&x);
            WP34S_BesselJY(&n, &x, is_y, &res.Real, ctxt);
            if (negative) {
                realSetZero(&res.Imag);
                if (is_y) {
                    WP34S_BesselJY(&n, &x, false, &res.Imag, ctxt);
                    realChangeSign(&n); // exp(-i n pi) for Y
                }
                runtime.C47_WP34S_Cvt2RadSinCosTan(&n, amMultPi, &x, &n, null, ctxt); // x = sin(n pi) and n = cos(n pi)
                realMultiply(&res.Imag, &n, &res.Imag, ctxt);
                realMultiply(&res.Imag, const_2(), &res.Imag, ctxt);
                realFMA(&res.Real, &x, &res.Imag, &res.Imag, ctxt);
                realMultiply(&res.Real, &n, &res.Real, ctxt);
            }
            _ = runtime.reallocateRegister(REGISTER_X, if (isReal) dtReal34 else dtComplex34, 0, @intCast(amNone));
            if (isReal) {
                runtime.convertRealToReal34ResultRegister(&res.Real, REGISTER_X);
            } else {
                runtime.convertComplexToResultRegister(&res, REGISTER_X);
            }
        } else {
            displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
            if (is_y) {
                runtime.moreInfoOnError("In function fnBesselY:", "negative argument for Bessel function", null, null);
            } else {
                runtime.moreInfoOnError("In function fnBesselJ:", "negative argument for Bessel function of non-integer degree", null, null);
            }
        }
    }

    runtime.adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, -1);
}

/// The end of Hankel's and Debye's expansions, with r = sqrt(q pi / 2). For trig,
/// J = (sum[0] cos(phase) + sum[1] sin(phase)) / r and
/// Y = (sum[0] sin(phase) - sum[1] cos(phase)) / r. Otherwise
/// J = exp(phase) (sum[0] + sum[1]) / (2 r) and
/// Y = -exp(-phase) (sum[0] - sum[1]) / r.
fn bessel_combine(sum: *[2]real_t, phase: *real_t, trig: bool, q: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var sn: real_t = undefined;
    var cs: real_t = undefined;

    if (trig) {
        runtime.mod2Pi(phase, phase, realContext);
        math_wp34s.C47_WP34S_SinCosTanTaylor(phase, false, &sn, &cs, null, realContext);
    } else {
        if (is_y) {
            realChangeSign(phase);
        }
        realExp(phase, &sn, realContext);
        realMultiply(&sn, if (is_y) const__1() else const_1on2(), &sn, realContext);
        realCopy(&sn, &cs);
    }
    if (is_y) {
        realChangeSign(&sum[1]);
    }
    realMultiply(&sum[1], if (is_y) &cs else &sn, &sum[1], realContext);
    realFMA(&sum[0], if (is_y) &sn else &cs, &sum[1], &sum[0], realContext);
    realMultiply(q, const75_piOn2(), res, realContext);
    realSquareRoot(res, res, realContext);
    realDivide(&sum[0], res, res, realContext);
}

/// Hankel's asymptotic expansion (based on Abramowitz and Stegun, p.364)
fn bessel_asymptotic_large_x(alpha: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var sum: [2]real_t = undefined;
    var chi: real_t = undefined;
    var mu: real_t = undefined;
    var term: real_t = undefined;
    var tmp: real_t = undefined;
    var tmp2: real_t = undefined;

    realFMA(alpha, const75_piOn2(), const75_piOn4(), &tmp, realContext);
    runtime.mod2Pi(x, &chi, realContext);
    realSubtract(&chi, &tmp, &chi, realContext); // x - alpha pi/2 - pi/4

    realAdd(alpha, alpha, &mu, realContext);
    realMultiply(&mu, &mu, &mu, realContext);

    realSetOne(&sum[0]); // P
    realSetZero(&sum[1]); // -Q
    realSetOne(&term);
    var k: i32 = 1;
    while (k < 1000) : (k += 1) {
        const partial = &sum[if (@rem(k, 2) == 1) 1 else 0];

        // term = term (mu - (2k - 1)^2) / (8 k x), with the signs of P and -Q in turn
        int32ToReal((2 * k - 1) * (2 * k - 1), &tmp2);
        realSubtract(&mu, &tmp2, &tmp2, realContext);
        int32ToReal(8 * k, &tmp);
        realMultiply(&tmp, x, &tmp, realContext);
        // The series is asymptotic. Once (2k - 1)^2 exceeds mu, the ratio
        // |mu - (2k - 1)^2| / (8 k x) of a term to the one before it rises with k, so
        // the first term larger than the one before it comes right after the
        // smallest term, and the sum diverges from there.
        if (realIsNegative(&tmp2) and realCompareAbsGreaterThan(&tmp2, &tmp)) {
            break;
        }
        realMultiply(&term, &tmp2, &term, realContext);
        realDivide(&term, &tmp, &term, realContext);
        if (@rem(k, 2) == 1) {
            realChangeSign(&term);
        }
        realAdd(partial, &term, &tmp, realContext);
        if (realCompareEqual(&tmp, partial)) {
            break;
        }
        realCopy(&tmp, partial);
    }

    bessel_combine(&sum, &chi, true, x, is_y, res, realContext);
}

const DEBYE_TERMS = 100;
const DEBYE_BUFFER_IN_BLOCKS = REAL_SIZE_IN_BLOCKS_75 * (DEBYE_TERMS + 2);

/// Debye's asymptotic expansions (Abramowitz and Stegun, p.366) for an order nu
/// from 1000 and x below 0.75 nu or above 1.25 nu. There a term shrinks to 1E-92
/// or less before the terms grow again. tn is tanh(alpha) for x = nu / cosh(alpha),
/// and tan(beta) for x = nu / cos(beta). The polynomials are U[k](1/tn) for the
/// first form and U[k](i/tn) for the second.
noinline fn bessel_asymptotic_large_order(nu: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    const trig = realCompareGreaterThan(x, nu);
    var tn: real_t = undefined;
    var t2: real_t = undefined;
    var q: real_t = undefined;
    var wk: real_t = undefined;
    var zeta: real_t = undefined;
    var u: real_t = undefined;
    var v: real_t = undefined;
    var tmp: real_t = undefined;
    var sum: [2]real_t = undefined;

    const buffer = abi.allocC47BlocksAs(real_t, DEBYE_BUFFER_IN_BLOCKS) orelse {
        displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        return;
    };

    realDivide(x, nu, &tmp, realContext);
    realMultiply(&tmp, &tmp, &tmp, realContext);
    realSubtract(const_1(), &tmp, &tmp, realContext); // 1 - (x/nu)^2 = tanh(alpha)^2 or -tan(beta)^2
    realDivide(const__1(), &tmp, &t2, realContext); // minus the square of the argument of U[k]
    realSetPositiveSign(&tmp);
    realSquareRoot(&tmp, &tn, realContext);
    realDivide(nu, x, &tmp, realContext);
    if (trig) {
        runtime.C47_WP34S_Acos(&tmp, &zeta, realContext);
    } else {
        math_inverse_trig_command.realArcosh(&tmp, &zeta, realContext);
    }
    realSubtract(&tn, &zeta, &zeta, realContext);
    realMultiply(&zeta, nu, &zeta, realContext); // zeta = nu (tn - alpha) or nu (tn - beta)
    realMultiply(nu, &tn, &q, realContext);

    // U[k] / nu^k is 1 / q^k times the sum of the coefficients for j = 0 ... k, with
    // the powers of t2 in them. The derivative and the integral that give U[k] from
    // U[k - 1] are combined in one factor for each power. The C's c[j] is c[j + 1]
    // here, so its c[-1], a zero, is c[0].
    const c = buffer[0 .. DEBYE_TERMS + 2];
    realSetZero(&c[0]);
    realSetOne(&c[1]);
    realSetOne(&sum[0]); // even k
    realSetZero(&sum[1]); // odd k
    realSetOne(&wk);
    var k: i32 = 1;
    while (k <= DEBYE_TERMS) : (k += 1) {
        const partial = &sum[if (@rem(k, 2) == 1) 1 else 0];

        realSetZero(&c[@intCast(k + 1)]);
        realSetZero(&u);
        var j: i32 = k;
        while (j >= 0) : (j -= 1) {
            const m = 2 * (k - 1 + 2 * j) + 1;
            const below = &c[@intCast(j)];
            const coefficient = &c[@intCast(j + 1)];

            realMultiply(below, &t2, &v, realContext);
            int32ToReal(m - 4, &tmp);
            realMultiply(&v, &tmp, &v, realContext);
            int32ToReal(m, &tmp);
            realFMA(coefficient, &tmp, &v, &v, realContext);
            realMultiply(&v, &tmp, &v, realContext);
            int32ToReal(4 * (m + 1), &tmp);
            realDivide(&v, &tmp, coefficient, realContext); // c[j] = m (m c[j] + (m - 4) t2 c[j - 1]) / (4 (m + 1))
            realAdd(&u, coefficient, &u, realContext);
        }
        realDivide(&wk, &q, &wk, realContext);
        if (trig and @rem(k, 2) == 0) {
            realChangeSign(&wk); // i^k, without the i of an odd k
        }
        realFMA(&u, &wk, partial, &tmp, realContext);
        if (realCompareEqual(&tmp, partial)) {
            break;
        }
        realCopy(&tmp, partial);
    }
    runtime.freeC47Blocks(buffer, DEBYE_BUFFER_IN_BLOCKS);

    if (trig) {
        realSubtract(&zeta, const75_piOn4(), &zeta, realContext);
    }
    bessel_combine(&sum, &zeta, trig, &q, is_y, res, realContext);
}

/// The power series of J, ported from the WP 34s repository, which never
/// implemented it.
noinline fn bessel(alpha: *const real_t, x: *const real_t, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var q: real_t = undefined;
    var minusX2On4: real_t = undefined;
    var term: real_t = undefined;
    var gfac: real_t = undefined;

    realMultiply(x, const_1on2(), &q, realContext); // q = x/2
    realMultiply(&q, &q, &minusX2On4, realContext);
    realChangeSign(&minusX2On4);
    realPower(&q, alpha, &term, realContext); // (x/2)^alpha

    realAdd(alpha, const_1(), &gfac, realContext);
    runtime.WP34S_Gamma(&gfac, &q, realContext);
    realDivide(&term, &q, &term, realContext);
    realCopy(&term, res); // first term in series

    var k: i32 = 1;
    while (k < 1000) : (k += 1) {
        realMultiply(&term, &minusX2On4, &term, realContext);
        int32ToReal(k, &q);
        realMultiply(&q, &gfac, &q, realContext);
        realDivide(&term, &q, &term, realContext); // term = -term x^2/4 / (k (alpha + k))
        realAdd(&gfac, const_1(), &gfac, realContext);
        realAdd(&term, res, &q, realContext);
        if (realCompareEqual(res, &q)) {
            return;
        }
        realCopy(&q, res);
    }
    realSetNaN(res);
}

/// Copies the order alpha to a, without its sign for an integer order, and
/// returns whether alpha is an odd integer: J and Y of order -n are (-1)^n times
/// those of order n.
fn bessel_order(alpha: *const real_t, a: *real_t) linksection(runtime.code_section) bool {
    const parity = runtime.realGetParity(alpha);

    realCopy(alpha, a);
    if (parity != .none) {
        realSetPositiveSign(a);
    }
    return parity == .odd;
}

/// Y of the orders mu and mu + 1 for |mu| <= 1/2, by the power series of
/// N. M. Temme, J. Comput. Phys. 21 (1976) 343. No term is divided by sin(mu pi),
/// so nothing cancels for an order near an integer. The terms of alternating sign
/// cancel to about x log10(e) digits.
noinline fn bessel_y_temme(mu: *const real_t, x: *const real_t, y: *real_t, y1: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var f: real_t = undefined;
    var p: real_t = undefined;
    var q: real_t = undefined;
    var r: real_t = undefined;
    var s: real_t = undefined;
    var t: real_t = undefined;
    var k: real_t = undefined;
    var kMinusMu: real_t = undefined;
    var kPlusMu: real_t = undefined;
    var twoOnX: real_t = undefined;
    var minusX2On4: real_t = undefined;

    realDivide(const_2(), x, &twoOnX, realContext);
    realMultiply(&twoOnX, &twoOnX, &t, realContext);
    realDivide(const__1(), &t, &minusX2On4, realContext);

    runtime.WP34S_Ln(&twoOnX, &s, realContext);
    realMultiply(mu, &s, &t, realContext);
    realExp(&t, &t, realContext); // t = (2/x)^mu
    runtime.WP34S_Factorial(mu, &p, realContext);
    realMultiply(&p, &t, &p, realContext);
    realDivide(&p, const75_pi(), &p, realContext);
    realChangeSign(&p); // p = -(2/x)^mu Gamma(1 + mu) / pi

    realMultiply(mu, const75_piOn2(), &t, realContext);
    math_wp34s.C47_WP34S_SinCosTanTaylor(&t, false, &r, &k, null, realContext);
    if (realIsZero(mu)) {
        realCopy(&p, &q); // and r = 0
    } else {
        realMultiply(&r, &k, &q, realContext);
        realMultiply(&q, const75_2pi(), &q, realContext);
        realMultiply(&q, &p, &q, realContext);
        realDivide(mu, &q, &q, realContext); // q = -(2/x)^-mu Gamma(1 - mu) / pi, from Gamma(1 + mu) Gamma(1 - mu) = mu pi / sin(mu pi)
        realMultiply(&r, &r, &r, realContext);
        realMultiply(&r, const_2(), &r, realContext);
        realDivide(&r, mu, &r, realContext); // r = 2 sin(mu pi / 2)^2 / mu
    }

    if (realCompareAbsLessThan(mu, const_1e_24())) {
        realSubtract(const75_egamma(), &s, &f, realContext);
        realDivide(&f, const75_piOn2(), &f, realContext); // f = 2 (egamma - ln(2/x)) / pi, the limit of (p - q) / mu, off by a relative mu^2
    } else {
        realSubtract(&p, &q, &f, realContext);
        realDivide(&f, mu, &f, realContext); // f = (p - q) / mu
    }

    realFMA(&r, &q, &f, y, realContext);
    realCopy(&p, y1);
    var i: i32 = 1;
    while (i < 1000) : (i += 1) { // f, p and q contain the factor (-x^2/4)^k / k! of their term
        int32ToReal(i, &k);
        realSubtract(&k, mu, &kMinusMu, realContext);
        realAdd(&k, mu, &kPlusMu, realContext);
        realMultiply(&kMinusMu, &kPlusMu, &s, realContext);
        realMultiply(&s, &k, &s, realContext);
        realDivide(&minusX2On4, &s, &s, realContext); // s = -x^2/4 / (k (k^2 - mu^2))
        realFMA(&k, &f, &p, &f, realContext);
        realAdd(&f, &q, &f, realContext);
        realMultiply(&f, &s, &f, realContext); // f = s (k f + p + q)
        realMultiply(&p, &s, &p, realContext);
        realMultiply(&p, &kPlusMu, &p, realContext);
        realMultiply(&q, &s, &q, realContext);
        realMultiply(&q, &kMinusMu, &q, realContext);

        realFMA(&r, &q, &f, &t, realContext);
        realAdd(y, &t, y, realContext);
        realMultiply(&t, &k, &t, realContext);
        realSubtract(&p, &t, &t, realContext);
        realAdd(y1, &t, &t, realContext);
        if (realCompareEqual(y1, &t)) { // a term of y1 is about k times the term of y
            break;
        }
        realCopy(&t, y1);
    }
    realMultiply(y1, &twoOnX, y1, realContext);
}

/// Y of an order a >= 0, and J for x >= 60, by the recurrence upwards from the two
/// orders mu and mu + 1, where a - mu is an integer and |mu| <= 1/2. Hankel's
/// expansion for the two orders is accurate to about 2 x log10(e) digits, and
/// Temme's series to about 75 - x log10(e), so they meet near x = 60. The
/// recurrence is stable for Y, and for J up to the order x. For an order above x, J
/// comes from Y: J(n+1) Y(n) - J(n) Y(n+1) = 2/(pi x) makes J(a) = -2/(pi x) Y(a)
/// times the sum of 1/(Y(n) Y(n+1)) for n = a, a + 1, ... Y(n) is negative for n
/// above x, so nothing cancels in the sum.
noinline fn bessel_recur(a: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var nu: real_t = undefined;
    var f: real_t = undefined;
    var next: real_t = undefined;
    var sum: real_t = undefined;
    var twoOnX: real_t = undefined;
    var t: real_t = undefined;
    const jFromY = !is_y and realCompareLessThan(x, a);
    var loop: i32 = 0;

    realToIntegralValue(a, &t, DEC_ROUND_HALF_EVEN, realContext);
    realSubtract(a, &t, &nu, realContext);
    if (realCompareLessThan(x, const_60())) {
        bessel_y_temme(&nu, x, &f, &next, realContext);
    } else {
        bessel_asymptotic_large_x(&nu, x, is_y or jFromY, &f, realContext);
        realAdd(&nu, const_1(), &t, realContext);
        bessel_asymptotic_large_x(&t, x, is_y or jFromY, &next, realContext);
    }

    realDivide(const_2(), x, &twoOnX, realContext);
    realSetZero(&sum);
    while (true) { // f and next are of the orders nu and nu + 1
        if (!realCompareLessThan(&nu, a) or realIsInfinite(&f)) {
            if (realIsZero(&sum)) {
                realCopy(&f, res);
                if (!jFromY) {
                    return;
                }
            }
            realMultiply(&f, &next, &t, realContext);
            realDivide(const_1(), &t, &t, realContext);
            realAdd(&sum, &t, &t, realContext);
            if (realCompareEqual(&sum, &t)) {
                break;
            }
            realCopy(&t, &sum);
        }

        realAdd(&nu, const_1(), &nu, realContext); // Abramowitz and Stegun, p.361
        realMultiply(&nu, &twoOnX, &t, realContext);
        realMultiply(&t, &next, &t, realContext);
        realSubtract(&t, &f, &t, realContext);
        realCopy(&next, &f);
        realCopy(&t, &next);

        if (monitorExit(&loop, "Iter: ")) {
            displayCalcErrorMessage(ERROR_SOLVER_ABORT, ERR_REGISTER_LINE);
            return;
        }
    }
    realMultiply(res, &sum, res, realContext);
    realDivide(res, const75_piOn2(), res, realContext);
    realDivide(res, x, res, realContext);
    realChangeSign(res);
}

/// J or Y of a negative order a that is not an integer, from both functions of the
/// order nu = -a: J(-nu) = cos(nu pi) J(nu) - sin(nu pi) Y(nu) and
/// Y(-nu) = sin(nu pi) J(nu) + cos(nu pi) Y(nu).
fn bessel_reflect(a: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var nu: real_t = undefined;
    var y: real_t = undefined;
    var s: real_t = undefined;

    realMinus(a, &nu, realContext);
    WP34S_BesselJY(&nu, x, true, &y, realContext);
    WP34S_BesselJY(&nu, x, false, res, realContext);
    runtime.C47_WP34S_Cvt2RadSinCosTan(&nu, amMultPi, &s, &nu, null, realContext); // s = sin(nu pi) and nu = cos(nu pi)
    if (!is_y) {
        realChangeSign(&s);
    }
    if (is_y and realIsZero(&nu)) { // half-integer order: Y(nu) can be infinite
        realSetZero(&y);
    } else {
        realMultiply(&y, if (is_y) &nu else &s, &y, realContext);
    }
    realFMA(res, if (is_y) &s else &nu, &y, res, realContext);
}

/// Whether the magnitude of x is above quarters / 4 times that of the order a.
noinline fn bessel_x_above(x: *const real_t, quarters: *const real_t, a: *const real_t, realContext: *realContext_t) linksection(runtime.code_section) bool {
    var x4: real_t = undefined;
    var limit: real_t = undefined;

    realMultiply(x, const_4(), &x4, realContext);
    realMultiply(a, quarters, &limit, realContext);
    return realCompareAbsGreaterThan(&x4, &limit);
}

/// Selects the method for J and Y of the order a. A negative a is not an integer:
/// bessel_order removes the sign of an integer order.
fn bessel_jy(a: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    if (realCompareGreaterEqual(a, const_1000())) { // below order 1000 the recurrence is faster than Debye's expansions
        if (!bessel_x_above(x, const_3(), a, realContext) or bessel_x_above(x, const_5(), a, realContext)) {
            bessel_asymptotic_large_order(a, x, is_y, res, realContext);
            return;
        }
    } else if (realCompareGreaterEqual(x, if (is_y) const_60() else const_90()) and bessel_x_above(x, const_5(), a, realContext) and realCompareAbsLessThan(a, const_200())) {
        bessel_asymptotic_large_x(a, x, is_y, res, realContext);
        return;
    }

    if (!is_y and realCompareLessThan(x, const_100())) { // the terms cancel to 39 digits at order 0 and x = 90, and to 31 digits at order 80 and x = 100
        bessel(a, x, res, realContext);
    } else if (realIsNegative(a)) {
        bessel_reflect(a, x, is_y, res, realContext);
    } else {
        bessel_recur(a, x, is_y, res, realContext);
    }
}

fn WP34S_BesselJY(alpha: *const real_t, x: *const real_t, is_y: bool, res: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    var a: real_t = undefined;

    if (realIsNaN(alpha) or realIsNaN(x) or (realIsInfinite(alpha) and (!is_y or realIsNegative(alpha)))) {
        realSetNaN(res);
        return;
    }
    if (realIsInfinite(x)) {
        realSetZero(res);
        return;
    }
    const negate = bessel_order(alpha, &a) and realIsNegative(alpha);
    if (realIsZero(x)) {
        if (realIsNegative(&a)) {
            bessel_reflect(&a, x, is_y, res, realContext);
        } else if (is_y) {
            realSetMinusInfinity(res);
        } else {
            realCopy(if (realIsZero(&a)) const_1() else const_0(), res);
        }
    } else if (realIsInfinite(alpha)) {
        realSetNaN(res);
    } else {
        realSetNaN(res); // for an error or EXIT before there is a result
        bessel_jy(&a, x, is_y, res, realContext);
    }
    if (negate) {
        realChangeSign(res);
    }
}

pub export fn fnBesselJ(unusedButMandatoryParameter: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_bessel) return;
    _ = unusedButMandatoryParameter;
    besselOfRegisters(false);
}

pub export fn fnBesselY(unusedButMandatoryParameter: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_bessel) return;
    _ = unusedButMandatoryParameter;
    besselOfRegisters(true);
}
