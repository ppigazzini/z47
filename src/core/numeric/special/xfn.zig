// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi = @import("abi");
const consts = abi.constants;
const const_1 = consts.const_1;
const const_2 = consts.const_2;
const const_10 = consts.const_10;
const const_360 = consts.const_360;
const const_400 = consts.const_400;
const const1071_pi = consts.const1071_pi;
const const2139_2pi = consts.const2139_2pi;
//
// Zig owner for src/c47/mathematics/xfn.c: the extended 1000-digit X.FN engine
// (OPTION_XFN_1000). Exports the xfn.h surface: registerFMAOutputString, fnXXfn
// and the fnXXfn_* trampolines (ToDEG/ToRAD/sin/cos/tan/pi/atan2/arc*/LN/LOG/
// EXP/10X/POWER/SQRT/1ONX/ADD/SUB/MULT/DIV/MOD/MODANG/TO/DRG/SQR/YRTX/RDP/RSD/
// CHS/ABS/toREAL), and the XSDIGS widths xfnTargetDigits and xfnWorkingDigits
// that the wp34s 1071 digit engine reads. The dispatcher doXfn, the
// FUNCTION_TABLE lookups, decomposeReal, the single-real result writer, the
// three-register FMA readers and the 1071-digit Taylor wrappers stay private.
// Covered by xfn.txt.
//
// Faithful line-by-line translation preserving the exact order of every real_t
// operation (the testSuite checks results to the last ULP). The 1071-digit
// REAL_T_PTR scratch values are BigReal unions of a real_t and storage for
// their digits. Every
// exported entry point in xfn.c's
// `#if !defined(OPTION_XFN_1000)` stub block opens here with a comptime-false
// early return, so with the option out the command answers nothing and the
// 1071-digit body behind it is unreachable and dropped -- the same shape the
// stub block gives upstream. fnXfnIndirect needs no guard of its own: it is
// file-local here, as the real definition is static upstream, and every one of
// its callers is guarded. registerFMAOutputPlainString is the one function
// the stub block omits, because its only caller disappears with the option; it
// answers false here so the symbol stays linkable across packages. What remains
// is pushed to executable QSPI via linksection (the execute-in-place
// mechanism), so the flash-limited firmware still fits. The DEBUG_XFN console
// diagnostics and the unconditional getSingleParameter printf have no effect on
// the computed result and are dropped.

const runtime = @import("../command_wrappers/runtime.zig");
const math_rdp = @import("../rounding/rdp.zig");
const math_rsd = @import("../rounding/rsd.zig");
const math_wp34s = @import("wp34s.zig");
const math_command_wrappers = @import("../command_wrappers.zig");
const math_real_predicates = @import("../compare/real_predicates.zig");
const real_t = runtime.real_t;
const realContext_t = runtime.realContext_t;
const calcRegister_t = runtime.calcRegister_t;
const angularMode_t = runtime.angularMode_t;
const rounding_t = runtime.rounding_t;
const mpz_struct = runtime.mpz_struct;

const REGISTER_X = runtime.REGISTER_X;
const REGISTER_Y = runtime.REGISTER_Y;
const REGISTER_Z = runtime.REGISTER_Z;
const ERR_REGISTER_LINE = runtime.ERR_REGISTER_LINE;
const ERROR_INPUT_DATA_TYPE_NOT_MATCHING: u8 = 31; // defines.h
const ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN = runtime.ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN;
const ERROR_UNDEF_SOURCE_VAR: u8 = 36; // defines.h
const ERROR_UNDEFINED_OPCODE: u8 = 3; // defines.h

const dtLongInteger = runtime.dtLongInteger;
const dtReal34 = runtime.dtReal34;
const amNone = runtime.amNone;
const amRadian = runtime.amRadian;
const amGrad = runtime.amGrad;
const amDegree = runtime.amDegree;
const amDMS = runtime.amDMS;
const amMultPi = runtime.amMultPi;
const amAngleMask = runtime.amAngleMask;

const FIRST_LETTERED_REGISTER: calcRegister_t = 100;
const LAST_SPARE_REGISTER: calcRegister_t = 125;
const REGISTER_A: calcRegister_t = 104;
const REGISTER_B: calcRegister_t = 105;
const REGISTER_T: calcRegister_t = 103;
const NOPARAM: u16 = 9876;
const REAL34_SIZE_IN_BYTES: u16 = 16;
const DEC_ROUND_HALF_UP: rounding_t = 2;
const DECDPUN: i32 = 3; // decNumber.h

const FLAG_ASLIFT: i32 = 0xc023;

// ITM_*_XFN function ids (items.h).
const ITM_DEG2_XFN: c_int = 2554;
const ITM_RAD2_XFN: c_int = 2555;
const ITM_RDP_XFN: c_int = 2556;
const ITM_RSD_XFN: c_int = 2557;
const ITM_sin_XFN: c_int = 2558;
const ITM_cos_XFN: c_int = 2559;
const ITM_tan_XFN: c_int = 2560;
const ITM_pi_XFN: c_int = 2561;
const ITM_1ONX_XFN: c_int = 2562;
const ITM_atan2_XFN: c_int = 2563;
const ITM_arcsin_XFN: c_int = 2564;
const ITM_arccos_XFN: c_int = 2565;
const ITM_arctan_XFN: c_int = 2566;
const ITM_LN_XFN: c_int = 2567;
const ITM_LOG_XFN: c_int = 2568;
const ITM_EXP_XFN: c_int = 2569;
const ITM_10X_XFN: c_int = 2570;
const ITM_POWER_XFN: c_int = 2571;
const ITM_SQRT_XFN: c_int = 2572;
const ITM_ADD_XFN: c_int = 2573;
const ITM_SUB_XFN: c_int = 2574;
const ITM_MULT_XFN: c_int = 2575;
const ITM_DIV_XFN: c_int = 2576;
const ITM_MOD_XFN: c_int = 2577;
const ITM_MODANG_XFN: c_int = 2578;
const ITM_TO_XFN: c_int = 2579;
const ITM_CHS_XFN: c_int = 2580;
const ITM_ABS_XFN: c_int = 2581;
const ITM_DRG_XFN: c_int = 2582;
const ITM_SQR_XFN: c_int = 2583;
const ITM_XTHROOT_XFN: c_int = 2584;
const ITM_toREAL_XFN: c_int = 2596;

const XFN_NOTFOUND: c_int = 99;
const FT_NILADIC: c_int = 100;
const FT_MONADIC: c_int = 101;
const FT_DYADIC: c_int = 102;
const FT_SINGLEX: c_int = 103;
// xfn.h FT_EXTERNAL: the function type saveRestoreCalcState.c's restoreRegister
// passes when it rebuilds an "RXFN" register from a state or data file.
pub const FT_EXTERNAL: c_int = 104;
const FT_MONADICOUT1: c_int = 105;
const NOANG: c_int = 200;
const FORCEANG: c_int = 201;

// ERROR_MESSAGE_LENGTH is 512 (defines.h); upstream formats these hints into
// the shared errorMessage buffer of that size.
const ERROR_MESSAGE_LENGTH = 512;

// A register triple holds at most maxAllowedDigits digits of mantissa, and the
// engine's widest context is maxContextDigits.
const maxAllowedDigits: i32 = 1000;
const maxContextDigits: i32 = 1071;

extern var xSignificantDigits: u16;

/// The XSDIGS significant digits a result is clipped to; 0 means the default
/// 1034, the same rule as the clip.
pub export fn xfnTargetDigits() linksection(runtime.code_section) callconv(.c) i32 {
    return if (xSignificantDigits == 0 or xSignificantDigits > 1034) 1034 else xSignificantDigits;
}

/// The XSDIGS target plus the guard digits, so the default 1034 computes at
/// 1071.
pub export fn xfnWorkingDigits() linksection(runtime.code_section) callconv(.c) i32 {
    return xfnTargetDigits() + (maxContextDigits - 1034);
}

const displayCalcErrorMessage = runtime.displayCalcErrorMessage;
const moreInfoOnError = runtime.moreInfoOnError;
const saveLastX = runtime.saveLastX;
const adjustResult = runtime.adjustResult;
const reallocateRegister = runtime.reallocateRegister;
const liftStack = runtime.liftStack;
const setSystemFlag = runtime.setSystemFlag;
const getRegisterDataType = runtime.getRegisterDataType;
const getRegisterTag = runtime.getRegisterTag;
const getRegisterDataPointer = runtime.getRegisterDataPointer;
const convertRealToResultRegister = runtime.convertRealToResultRegister;
const convertRealToReal34ResultRegister = runtime.convertRealToReal34ResultRegister;
const convertLongIntegerToLongIntegerRegister = runtime.convertLongIntegerToLongIntegerRegister;
const fnDrop = runtime.fnDrop;
// align(1) variants (the 1071-digit stack scratch is 4-byte aligned, so this is
// safe; the runtime declarations require natural alignment).
extern fn convertAngleFromTo(angle: *real_t, from: angularMode_t, to: angularMode_t, ctxt: *realContext_t) void;
extern fn fnDropT(unusedButMandatoryParameter: u16) void;

extern var currentAngularMode: angularMode_t;
extern var lastErrorCode: u8;
extern var explicitTaylorIterVisibilitySelection: bool;
extern var tmpString: [*:0]u8;

fn getRegisterAngularMode(reg: calcRegister_t) angularMode_t {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}

const registerIsNoAngle = runtime.registerIsNoAngle;
// The DRG menu's unit steps, which addons.c owns (shell object).
extern fn drgAutoAdm(unit: u16) void;
extern fn drgXfnUnit(unit: u16) u16;
// inputAngleMode3r(r)
fn inputAngleMode3r(r: calcRegister_t) angularMode_t {
    if (registerIsNoAngle(r + 1) and registerIsNoAngle(r + 2)) {
        return if (!registerIsNoAngle(r)) getRegisterAngularMode(r) else amNone;
    }
    return amNone;
}
// inputIsNoAngle3r(r)
fn inputIsNoAngle3r(r: calcRegister_t) bool {
    return registerIsNoAngle(r) or !registerIsNoAngle(r + 1) or !registerIsNoAngle(r + 2);
}
// inputAngleError3r(r)
fn inputAngleError3r(r: calcRegister_t) bool {
    return !registerIsNoAngle(r + 1) or !registerIsNoAngle(r + 2);
}
const isXFNregisterValid3r = runtime.isXFNregisterValid3r;

// real_t op helpers.
extern fn decNumberCopy(res: *real_t, source: *const real_t) *real_t;
extern fn decNumberPlus(res: *real_t, operand: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberAdd(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberSubtract(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberMultiply(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberDivide(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberPower(res: *real_t, op1: *const real_t, op2: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberLn(res: *real_t, rhs: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberLog10(res: *real_t, rhs: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberSquareRoot(res: *real_t, rhs: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberToIntegralExact(res: *real_t, rhs: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberFromString(res: *real_t, source: [*:0]const u8, ctxt: *realContext_t) *real_t;
extern fn decNumberToString(source: *const real_t, destination: [*]u8) [*]u8;
extern fn realSetNaN(value: *real_t) void;
extern fn decNumberReduce(res: *real_t, source: *const real_t, ctxt: *realContext_t) *real_t;
extern fn decNumberFMA(res: *real_t, op1: *const real_t, op2: *const real_t, op3: *const real_t, ctxt: *realContext_t) *real_t;
extern fn realToReal34(source: *const real_t, destination: *real34_t) void;
extern fn sprintf(str: [*]u8, format: [*:0]const u8, ...) c_int;

// realIsNaN / realIsInfinite / realIsZero (decNumber.h bit-test macros, inlined).
const DEC_INF: u8 = 0x40;
const DEC_NAN_BITS: u8 = 0x20 | 0x10; // DECNAN | DECSNAN
fn realIsInfinite(s: *const real_t) bool {
    return (s.bits & DEC_INF) != 0;
}
fn realIsNaN(s: *const real_t) bool {
    return (s.bits & DEC_NAN_BITS) != 0;
}
const realIsZero = math_real_predicates.realIsZero;

fn realCopy(source: *const real_t, destination: *real_t) void {
    _ = decNumberCopy(destination, source);
}
fn realPlus(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberPlus(res, operand, ctxt);
}
fn realAdd(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberAdd(res, op1, op2, ctxt);
}
fn realSubtract(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberSubtract(res, op1, op2, ctxt);
}
fn realMultiply(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberMultiply(res, op1, op2, ctxt);
}
fn realDivide(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberDivide(res, op1, op2, ctxt);
}
fn realPower(op1: *const real_t, op2: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberPower(res, op1, op2, ctxt);
}
fn realFMA(factor1: *const real_t, factor2: *const real_t, term: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberFMA(res, factor1, factor2, term, ctxt);
}
fn realSetZero(r: *real_t) void {
    r.bits = 0;
    r.exponent = 0;
    r.digits = 1;
    r.lsu[0] = 0;
}
fn realLn(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberLn(res, operand, ctxt);
}
fn realLog10Dec(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberLog10(res, operand, ctxt);
}
fn realSquareRoot(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberSquareRoot(res, operand, ctxt);
}
fn realReduce(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    _ = decNumberReduce(res, operand, ctxt);
}
fn realChangeSign(operand: *real_t) void {
    operand.bits ^= 0x80;
}
fn realSetPositiveSign(operand: *real_t) void {
    operand.bits &= 0x7F;
}
// exp.c's realExp: past the 2E6 magnitude limit the result is the limit value,
// infinity or zero, rather than decNumberExp's.
fn realExp(operand: *const real_t, res: *real_t, ctxt: *realContext_t) void {
    math_command_wrappers.realExp(operand, res, ctxt);
}
fn realToString(source: *const real_t, destination: [*]u8) void {
    _ = decNumberToString(source, destination);
}
fn stringToReal(source: [*:0]const u8, destination: *real_t, ctxt: *realContext_t) void {
    _ = decNumberFromString(destination, source, ctxt);
}
const realIsSpecial = math_real_predicates.realIsSpecial;
fn realGetExponent(source: *const real_t) i32 {
    return source.digits + source.exponent - 1;
}
fn realGetDigits(x: *const real_t) i32 {
    return x.digits;
}

extern fn realSCIToDisplayString(work: *const real_t, displayString: [*]u8, digitsToDisplay: i16, frontSpace: u8, bcd: [*]u8, maxDigits: i16) void;

const separatorRight = runtime.getGapChar1Right;
const STD_SPACE_FIGURE = "\xa0\x07";

/// Narrows the rendered string by swapping each digit separator for a figure
/// space, which is the width of a digit rather than of a punctuation glyph.
fn replaceSeparatorWithFigureSpace(displayString: [*]u8) void {
    const sep = separatorRight();
    const sepLen: usize = if (sep[0] != 1) (if (sep[1] != 1) 2 else 1) else 0;
    if (sepLen == 0) {
        return;
    }
    const tmp = tmpString;
    var src: usize = 0;
    var dst: usize = 0;
    while (displayString[src] != 0) {
        if (displayString[src] == sep[0] and (sepLen == 1 or displayString[src + 1] == sep[1])) {
            tmp[dst] = STD_SPACE_FIGURE[0];
            tmp[dst + 1] = STD_SPACE_FIGURE[1];
            dst += 2;
            src += sepLen;
        } else {
            tmp[dst] = displayString[src];
            dst += 1;
            src += 1;
        }
    }
    tmp[dst] = 0;
    @memcpy(displayString[0 .. dst + 1], tmp[0 .. dst + 1]);
}

// WP34S / Taylor engine (operands *align(1)).

// roundToDecimalPlace / roundToSignificantDigits live in the rdp/rsd owners.

// Register / longInteger access.
extern fn getRegisterAsReal(reg: calcRegister_t, value: *real_t) bool;
extern fn getRegisterAsLongInt(reg: calcRegister_t, val: *mpz_struct, fractional: ?*bool) bool;
extern fn convertLongIntegerToReal(source: *mpz_struct, destination: *real_t, ctxt: *realContext_t) void;

// longInteger helpers.
extern fn __gmpz_init(op: *mpz_struct) void;
extern fn __gmpz_clear(op: *mpz_struct) void;
extern fn __gmpz_set_ui(rop: *mpz_struct, op: c_ulong) void;
extern fn __gmpz_get_str(str: ?[*]u8, base: c_int, op: *const mpz_struct) [*]u8;
fn longIntegerInit(op: *mpz_struct) void {
    __gmpz_init(op);
}
fn longIntegerFree(op: *mpz_struct) void {
    __gmpz_clear(op);
}
fn uInt32ToLongInteger(source: u32, destination: *mpz_struct) void {
    __gmpz_set_ui(destination, source);
}
fn longIntegerToString(source: *const mpz_struct, radix: c_int, destination: [*]u8) void {
    _ = __gmpz_get_str(destination, radix, source);
}
const longIntegerIsZero = math_real_predicates.longIntegerIsZero;

// libc string ops.
extern fn strlen(s: [*]const u8) usize;
extern fn strcpy(dst: [*]u8, src: [*]const u8) [*]u8;

fn setSystemFlagAslift() void {
    setSystemFlag(FLAG_ASLIFT);
}

// Blob constants.

// modulus(a)
fn modulus(a: angularMode_t) *const real_t {
    return if (a == amRadian) const2139_2pi() else if (a == amDegree or a == amDMS) const_360() else if (a == amGrad) const_400() else if (a == amMultPi) const_2() else const_1();
}

// REAL_T_PTR(name, 1071).
inline fn realMaxDigits(comptime digits: u32) u32 {
    return ((digits + 2) / 6) * 6 + 3;
}
inline fn realSizeInBytes(comptime digits: u32) u32 {
    return 10 + 2 * (realMaxDigits(digits) / 3);
}
// REAL_T_PTR(name, digits): a real_t overlaid on storage for that many digits.
fn BigReal(comptime digits: u32) type {
    return extern union {
        real: real_t,
        storage: [realSizeInBytes(digits) / 4]u32,
        fn ptr(self: *@This()) *real_t {
            return &self.real;
        }
    };
}

// ---------------------------------------------------------------------------
// 1071-digit Taylor wrappers (set the explicit-iteration visibility flag).
// ---------------------------------------------------------------------------
fn C47Cvt2RadSinCosTan1071(an: *real_t, angularMode: angularMode_t, sinOut: ?*real_t, cosOut: ?*real_t, tanOut: ?*real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    explicitTaylorIterVisibilitySelection = true;
    math_wp34s.C47_WP34S_Cvt2RadSinCosTan(an, angularMode, sinOut, cosOut, tanOut, realContext);
}
fn C47_WP34S_Asin1071(x: *const real_t, angle: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    explicitTaylorIterVisibilitySelection = true;
    math_wp34s.C47_WP34S_Asin(x, angle, realContext);
}
fn C47_WP34S_Acos1071(x: *const real_t, angle: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    explicitTaylorIterVisibilitySelection = true;
    math_wp34s.C47_WP34S_Acos(x, angle, realContext);
}
fn C47_WP34S_Atan1071(x: *const real_t, angle: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    explicitTaylorIterVisibilitySelection = true;
    math_wp34s.C47_WP34S_Atan(x, angle, realContext);
}
fn C47_WP34S_Atan2_1071(y: *const real_t, x: *const real_t, atan: *real_t, realContext: *realContext_t) linksection(runtime.code_section) void {
    explicitTaylorIterVisibilitySelection = true;
    math_wp34s.C47_WP34S_Atan2(y, x, atan, realContext);
}

// ===========================================================================
// decomposeReal
// ===========================================================================
fn decomposeReal(x: *const real_t, integerPart: *mpz_struct, fractionalPart: *real_t, c: *realContext_t) linksection(runtime.code_section) void {
    // pre-check on original x
    if (realIsSpecial(x) or realIsZero(x)) {
        return decomposeRealUnity(x, integerPart, fractionalPart);
    }
    var digits: i32 = realGetDigits(x);
    digits = if (digits < c.digits) digits else c.digits;
    if (digits <= 34) {
        return decomposeRealUnity(x, integerPart, fractionalPart);
    }

    // normalize using realPlus() and re-check if it fits
    var mantissa_b: BigReal(1071) = undefined;
    const mantissa = mantissa_b.ptr();
    realPlus(x, mantissa, c);
    var actualDigits: i32 = realGetDigits(mantissa);
    if (actualDigits <= 34 or realIsZero(mantissa)) {
        return decomposeRealUnity(x, integerPart, fractionalPart);
    }

    // adjust mantissa to form integer 'mantissa'
    const actualExponent: i32 = realGetExponent(mantissa);
    if (actualDigits > maxAllowedDigits) {
        actualDigits = maxAllowedDigits;
    }
    const scaleAmount: i32 = actualDigits - 1 - actualExponent;
    mantissa.exponent += scaleAmount;
    var cc: realContext_t = c.*;
    cc.round = DEC_ROUND_HALF_UP;
    cc.status = 0; // decNumberToIntegralExact folds the incoming status into its result, and an error flag turns it into NaN
    _ = decNumberToIntegralExact(mantissa, mantissa, &cc);
    realSetPositiveSign(mantissa);
    if (realIsZero(mantissa)) {
        return decomposeRealUnity(x, integerPart, fractionalPart);
    }

    const fullIntLen: i32 = realGetDigits(mantissa) + mantissa.exponent;
    realReduce(mantissa, mantissa, &cc);
    const redDigits: i32 = realGetDigits(mantissa);
    // The coefficient units run past real_t's declared lsu array, into the
    // BigReal storage behind it.
    const lsu: [*]const u16 = &mantissa.lsu;
    const topUnit: i32 = @divTrunc(mantissa.digits + DECDPUN - 1, DECDPUN) - 1;
    uInt32ToLongInteger(lsu[@intCast(topUnit)], integerPart);
    var uIdx: i32 = topUnit - 1;
    while (uIdx >= 0) : (uIdx -= 1) {
        runtime.__gmpz_mul_ui(integerPart, integerPart, 1000);
        runtime.__gmpz_add_ui(integerPart, integerPart, lsu[@intCast(uIdx)]);
    }

    if (actualExponent >= 0 and actualExponent <= 34 and fullIntLen > actualExponent and redDigits < actualExponent + 1) {
        const padZeros: u32 = @intCast(actualExponent + 1 - redDigits);
        var tenPad: mpz_struct = undefined;
        longIntegerInit(&tenPad);
        runtime.__gmpz_ui_pow_ui(&tenPad, 10, padZeros);
        runtime.__gmpz_mul(integerPart, integerPart, &tenPad);
        longIntegerFree(&tenPad);
    }

    if (longIntegerIsZero(integerPart)) {
        return decomposeRealUnity(x, integerPart, fractionalPart);
    }
    var integerAsReal_b: BigReal(1071) = undefined;
    const integerAsReal = integerAsReal_b.ptr();
    convertLongIntegerToReal(integerPart, integerAsReal, c);
    realDivide(x, integerAsReal, fractionalPart, c);
    return;
}

// decomposeReal's returnUnity: the value fits a real34, so the integer part is 1
// and the multiplier is the value itself.
fn decomposeRealUnity(x: *const real_t, integerPart: *mpz_struct, fractionalPart: *real_t) linksection(runtime.code_section) void {
    uInt32ToLongInteger(1, integerPart);
    realCopy(x, fractionalPart);
}

// ===========================================================================
// FUNCTION_TABLE lookups
// ===========================================================================
const FunctionLookup = struct {
    function_id: c_int,
    function_type: c_int,
    function_angle: c_int,
};

const FUNCTION_TABLE = [_]FunctionLookup{
    .{ .function_id = ITM_pi_XFN, .function_type = FT_NILADIC, .function_angle = NOANG },
    .{ .function_id = ITM_TO_XFN, .function_type = FT_SINGLEX, .function_angle = NOANG },
    .{ .function_id = ITM_DEG2_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_RAD2_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_sin_XFN, .function_type = FT_MONADIC, .function_angle = FORCEANG },
    .{ .function_id = ITM_cos_XFN, .function_type = FT_MONADIC, .function_angle = FORCEANG },
    .{ .function_id = ITM_tan_XFN, .function_type = FT_MONADIC, .function_angle = FORCEANG },
    .{ .function_id = ITM_arcsin_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_arccos_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_arctan_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_LN_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_LOG_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_EXP_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_10X_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_SQRT_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_MODANG_XFN, .function_type = FT_MONADIC, .function_angle = FORCEANG },
    .{ .function_id = ITM_1ONX_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_DRG_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_SQR_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_RDP_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_RSD_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_CHS_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_ABS_XFN, .function_type = FT_MONADIC, .function_angle = NOANG },
    .{ .function_id = ITM_toREAL_XFN, .function_type = FT_MONADICOUT1, .function_angle = NOANG },
    .{ .function_id = ITM_atan2_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_ADD_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_SUB_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_POWER_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_XTHROOT_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_MULT_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_DIV_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = ITM_MOD_XFN, .function_type = FT_DYADIC, .function_angle = NOANG },
    .{ .function_id = 0, .function_type = 0, .function_angle = 0 },
};

fn lookupFunction(function_id: c_int) linksection(runtime.code_section) ?*const FunctionLookup {
    var idx: usize = 0;
    while (FUNCTION_TABLE[idx].function_id != 0) : (idx += 1) {
        if (FUNCTION_TABLE[idx].function_id == function_id) {
            return &FUNCTION_TABLE[idx];
        }
    }
    return null;
}

fn lookupFunctionId(function_id: c_int) linksection(runtime.code_section) c_int {
    const entry = lookupFunction(function_id);
    return if (entry) |e| e.function_type else XFN_NOTFOUND;
}

fn lookupFunctionAngle(function_id: c_int) linksection(runtime.code_section) c_int {
    const entry = lookupFunction(function_id);
    return if (entry) |e| e.function_angle else XFN_NOTFOUND;
}

// ===========================================================================
// getLongintegerRegisterAsReal1071
// ===========================================================================
fn getLongintegerRegisterAsReal1071(registerNo: calcRegister_t, result: *real_t, c: *realContext_t) linksection(runtime.code_section) bool {
    if (getRegisterDataType(registerNo) == dtLongInteger) {
        // getRegisterAsLongInt initialises the value itself on every path, so
        // initialising it here first would strand that first allocation.
        var lint: mpz_struct = undefined;
        var frac: bool = false;
        if (getRegisterAsLongInt(registerNo, &lint, &frac)) {
            longIntegerToString(&lint, 10, tmpString);
            longIntegerFree(&lint);
            stringToReal(tmpString, result, c);
            return true;
        }
        longIntegerFree(&lint);
    } else if (getRegisterDataType(registerNo) == dtReal34) {
        if (getRegisterAsReal(registerNo, result)) {
            return true;
        }
    }
    displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
    moreInfoOnError("In function fnXfn:getLongintegerRegisterAsReal1071:", "Invalid input register", null, null);
    return false;
}

// ===========================================================================
// getAngleModeForRegister3r / getAngleModeForArithmetic3r
// ===========================================================================
pub export fn getAngleModeForRegister3r(registerNo: calcRegister_t, angleMode: *angularMode_t) linksection(runtime.code_section) callconv(.c) bool {
    if (isXFNregisterValid3r(registerNo)) {
        if (getRegisterDataType(registerNo) == dtLongInteger) {
            angleMode.* = amNone;
            return false;
        }
        if (!inputAngleError3r(registerNo)) {
            angleMode.* = if (inputAngleMode3r(registerNo) == amNone) currentAngularMode else inputAngleMode3r(registerNo);
            return true;
        }
    } else {
        displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnXfn:getAngleModeForRegister3r:", "Invalid input angle register", null, null);
    }
    return false;
}

fn getAngleModeForArithmetic3r(registerNo: calcRegister_t, angleMode: *angularMode_t) linksection(runtime.code_section) bool {
    if (isXFNregisterValid3r(registerNo)) {
        if (getRegisterDataType(registerNo) == dtLongInteger) {
            angleMode.* = amNone;
            return false;
        }
        if (!inputAngleError3r(registerNo)) {
            angleMode.* = inputAngleMode3r(registerNo);
            return true;
        }
    } else {
        displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnXfn:getAngleModeForArithmetic3r:", "Invalid input angle register", null, null);
    }
    return false;
}

fn validateExponent(x: *const real_t) linksection(runtime.code_section) bool {
    if (realGetExponent(x) > maxAllowedDigits) {
        return false;
    }
    return true;
}

// ===========================================================================
// readThreeRegisters
// ===========================================================================
fn readThreeRegisters(registerNo: calcRegister_t, result: *real_t, temporary: *real_t, c: *realContext_t) linksection(runtime.code_section) bool {
    var addend_b: BigReal(1071) = undefined;
    const addend = addend_b.ptr();
    var full: realContext_t = c.*;
    full.digits = maxContextDigits; // the registers are read at the full width, so the fused multiply-add is the one rounding to the digits of c
    full.emax = 999999; // the product is exact whatever its exponent; overflow and underflow happen at the fused multiply-add, in c
    full.emin = -999999;
    if (!getLongintegerRegisterAsReal1071(registerNo + 0, temporary, &full)) {
        return false;
    }
    if (!getLongintegerRegisterAsReal1071(registerNo + 1, result, &full)) { // check for long integer first, to first have that error message if invalid number
        return false;
    }
    if (!getLongintegerRegisterAsReal1071(registerNo + 2, addend, &full)) {
        return false;
    }
    realFMA(temporary, result, addend, result, c);
    realSetZero(temporary);
    return true;
}

// ===========================================================================
// getCombinedParameter
// ===========================================================================
fn getCombinedParameter(param: c_int, registerNo: calcRegister_t, combined: *real_t, temporary: *real_t, angleMode: *angularMode_t, c: *realContext_t) linksection(runtime.code_section) bool {
    if (!getAngleModeForRegister3r(registerNo, angleMode) and getRegisterDataType(registerNo) != dtLongInteger) {
        displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnXfn:getCombinedParameter:", "Invalid input registers: getAngleModeForRegister3r ", null, null);
        return false;
    }
    if (!readThreeRegisters(registerNo, combined, temporary, c)) {
        displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnXfn:getCombinedParameter:", "Invalid input registers: readThreeRegisters", null, null);
        return false;
    }
    if (!validateExponent(combined)) {
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        if (runtime.extra_info_on_calc_error) {
            var buffer: [ERROR_MESSAGE_LENGTH]u8 = undefined;
            const message = runtime.bufPrintZ(&buffer, "Total VAR{d} = r{d}*r{d}+r{d} exceeds the maximum exponent {d} > {d}", .{
                param,
                registerNo,
                registerNo + 1,
                registerNo + 2,
                realGetExponent(combined),
                maxAllowedDigits,
            }) catch "";
            moreInfoOnError("In function fnXfn:getCombinedParameter:", message, null, null);
        }
        return false;
    }
    return true;
}

// ===========================================================================
// getSingleParameter
// ===========================================================================
fn getSingleParameter(registerNo: calcRegister_t, combined: *real_t, angleMode: *angularMode_t, c: *realContext_t) linksection(runtime.code_section) bool {
    angleMode.* = if (registerIsNoAngle(registerNo)) amNone else getRegisterAngularMode(registerNo);

    if (!getLongintegerRegisterAsReal1071(registerNo, combined, c)) {
        displayCalcErrorMessage(ERROR_INPUT_DATA_TYPE_NOT_MATCHING, ERR_REGISTER_LINE);
        moreInfoOnError("In function fnXfn:getSingleParameter:", "Invalid input registers: getLongintegerRegisterAsReal1071", null, null);
        return false;
    }
    if (!validateExponent(combined)) {
        displayCalcErrorMessage(ERROR_ARG_EXCEEDS_FUNCTION_DOMAIN, ERR_REGISTER_LINE);
        if (runtime.extra_info_on_calc_error) {
            var buffer: [ERROR_MESSAGE_LENGTH]u8 = undefined;
            const message = runtime.bufPrintZ(&buffer, "Total VAR = r{d} exceeds the maximum exponent {d} > {d}", .{
                registerNo,
                realGetExponent(combined),
                maxAllowedDigits,
            }) catch "";
            moreInfoOnError("In function fnXfn:getSingleParameter:", message, null, null);
        }
        return false;
    }
    return true;
}

// ===========================================================================
// registerFMAOutputString
// ===========================================================================
pub export fn registerFMAOutputString(regist: calcRegister_t, prefix: [*:0]const u8, displayString: [*]u8) linksection(runtime.code_section) callconv(.c) bool {
    if (comptime !runtime.option_xfn_1000) return false;
    var angle: angularMode_t = undefined;
    var tmp1_b: BigReal(1071) = undefined;
    var tmp2_b: BigReal(1071) = undefined;
    const tmp1 = tmp1_b.ptr();
    const tmp2 = tmp2_b.ptr();
    var c: realContext_t = runtime.ctxtReal75;
    c.digits = 1000;
    c.round = runtime.roundingModeTable[runtime.displayRoundingMode]; // the SHOW string is X x Y + Z rounded once to 1000 digits by DRM
    if (getCombinedParameter(1, regist, tmp1, tmp2, &angle, &c)) {
        _ = strcpy(displayString, prefix);
        realSCIToDisplayString(tmp1, displayString + strlen(displayString), 1000, 0, tmpString, 2560);
        if (realGetExponent(tmp1) > 672 or tmp1.digits > 672) {
            replaceSeparatorWithFigureSpace(displayString);
        }
        return true;
    }
    return false;
}

// registerFMAOutputPlainString: like registerFMAOutputString but emits the value
// in a plain mantissa+"E±exp" form (trailing zeros dropped) for data-file export.
// Faithful port of saveRestoreCalcState.c's helper of the same name.
pub export fn registerFMAOutputPlainString(regist: calcRegister_t, prefix: [*:0]const u8, displayString: [*]u8) linksection(runtime.code_section) callconv(.c) bool {
    // xfn.c defines this only inside `#else //OPTION_XFN_1000`; unlike its
    // sibling registerFMAOutputString it has no entry in the stub block, because
    // its one caller -- the RXFN arm of saveRestoreCalcState.c's
    // registerToSaveString -- is itself inside `#if defined(OPTION_XFN_1000)`
    // and disappears with it. z47 keeps the symbol for a shared link and
    // answers the sibling stub's `false`.
    if (comptime !runtime.option_xfn_1000) return false;
    var angle: angularMode_t = undefined;
    var tmp1_b: BigReal(1071) = undefined;
    var tmp2_b: BigReal(1071) = undefined;
    const tmp1 = tmp1_b.ptr();
    const tmp2 = tmp2_b.ptr();
    var c: realContext_t = runtime.ctxtReal75;
    c.digits = 1034;
    c.round = runtime.roundingModeTable[runtime.displayRoundingMode]; // the plain string is X x Y + Z rounded once to 1034 digits by DRM
    if (getCombinedParameter(1, regist, tmp1, tmp2, &angle, &c)) {
        _ = strcpy(displayString, prefix);
        if (realIsNaN(tmp1) or realIsInfinite(tmp1) or realIsZero(tmp1)) {
            // zero / infinity / NaN have no coefficient/exponent split: print untouched
            realToString(tmp1, displayString + strlen(displayString));
        } else {
            _ = decNumberReduce(tmp1, tmp1, &c); // drop trailing zeros: significant digits only
            const sciExp: i32 = tmp1.exponent + tmp1.digits - 1; // power of the leading digit
            tmp1.exponent = 1 - tmp1.digits; // one digit . rest, so decNumber prints it plainly
            realToString(tmp1, displayString + strlen(displayString));
            abi.fmtCStr(displayString + strlen(displayString), "E{s}{d}", .{ if (sciExp >= 0) @as([*:0]const u8, "+") else @as([*:0]const u8, "-"), @abs(@as(i64, sciExp)) });
        }
        return true;
    }
    return false;
}

// ===========================================================================
// registerMultiplyAddToReal34
// ===========================================================================

/// X x Y + Z of the triple at regist, rounded once to the digits of c, as a
/// real34. The XFN view line and registerFMA take their value from here.
pub export fn registerMultiplyAddToReal34(regist: calcRegister_t, result: *real34_t, c: *realContext_t) linksection(runtime.code_section) callconv(.c) bool {
    if (comptime !runtime.option_xfn_1000) return false;
    var tmp1_b: BigReal(1071) = undefined;
    var tmp2_b: BigReal(1071) = undefined;
    const tmp1 = tmp1_b.ptr();
    const tmp2 = tmp2_b.ptr();
    if (readThreeRegisters(regist, tmp1, tmp2, c)) { // X x Y + Z rounded once to the digits of c
        realToReal34(tmp1, result);
        return true;
    }
    return false;
}

// ===========================================================================
// fnDrop3
// ===========================================================================
fn fnDrop3() linksection(runtime.code_section) void {
    fnDrop(NOPARAM);
    fnDrop(NOPARAM);
    fnDrop(NOPARAM);
    _ = reallocateRegister(REGISTER_T, dtReal34, REAL34_SIZE_IN_BYTES, amNone);
    real34SetZero(registerReal34Data(REGISTER_T));
    _ = reallocateRegister(REGISTER_A, dtReal34, REAL34_SIZE_IN_BYTES, amNone);
    real34SetZero(registerReal34Data(REGISTER_A));
    _ = reallocateRegister(REGISTER_B, dtReal34, REAL34_SIZE_IN_BYTES, amNone);
    real34SetZero(registerReal34Data(REGISTER_B));
}

const real34_t = runtime.real34_t;
extern fn decQuadZero(destination: *real34_t) *real34_t;
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
const registerReal34Data = abi.registerReal34;

// ===========================================================================
// fnXShow
// ===========================================================================
const MNU_XXFCNS: i16 = 3143; // items.h
extern fn showSoftmenu(id: i16) void;
extern fn fnC47Show(fnShow_param: u16) void;
pub export fn fnXShow(unusedButMandatoryParameter: u16) linksection(runtime.code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime !runtime.option_xfn_1000) return;
    showSoftmenu(-MNU_XXFCNS);
    fnC47Show(NOPARAM);
}

// ===========================================================================
// fnXXfn
// ===========================================================================
pub export fn fnXXfn(function: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    var ErrorLocation: c_int = 0;
    const functionType = lookupFunctionId(function);
    const functionAngle = lookupFunctionAngle(function);
    if (functionType == XFN_NOTFOUND) {
        ErrorLocation = 11;
    }
    doXfn(REGISTER_X, function, functionType, functionAngle, 0, ErrorLocation);
}

// ===========================================================================
// fnXfnIndirect (static)
// ===========================================================================
fn fnXfnIndirect(registerNo: calcRegister_t, function: u16, functionParam: u16) linksection(runtime.code_section) void {
    var ErrorLocation: c_int = 0;
    const functionType = lookupFunctionId(function);
    const functionAngle = lookupFunctionAngle(function);
    if (functionType == XFN_NOTFOUND) {
        ErrorLocation = 14;
    }
    if ((functionType == FT_NILADIC) or (functionType == FT_SINGLEX) or
        (functionType == FT_MONADIC and (registerNo <= FIRST_LETTERED_REGISTER - 3 or (registerNo >= FIRST_LETTERED_REGISTER and registerNo <= (LAST_SPARE_REGISTER + 1) - 3))) or
        (functionType == FT_DYADIC and (registerNo <= FIRST_LETTERED_REGISTER - 6 or (registerNo >= FIRST_LETTERED_REGISTER and registerNo <= (LAST_SPARE_REGISTER + 1) - 6))))
    {
        doXfn(registerNo, function, functionType, functionAngle, functionParam, ErrorLocation);
        return;
    }
    displayCalcErrorMessage(ERROR_UNDEF_SOURCE_VAR, ERR_REGISTER_LINE);
    if (runtime.extra_info_on_calc_error) {
        var buffer: [ERROR_MESSAGE_LENGTH]u8 = undefined;
        const message = runtime.bufPrintZ(&buffer, "Specified register numbers out of range: {d}", .{registerNo}) catch "";
        moreInfoOnError("In function fnXfnIndirect:", message, null, null);
    }
}

// ===========================================================================
// fnXXfn_* trampolines
// ===========================================================================
pub export fn fnXXfn_ToDEG(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_DEG2_XFN), 0);
}
pub export fn fnXXfn_ToRAD(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_RAD2_XFN), 0);
}
pub export fn fnXXfn_sin(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_sin_XFN), 0);
}
pub export fn fnXXfn_cos(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_cos_XFN), 0);
}
pub export fn fnXXfn_tan(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_tan_XFN), 0);
}
pub export fn fnXXfn_pi(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_pi_XFN), 0);
}
pub export fn fnXXfn_atan2(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_atan2_XFN), 0);
}
pub export fn fnXXfn_arcsin(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_arcsin_XFN), 0);
}
pub export fn fnXXfn_arccos(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_arccos_XFN), 0);
}
pub export fn fnXXfn_arctan(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_arctan_XFN), 0);
}
pub export fn fnXXfn_LN(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_LN_XFN), 0);
}
pub export fn fnXXfn_LOG(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_LOG_XFN), 0);
}
pub export fn fnXXfn_EXP(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_EXP_XFN), 0);
}
pub export fn fnXXfn_10X(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_10X_XFN), 0);
}
pub export fn fnXXfn_POWER(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_POWER_XFN), 0);
}
pub export fn fnXXfn_SQRT(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_SQRT_XFN), 0);
}
pub export fn fnXXfn_1ONX(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_1ONX_XFN), 0);
}
pub export fn fnXXfn_ADD(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_ADD_XFN), 0);
}
pub export fn fnXXfn_SUB(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_SUB_XFN), 0);
}
pub export fn fnXXfn_MULT(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_MULT_XFN), 0);
}
pub export fn fnXXfn_DIV(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_DIV_XFN), 0);
}
pub export fn fnXXfn_MOD(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_MOD_XFN), 0);
}
pub export fn fnXXfn_MODANG(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_MODANG_XFN), 0);
}
pub export fn fnXXfn_TO(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_TO_XFN), 0);
}
pub export fn fnXXfn_DRG(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_DRG_XFN), 0);
}
pub export fn fnXXfn_SQR(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_SQR_XFN), 0);
}
pub export fn fnXXfn_YRTX(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_XTHROOT_XFN), 0);
}
pub export fn fnXXfn_RDP(digits: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(REGISTER_X, @intCast(ITM_RDP_XFN), digits);
}
pub export fn fnXXfn_RSD(digits: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(REGISTER_X, @intCast(ITM_RSD_XFN), digits);
}
pub export fn fnXXfn_CHS(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_CHS_XFN), 0);
}
pub export fn fnXXfn_ABS(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_ABS_XFN), 0);
}
pub export fn fnXXfn_toREAL(registerNo: u16) linksection(runtime.code_section) callconv(.c) void {
    if (comptime !runtime.option_xfn_1000) return;
    fnXfnIndirect(@intCast(registerNo), @intCast(ITM_toREAL_XFN), 0);
}

// ===========================================================================
// doXfn (static dispatcher)
// ===========================================================================
fn doXfn(registerNo: calcRegister_t, function: c_int, functionType: c_int, functionAngle: c_int, functionParam: u16, ErrorLocation: c_int) linksection(runtime.code_section) void {
    if (ErrorLocation != 0 or function == XFN_NOTFOUND or functionType == XFN_NOTFOUND) {
        // goto noFunction
        noFunction(function, ErrorLocation);
        return;
    }

    if (!saveLastX()) {
        return;
    }

    var paramX_b: BigReal(1071) = undefined;
    var paramY_b: BigReal(1071) = undefined;
    var paramTemp_b: BigReal(1071) = undefined;
    const paramX = paramX_b.ptr();
    const paramY = paramY_b.ptr();
    const paramTemp = paramTemp_b.ptr();
    realSetZero(paramX);

    var c: realContext_t = runtime.ctxtReal75;
    c.digits = xfnWorkingDigits(); // the XSDIGS working width, so exp, log and the other decNumber ops stop at XSDIGS plus the guard
    var cWide: realContext_t = runtime.ctxtReal75;
    cWide.digits = maxContextDigits; // routes trig and arctrig to the XFN 1071 engine; their precision comes from xfnWorkingDigits inside it

    var angleMode: angularMode_t = currentAngularMode;
    var tmpAngle: angularMode_t = undefined;

    if (functionType == FT_NILADIC) {
        // no input needed, continue
    } else if (functionType == FT_SINGLEX) {
        if (!getSingleParameter(registerNo, paramX, &angleMode, &c)) {
            return;
        }
    } else if (functionType == FT_MONADIC or functionType == FT_DYADIC or functionType == FT_MONADICOUT1) {
        if (!getCombinedParameter(1, registerNo, paramX, paramTemp, &angleMode, &c)) {
            return;
        }
        if (functionType == FT_DYADIC) {
            if (!getCombinedParameter(2, registerNo + 3, paramY, paramTemp, &tmpAngle, &c)) {
                return;
            }
        }
        if (functionAngle == FORCEANG and angleMode == amNone) {
            angleMode = currentAngularMode;
        }
    } else {
        noFunction(function, 3);
        return;
    }

    if (realIsSpecial(paramX)) {
        realSetNaN(paramX);
    } else {
        switch (function) {
            // NILADIC
            ITM_pi_XFN => {
                realCopy(const1071_pi(), paramX);
            },
            // MONADIC
            ITM_RAD2_XFN => {
                if (inputIsNoAngle3r(registerNo)) {
                    angleMode = amRadian;
                } else {
                    if (!inputAngleError3r(registerNo) and angleMode != amRadian) {
                        realDivide(paramX, modulus(angleMode), paramX, &c);
                        realMultiply(paramX, modulus(amRadian), paramX, &c);
                    }
                    angleMode = amRadian;
                }
            },
            ITM_DEG2_XFN => {
                if (inputIsNoAngle3r(registerNo)) {
                    angleMode = amDegree;
                } else {
                    if (!inputAngleError3r(registerNo) and angleMode != amDegree) {
                        realDivide(paramX, modulus(angleMode), paramX, &c);
                        realMultiply(paramX, modulus(amDegree), paramX, &c);
                    }
                    angleMode = amDegree;
                }
            },
            ITM_DRG_XFN => {
                if (registerIsNoAngle(registerNo)) { // a value with no unit takes ADM, or DEG for D.MS, and keeps its number
                    angleMode = if (currentAngularMode == amDMS) amDegree else currentAngularMode;
                    if (comptime runtime.option_drg_cfg) {
                        drgAutoAdm(@intCast(angleMode));
                    }
                } else {
                    // The next unit the DRG menu chose; D.MS is never chosen, and DEG takes its place.
                    const nextAngleMode: angularMode_t = if (comptime runtime.option_drg_cfg)
                        @intCast(drgXfnUnit(@intCast(angleMode)))
                    else if (angleMode == amDegree) amRadian else if (angleMode == amRadian) amGrad else if (angleMode == amGrad) amMultPi else if (angleMode == amMultPi) amDegree else amDegree;
                    if (angleMode != nextAngleMode) {
                        realDivide(paramX, modulus(angleMode), paramX, &c);
                        realMultiply(paramX, modulus(nextAngleMode), paramX, &c);
                    }
                    angleMode = nextAngleMode;
                }
            },
            ITM_sin_XFN, ITM_cos_XFN, ITM_tan_XFN => {
                var aa_b: BigReal(1071) = undefined;
                var bb_b: BigReal(1071) = undefined;
                const aa = aa_b.ptr();
                const bb = bb_b.ptr();
                realSetZero(aa);
                realSetZero(bb);
                if (function == ITM_sin_XFN) {
                    C47Cvt2RadSinCosTan1071(paramX, angleMode, paramX, null, null, &cWide);
                } else if (function == ITM_cos_XFN) {
                    C47Cvt2RadSinCosTan1071(paramX, angleMode, null, paramX, null, &cWide);
                } else if (function == ITM_tan_XFN) {
                    C47Cvt2RadSinCosTan1071(paramX, angleMode, aa, bb, paramX, &cWide);
                }
            },
            ITM_arcsin_XFN => {
                C47_WP34S_Asin1071(paramX, paramX, &cWide);
                convertAngleFromTo(paramX, amRadian, currentAngularMode, &c);
            },
            ITM_arccos_XFN => {
                C47_WP34S_Acos1071(paramX, paramX, &cWide);
                convertAngleFromTo(paramX, amRadian, currentAngularMode, &c);
            },
            ITM_arctan_XFN => {
                C47_WP34S_Atan1071(paramX, paramX, &cWide);
                convertAngleFromTo(paramX, amRadian, currentAngularMode, &c);
            },
            ITM_LN_XFN => {
                realLn(paramX, paramX, &c);
            },
            ITM_LOG_XFN => {
                realLog10Dec(paramX, paramX, &c);
            },
            ITM_EXP_XFN => {
                realExp(paramX, paramX, &c);
            },
            ITM_10X_XFN => {
                realPower(const_10(), paramX, paramX, &c);
            },
            ITM_SQRT_XFN => {
                realSquareRoot(paramX, paramX, &c);
            },
            ITM_SQR_XFN => {
                realMultiply(paramX, paramX, paramX, &c);
            },
            ITM_1ONX_XFN => {
                realDivide(const_1(), paramX, paramX, &c);
            },
            ITM_MODANG_XFN => {
                if (angleMode == amRadian) {
                    math_wp34s.mod2Pi(paramX, paramX, &c);
                } else {
                    math_wp34s.WP34S_Mod(paramX, modulus(angleMode), paramX, &c);
                }
            },
            ITM_RDP_XFN => {
                math_rdp.roundToDecimalPlace(paramX, paramX, functionParam, &c);
            },
            ITM_RSD_XFN => {
                math_rsd.roundToSignificantDigits(paramX, paramX, functionParam, &c);
            },
            ITM_CHS_XFN => {
                if (!realIsNaN(paramX)) {
                    realChangeSign(paramX);
                }
            },
            ITM_ABS_XFN => {
                if (!realIsNaN(paramX)) {
                    realSetPositiveSign(paramX);
                }
            },
            // SINGLE REG
            ITM_toREAL_XFN, ITM_TO_XFN => {
                // paramX input ->> output
            },
            // DYADIC
            ITM_ADD_XFN => {
                realAdd(paramY, paramX, paramX, &c);
            },
            ITM_SUB_XFN => {
                realSubtract(paramY, paramX, paramX, &c);
            },
            ITM_POWER_XFN => {
                realPower(paramY, paramX, paramX, &c);
            },
            ITM_XTHROOT_XFN => {
                realDivide(const_1(), paramX, paramX, &c);
                realPower(paramY, paramX, paramX, &c);
            },
            ITM_MULT_XFN => {
                realMultiply(paramY, paramX, paramX, &c);
            },
            ITM_DIV_XFN => {
                realDivide(paramY, paramX, paramX, &c);
            },
            ITM_MOD_XFN => {
                math_wp34s.WP34S_BigMod(paramY, paramX, paramX, &c);
            },
            ITM_atan2_XFN => {
                C47_WP34S_Atan2_1071(paramY, paramX, paramX, &cWide);
                convertAngleFromTo(paramX, amRadian, currentAngularMode, &c);
            },
            else => {
                noFunction(function, 5);
                return;
            },
        }
    }

    // Step 00: Handle the angle
    switch (function) {
        ITM_arcsin_XFN, ITM_arccos_XFN, ITM_arctan_XFN, ITM_atan2_XFN => {
            angleMode = currentAngularMode;
        },
        ITM_RAD2_XFN, ITM_DEG2_XFN, ITM_DRG_XFN => {
            // leave angleMode, it is set in the function
        },
        ITM_ADD_XFN, ITM_SUB_XFN, ITM_MULT_XFN => {
            if (!getAngleModeForArithmetic3r(registerNo + 3, &angleMode)) {
                if (!getAngleModeForArithmetic3r(registerNo, &angleMode)) {
                    angleMode = amNone;
                }
            }
        },
        ITM_TO_XFN => {
            angleMode = amNone;
        },
        else => {
            angleMode = amNone;
        },
    }

    // Step 0: Prep the stack
    if ((functionType == FT_MONADIC or functionType == FT_DYADIC or functionType == FT_MONADICOUT1) and registerNo == REGISTER_X and lastErrorCode == 0) {
        fnDrop3();
    } else if (functionType == FT_SINGLEX) {
        fnDrop(NOPARAM);
    }

    // output processing
    if (functionType == FT_MONADICOUT1) {
        processResultantReal(@bitCast(registerNo), function, functionType, paramX, paramY, paramTemp, &angleMode, &tmpAngle);
    } else {
        processResultantLongReal(@bitCast(registerNo), function, functionType, paramX, paramY, paramTemp, &angleMode, &tmpAngle);
    }

    return;
}

/// Port of xfn.c `processResultantLongReal` -- the three-register long-real result
/// writer, shared by doXfn and by saveRestoreCalcState.c's `restoreRegister`.
///
/// WHY IT IS A SEPARATE, EXPORTED FUNCTION. In c43 this is
/// file-scope and non-static precisely so `restoreRegister` can call it to
/// reconstruct an "RXFN" register from a state or data file. The z47 port had
/// INLINED it into doXfn, so nothing outside xfn could reach it -- and
/// restoreRegister's RXFN branch went missing with it. The result was an
/// asymmetry c43 does not have: z47 WRITES "RXFN" registers
/// (calc_state_register_codec.zig) and could not read them back, so a long-real
/// X survived a save and came back as "to be coded!". Compiling c43's
/// saveRestoreCalcState.c as the calc-state oracle exposed it as an undefined
/// symbol.
///
/// `registerNo` and `function` are unused here, exactly as in c43 (they survive
/// in the signature for the DEBUG_XFN blocks). Keeping the shape means a resync
/// diff of this function against xfn.c still lines up.
pub export fn processResultantLongReal(
    registerNo: u16,
    function: c_int,
    functionType: c_int,
    paramX: *real_t,
    paramY: *real_t,
    paramTemp: *real_t,
    angleMode: *angularMode_t,
    tmpAngle: *angularMode_t,
) linksection(runtime.code_section) callconv(.c) void {
    _ = registerNo;
    _ = function;

    var tmpR: real_t = undefined;

    var c: realContext_t = runtime.ctxtReal75;
    c.digits = maxContextDigits;

    // Clip to XSDIGS significant digits (up to 1034 digits)
    var cc: realContext_t = runtime.ctxtReal75;
    cc.digits = if (xSignificantDigits == 0 or xSignificantDigits > 1034) 1034 else xSignificantDigits; // XSDIGS significant digits, 0 means the default 1034
    cc.round = DEC_ROUND_HALF_UP; // the result is clipped to XSDIGS digits, fixed half up
    realPlus(paramX, paramX, &cc);

    // Step 1: Send a 0 addition term to the stack output
    setSystemFlagAslift();
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    realSetZero(&tmpR);
    convertRealToReal34ResultRegister(&tmpR, REGISTER_X);
    adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);

    // Step 2: Send integer part to stack output
    setSystemFlagAslift();
    liftStack();
    var integerOutput: mpz_struct = undefined;
    longIntegerInit(&integerOutput);
    decomposeReal(paramX, &integerOutput, paramY, &c);
    convertLongIntegerToLongIntegerRegister(&integerOutput, REGISTER_X);
    longIntegerFree(&integerOutput);

    // Step 3: Send real multiplier to the stack output
    setSystemFlagAslift();
    liftStack();
    realPlus(paramY, &tmpR, &runtime.ctxtReal75);
    convertRealToResultRegister(&tmpR, REGISTER_X, angleMode.*);
    adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);

    // Step 4: update difference term; re-using paramY.
    // FT_EXTERNAL belongs in this set: it is the restoreRegister caller, and the
    // inlined copy this replaced had dropped it along with the caller.
    if (functionType == FT_NILADIC or functionType == FT_MONADIC or
        functionType == FT_DYADIC or functionType == FT_EXTERNAL)
    {
        if (!getCombinedParameter(1, REGISTER_X, paramY, paramTemp, tmpAngle, &c)) {
            return;
        }
        realSubtract(paramX, paramY, paramY, &c);
        realPlus(paramY, &tmpR, &runtime.ctxtReal75);
        convertRealToResultRegister(&tmpR, REGISTER_Z, amNone);
    }

    // Step 6: drop T, A, B for a successful dyadic function (C xfn.c)
    if (lastErrorCode == 0 and functionType == FT_DYADIC) {
        fnDropT(NOPARAM);
        fnDropT(NOPARAM);
        fnDropT(NOPARAM);
    }
}

/// The single-real result writer for FT_MONADICOUT1: the value, rounded once to
/// 34 digits by the display rounding mode, is pushed to X as a real34, and on
/// success the two registers above it are dropped.
fn processResultantReal(
    registerNo: u16,
    function: c_int,
    functionType: c_int,
    paramX: *real_t,
    paramY: *real_t,
    paramTemp: *real_t,
    angleMode: *angularMode_t,
    tmpAngle: *angularMode_t,
) linksection(runtime.code_section) void {
    _ = registerNo;
    _ = function;
    _ = functionType;
    _ = paramY;
    _ = paramTemp;
    _ = tmpAngle;

    var c: realContext_t = runtime.ctxtReal34;
    c.round = runtime.roundingModeTable[runtime.displayRoundingMode]; // the SHOW string is X x Y + Z rounded once to 34 digits by DRM

    realPlus(paramX, paramX, &c);

    setSystemFlagAslift();
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNone);
    convertRealToResultRegister(paramX, REGISTER_X, angleMode.*);
    adjustResult(REGISTER_X, false, false, REGISTER_X, -1, -1);

    // drop the two registers above X on success
    if (lastErrorCode == 0) {
        runtime.fnDropY(NOPARAM);
        runtime.fnDropY(NOPARAM);
    }
}

// The location code is the only thing that tells the four `goto noFunction`
// sites apart, so it travels with the call as it does upstream.
fn noFunction(function: c_int, location: c_int) linksection(runtime.code_section) void {
    displayCalcErrorMessage(ERROR_UNDEFINED_OPCODE, ERR_REGISTER_LINE);
    if (runtime.extra_info_on_calc_error) {
        var buffer: [ERROR_MESSAGE_LENGTH]u8 = undefined;
        const message = runtime.bufPrintZ(&buffer, "Incorrect function code {d} (location {d})", .{ function, location }) catch "";
        moreInfoOnError("In function doXfn:", message, null, null);
    }
}
