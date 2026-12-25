// SPDX-License-Identifier: GPL-3.0-only
const consts = abi.constants;
//
// Zig owner for src/c47/dateTime.c: the date/time layer. It hosts Julian-day
// composition/decomposition (composeJulianDay/decomposeJulianDay and the
// Gregorian/Julian halves), leap-year/valid-day checks, the day-of-week and
// week-of-year computations, the date/time fn* commands, the RTC date/time
// get/set, the date/time display-string formatters, and the DMCP date and
// 24-hour clock settings kept in step with DMY/MDY/YMD and TDM24. It is exercised by the
// testSuite (dToJ, jToDT, dtToJ, dateTo, toDate, xToDate, day/month/year/wday,
// HMStoTM, HRtoTM, addition_date, isLeap...), so correctness is verified by
// `zig build test`.
//
// This is a faithful, line-by-line port of the C. It re-declares the shared
// patterns from the registerValueConversions owner (the constants blob with
// cst34()/cstR() accessors, the real34/real op wrappers, reg34(), the
// dt_t/tm_t structs, extra_info-gated moreInfoOnError) — that owner is a sibling
// whose private decls cannot be imported, so they are repeated here with
// identical definitions.
//
// The helpers composeJulianDay/decomposeJulianDay/isValidDay/internalDateToJulianDay
// are exported with C linkage and exact ABI because the registerValueConversions
// owner imports them as externs.

const builtin = @import("builtin");
const std = @import("std");
const frontier_debug = @import("../debug.zig");
const frontier_build_options = @import("frontier_build_options");

// Cold date/time code (interactive, infrequent) runs from executable QSPI on
// the flash-limited old_hw DM42 (XIP), keeping pkg1 main FLASH free for
// always-on owners. Host/dmcp5/macos use the normal section (no-op there).
const code_section = abi.codeSection(frontier_build_options.dmcp_build and frontier_build_options.old_hw);
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const dmcp_build: bool = frontier_build_options.dmcp_build;
const old_hw: bool = frontier_build_options.old_hw;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const DECNUMUNITS = 25;
const abi = @import("abi"); // shared ABI bindings
const rom = @import("dmcp_rom");
const frontier_addons = @import("../extensions/addons.zig");
const frontier_conversion_angles = @import("conversion_angles.zig");
const frontier_bufferize = @import("../display/bufferize.zig");
const frontier_error = @import("../error.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const real_t = abi.Real;
const real34_t = abi.Real34;
const realContext_t = abi.RealContext;

const calcRegister_t = i16;
const angularMode_t = c_int;

// GMP mpz_struct. The limb width == pointer width on every z47 target (64-bit on
// Linux and Win64, 32-bit on ARM32 firmware) — NOT c_ulong, which is 32-bit on Win64.
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;

// ---------------------------------------------------------------------------
// Constants / enum values
// ---------------------------------------------------------------------------
const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtTime: u32 = 3;
const dtDate: u32 = 4;

const amNone: angularMode_t = 5;
const amAngleMask: u32 = 15;
const amNoneU: u32 = @bitCast(amNone);

const REGISTER_X: calcRegister_t = 100;
const REGISTER_Y: calcRegister_t = 101;
const REGISTER_Z: calcRegister_t = 102;
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;
const TEMP_REGISTER_1: calcRegister_t = 135;

const REAL34_SIZE_IN_BLOCKS: u16 = 4;

const ERROR_NONE: u8 = 0;
const ERROR_BAD_TIME_OR_DATE_INPUT: u8 = 2;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;

const DEC_ROUND_HALF_UP: c_int = 2;
const DEC_ROUND_DOWN: c_int = 5;
const DEC_ROUND_FLOOR: c_int = 6;

const FLAG_TDM24: c_int = 0x8000;
const FLAG_SPCRES: c_int = 0x8017;
const FLAG_YMD: c_int = 0xc001;
const FLAG_DMY: c_int = 0xc002;
const FLAG_MDY: c_int = 0xc003;
const FLAG_ASLIFT: c_uint = 0xc023;

const ITM_DMY: u16 = 1453;
const ITM_MDY: u16 = 1528;
const ITM_YMD: u16 = 1649;
const ITM_HRtoTM: i16 = 1686;
const ITM_JUL_GREG_1582: u16 = 2147;
const ITM_JUL_GREG_1752: u16 = 2148;
const ITM_JUL_GREG_1873: u16 = 2149;
const ITM_JUL_GREG_1949: u16 = 2150;
const ITM_WOY_ISO: u16 = 2501;
const ITM_WOY_US: u16 = 2502;
const ITM_WOY_ME: u16 = 2503;
const NOPARAM: u16 = 9876;

const YY_TRACKING: u16 = 1;
const YY_OFF: u16 = 2;
const YY_MASK_TRACKING: u16 = 0x4000;
const YY_MASK_OFF: u16 = 0x8000;

const TI_FALSE: u8 = 12;
const TI_DAY_OF_WEEK: u8 = 36;
const TI_DAY_OF_WEEK_42: u8 = 180;
const TI_DISP_JULIAN: u8 = 83;
const TI_DISP_WOY: u8 = 118;
const TI_WOY: u8 = 120;
const TI_WOY_RULE: u8 = 121;

const CM_NIM: u8 = 2;

// ---------------------------------------------------------------------------
// Constant blob
// ---------------------------------------------------------------------------

// const34_* named pointers (match the C macros that name these blob entries).
const const34_43200 = consts.const34_43200();
const const34_86400 = consts.const34_86400();
const const34_2 = consts.const34_2();
const const34_28 = consts.const34_28();
const const34_400 = consts.const34_400();
const const34__4712 = consts.const34__4712();
const const34_1 = consts.const34_1();
const const_1 = consts.const_1();
const const_1on2 = consts.const_1on2();
extern fn realSetZero(value: *real_t) void;
extern fn realCompareGreaterEqual(a: *const real_t, b: *const real_t) bool;
const const34_31 = consts.const34_31();
const const34_12 = consts.const34_12();
const const34_14 = consts.const34_14();
const const34_4800 = consts.const34_4800();
const const34_1461 = consts.const34_1461();
const const34_4 = consts.const34_4();
const const34_367 = consts.const34_367();
const const34_4900 = consts.const34_4900();
const const34_100 = consts.const34_100();
const const34_3 = consts.const34_3();
const const34_9 = consts.const34_9();
const const34_7 = consts.const34_7();
const const34_5001 = consts.const34_5001();
const const34_275 = consts.const34_275();
const const34_1729777 = consts.const34_1729777();
const const34_1401 = consts.const34_1401();
const const34_274277 = consts.const34_274277();
const const34_146097 = consts.const34_146097();
const const34_38 = consts.const34_38();
const const34_153 = consts.const34_153();
const const34_5 = consts.const34_5();
const const34_4716 = consts.const34_4716();
const const34_1on2 = consts.const34_1on2();
const const34_24 = consts.const34_24();
const const34_3600 = consts.const34_3600();
const const34_60 = consts.const34_60();
const const34_maxDate = consts.const34_maxDate();
const const34_maxTime = consts.const34_maxTime();
const const34_1e6 = consts.const34_1e6();
const const34_1on10 = consts.const34_1on10();
const const34_32075 = consts.const34_32075();
const const_86400 = consts.const_86400();

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var firstGregorianDay: u32;
extern var firstDayOfWeek: u8;
extern var firstWeekOfYearDay: u8;
extern var temporaryInformation: u8;
extern var lastCenturyHighUsed: u16;
extern var calcMode: u8;
extern var cancelFilename: bool;
extern var lastErrorCode: u8;
extern var errorMessage: [*c]u8;
extern var ctxtReal34: realContext_t;
extern var ctxtReal39: realContext_t;

// ---------------------------------------------------------------------------
// Linkable function externs
// ---------------------------------------------------------------------------
extern fn reallocateRegister(regist: calcRegister_t, data_type: u32, size_blocks: u16, tag: u32) bool;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;
extern fn getRegisterTag(regist: calcRegister_t) u32;

const c_moreInfoOnError = @extern(*const fn (m1: [*:0]const u8, m2: [*c]const u8, m3: [*c]const u8, m4: [*c]const u8) callconv(.c) void, .{ .name = "moreInfoOnError" });
// errorMessage (above) is the scratch buffer each diagnostic is sprintf'd into.
const ERROR_MESSAGE_LENGTH: usize = 512;
extern fn saveLastX() bool;
extern fn liftStack() void;
extern fn undo() void;
extern fn fnSwapXY(p: u16) void;
extern fn fnDropY(p: u16) void;

extern fn copySourceRegisterToDestRegister(rSource: calcRegister_t, rDest: calcRegister_t) void;

extern fn adjustResult(result: calcRegister_t, dropY: bool, setCpxRes: bool, op1: calcRegister_t, op2: calcRegister_t, op3: calcRegister_t) void;
extern fn getSystemFlag(flag: c_int) bool;
extern fn setSystemFlag(flag: c_uint) void;
extern fn clearSystemFlag(flag: c_uint) void;

// Register conversions provided (exported) by the registerValueConversions owner.

// real34 comparison functions (linkable real externs).
extern fn real34CompareEqual(a: *const real34_t, b: *const real34_t) bool;
extern fn real34CompareGreaterEqual(a: *const real34_t, b: *const real34_t) bool;
extern fn real34CompareLessThan(a: *const real34_t, b: *const real34_t) bool;

// ---------------------------------------------------------------------------
// decNumber / decQuad externs
// ---------------------------------------------------------------------------
extern fn decQuadFromInt32(r: *real34_t, v: i32) *real34_t;
extern fn decQuadFromUInt32(r: *real34_t, v: u32) *real34_t;
extern fn decQuadToInt32(r: *const real34_t, ctx: *realContext_t, round: c_int) i32;
extern fn decQuadToUInt32(r: *const real34_t, ctx: *realContext_t, round: c_int) u32;
extern fn decQuadAdd(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadDivide(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadMultiply(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadSubtract(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadToIntegralValue(r: *real34_t, a: *const real34_t, ctx: *realContext_t, round: c_int) *real34_t;
extern fn decQuadCopyAbs(r: *real34_t, a: *const real34_t) *real34_t;
extern fn decQuadCompare(r: *real34_t, a: *const real34_t, b: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadIsZero(v: *const real34_t) u32;
extern fn decQuadIsNaN(v: *const real34_t) u32;
extern fn decQuadIsInfinite(v: *const real34_t) u32;
extern fn decNumberAdd(res: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberFromInt32(res: *real_t, value: i32) *real_t;
extern fn realCompareLessThan(a: *const real_t, b: *const real_t) bool;
const real34IsSpecial = abi.real34IsSpecial;
fn realAdd(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberAdd(res, a, b, ctx);
}
fn int32ToReal(value: i32, res: *real_t) void {
    _ = decNumberFromInt32(res, value);
}

extern fn decimal128ToNumber(src: *const real34_t, dst: *real_t) *real_t;

extern fn decNumberSubtract(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberMultiply(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;
extern fn decNumberDivide(r: *real_t, a: *const real_t, b: *const real_t, ctx: *realContext_t) *real_t;

// ---------------------------------------------------------------------------
// GMP externs
// ---------------------------------------------------------------------------
extern fn __gmpz_init(p: *mpz_struct) void;
extern fn __gmpz_clear(p: *mpz_struct) void;
extern fn __gmpz_set_ui(p: *mpz_struct, v: c_ulong) void;
const longIntegerInit = __gmpz_init;
const longIntegerFree = __gmpz_clear;
fn uInt32ToLongInteger(v: u32, p: *mpz_struct) void {
    __gmpz_set_ui(p, v);
}

// ---------------------------------------------------------------------------
// DMCP / PC date path
// ---------------------------------------------------------------------------
const dt_t = abi.DateShort;
const tm_t = abi.TimeShort;
const Tm = abi.Tm;
extern fn time(t: ?*i64) i64;
extern fn localtime(t: *const i64) *Tm;
extern fn strftime(buf: [*]u8, max: usize, fmt: [*:0]const u8, tm: *const Tm) usize;
extern fn sprintf(buf: [*]u8, fmt: [*:0]const u8, ...) c_int;
extern fn strcpy(dst: [*]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*]u8, src: [*c]const u8) [*c]u8;

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
fn moreInfoOnError(m1: [*:0]const u8, m2: [*c]const u8) void {
    if (comptime extra_info) c_moreInfoOnError(m1, m2, null, null);
}
// sprintf(errorMessage, fmt, getRegisterDataTypeName(regist, false, false)) —
// every data-type diagnostic in this file names the register that carried the
// wrong type.
inline fn errorMessageWithDataTypeOf(comptime fmt: []const u8, regist: calcRegister_t) void {
    abi.fmtBufZ(errorMessage[0..ERROR_MESSAGE_LENGTH], fmt, .{std.mem.span(frontier_debug.getRegisterDataTypeName(regist, false, false))});
}
const reg34 = abi.registerReal34;
fn getRegisterAngularMode(reg: calcRegister_t) angularMode_t {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}

// real34 bit macros.
fn real34IsNegative(v: *const real34_t) bool {
    return (v.bytes[15] & 0x80) == 0x80;
}
const real34SetNegativeSign = abi.real34SetNegativeSign;
fn real34Copy(src: *const real34_t, dst: *real34_t) void {
    dst.* = src.*;
}
fn real34IsZero(v: *const real34_t) bool {
    return decQuadIsZero(v) != 0;
}
fn real34IsNaN(v: *const real34_t) bool {
    return decQuadIsNaN(v) != 0;
}
fn real34IsInfinite(v: *const real34_t) bool {
    return decQuadIsInfinite(v) != 0;
}

// real34 ops (use &ctxtReal34).
fn uInt32ToReal34(src: u32, dst: *real34_t) void {
    _ = decQuadFromUInt32(dst, src);
}
fn int32ToReal34(src: i32, dst: *real34_t) void {
    _ = decQuadFromInt32(dst, src);
}
fn real34Add(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadAdd(res, a, b, &ctxtReal34);
}
fn real34Subtract(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadSubtract(res, a, b, &ctxtReal34);
}
fn real34Multiply(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadMultiply(res, a, b, &ctxtReal34);
}
fn real34Divide(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadDivide(res, a, b, &ctxtReal34);
}
fn real34CopyAbs(src: *const real34_t, dst: *real34_t) void {
    _ = decQuadCopyAbs(dst, src);
}
fn real34ToIntegralValue(src: *const real34_t, dst: *real34_t, mode: c_int) void {
    _ = decQuadToIntegralValue(dst, src, &ctxtReal34, mode);
}
fn real34Compare(a: *const real34_t, b: *const real34_t, res: *real34_t) void {
    _ = decQuadCompare(res, a, b, &ctxtReal34);
}
fn real34ToInt32(src: *const real34_t) i32 {
    return decQuadToInt32(src, &ctxtReal34, DEC_ROUND_DOWN);
}
fn real34ToUInt32(src: *const real34_t) u32 {
    return decQuadToUInt32(src, &ctxtReal34, DEC_ROUND_DOWN);
}
extern fn decimal128FromNumber(dst: *real34_t, src: *const real_t, ctx: *realContext_t) *real34_t;
fn realToReal34(src: *const real_t, dst: *real34_t) void {
    _ = decimal128FromNumber(dst, src, &ctxtReal34);
}
fn real34ToReal(src: *const real34_t, dst: *real_t) void {
    _ = decimal128ToNumber(src, dst);
}

// real ops.
fn realSubtract(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberSubtract(res, a, b, ctx);
}
fn realMultiply(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberMultiply(res, a, b, ctx);
}
fn realDivide(a: *const real_t, b: *const real_t, res: *real_t, ctx: *realContext_t) void {
    _ = decNumberDivide(res, a, b, ctx);
}

// modulo(n, d) macro: this version works only if d > 0.
//   ((n)%(d)<0 ? (n)%(d)+(d) : (n)%(d))
fn modulo(n: i32, d: i32) i32 {
    const r = @rem(n, d);
    return if (r < 0) r + d else r;
}

fn SET_TI_TRUE_FALSE(condition: bool) void {
    temporaryInformation = TI_FALSE + @as(u8, @intFromBool(condition));
}

// ===========================================================================
// Implementation
// ===========================================================================
pub export fn fnSetDateFormat(dateFormat: u16) linksection(code_section) callconv(.c) void {
    switch (dateFormat) {
        ITM_DMY => {
            clearSystemFlag(@bitCast(FLAG_MDY));
            clearSystemFlag(@bitCast(FLAG_YMD));
            setSystemFlag(@bitCast(FLAG_DMY));
        },
        ITM_MDY => {
            clearSystemFlag(@bitCast(FLAG_DMY));
            clearSystemFlag(@bitCast(FLAG_YMD));
            setSystemFlag(@bitCast(FLAG_MDY));
        },
        ITM_YMD => {
            clearSystemFlag(@bitCast(FLAG_MDY));
            clearSystemFlag(@bitCast(FLAG_DMY));
            setSystemFlag(@bitCast(FLAG_YMD));
        },
        else => {},
    }
    timeSetSystemDateFormat();
}

pub export fn internalDateToJulianDay(source: *const real34_t, destination: *real34_t) linksection(code_section) callconv(.c) void {
    real34Subtract(source, const34_43200, destination);
    real34Divide(destination, const34_86400, destination);
    real34ToIntegralValue(destination, destination, DEC_ROUND_FLOOR);
}

pub export fn julianDayToInternalDate(source: *const real34_t, destination: *real34_t) linksection(code_section) callconv(.c) void {
    real34ToIntegralValue(source, destination, DEC_ROUND_FLOOR);
    real34Multiply(destination, const34_86400, destination);
    real34Add(destination, const34_43200, destination);
}

pub export fn checkDateArgument(regist: calcRegister_t, jd: *real34_t) linksection(code_section) callconv(.c) bool {
    switch (getRegisterDataType(regist)) {
        dtDate => {
            internalDateToJulianDay(reg34(regist), jd);
            return true;
        },
        dtReal34 => {
            if (getRegisterAngularMode(regist) == amNone) {
                _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNoneU); // make sure TEMP_REGISTER_1 is not of dtDate type here
                frontier_register_value_conversions.convertReal34RegisterToDateRegister(regist, TEMP_REGISTER_1, false); //no !YYsystem needed here
                if (getRegisterDataType(TEMP_REGISTER_1) != dtDate) {
                    return false; // invalid date
                }
                internalDateToJulianDay(reg34(TEMP_REGISTER_1), jd);
                return true;
            }
            // fallthrough
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                errorMessageWithDataTypeOf("data type {s} cannot be converted to date!", REGISTER_X);
                c_moreInfoOnError("In function checkDateArgument:", errorMessage, null, null);
            }
            return false;
        },
        else => {
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                errorMessageWithDataTypeOf("data type {s} cannot be converted to date!", REGISTER_X);
                c_moreInfoOnError("In function checkDateArgument:", errorMessage, null, null);
            }
            return false;
        },
    }
}

pub export fn isLeapYear(year: *const real34_t) linksection(code_section) callconv(.c) bool {
    var val: real34_t = undefined;
    var val2: real34_t = undefined;
    var y400: i32 = undefined; // year mod 400
    var isGregorian: bool = undefined;

    composeJulianDay(year, const34_2, const34_28, &val);
    uInt32ToReal34(firstGregorianDay, &val2);
    isGregorian = real34CompareGreaterEqual(&val, &val2);

    real34Divide(year, const34_400, &val);
    real34ToIntegralValue(&val, &val, DEC_ROUND_FLOOR);
    real34Multiply(&val, const34_400, &val);
    real34Subtract(year, &val, &val);
    y400 = real34ToInt32(&val);

    if (y400 == 0) {
        return true;
    } else if (isGregorian and (@rem(y400, 100) == 0)) {
        return false;
    }

    return (@rem(y400, 4) == 0);
}

pub export fn isValidDay(year: *const real34_t, month: *const real34_t, day: *const real34_t) linksection(code_section) callconv(.c) bool {
    var val: real34_t = undefined;

    // Year (this rejects year -4713 and earlier)
    real34ToIntegralValue(year, &val, DEC_ROUND_FLOOR);
    real34Subtract(year, &val, &val);
    if (!real34IsZero(&val)) {
        return false;
    }
    real34Compare(year, const34__4712, &val);
    if (real34ToInt32(&val) < 0) {
        return false;
    }

    // Day
    real34ToIntegralValue(day, &val, DEC_ROUND_FLOOR);
    real34Subtract(day, &val, &val);
    if (!real34IsZero(&val)) {
        return false;
    }
    real34Compare(day, const34_1, &val);
    if (real34ToInt32(&val) < 0) {
        return false;
    }
    real34Compare(day, const34_31, &val);
    if (real34ToInt32(&val) > 0) {
        return false;
    }

    // Month
    real34ToIntegralValue(month, &val, DEC_ROUND_FLOOR);
    real34Subtract(month, &val, &val);
    if (!real34IsZero(&val)) {
        return false;
    }
    real34Compare(month, const34_1, &val);
    if (real34ToInt32(&val) < 0) {
        return false;
    }
    real34Compare(month, const34_12, &val);
    if (real34ToInt32(&val) > 0) {
        return false;
    }

    // Thirty days hath September...
    if (real34ToInt32(day) == 31) {
        switch (real34ToInt32(month)) {
            2, 4, 6, 9, 11 => {
                return false;
            },
            else => {
                return true;
            },
        }
    }

    // February
    if (real34ToInt32(month) == 2) {
        if (real34ToInt32(day) == 30) {
            return false;
        } else if ((real34ToInt32(day) == 29) and (!isLeapYear(year))) {
            return false;
        }
    }

    // Check for Julian-Gregorian gap
    if (firstGregorianDay > 0) { // Gregorian
        var y: real34_t = undefined;
        var m: real34_t = undefined;
        var d: real34_t = undefined;
        composeJulianDay(year, month, day, &val);
        decomposeJulianDay(&val, &y, &m, &d);
        if (!real34CompareEqual(year, &y) or !real34CompareEqual(month, &m) or !real34CompareEqual(day, &d)) {
            return false;
        }
    }

    // Valid date
    return true;
}

fn divInt(p: *const real34_t, q: *const real34_t, r: *real34_t) linksection(code_section) void {
    var tmp: real34_t = undefined;
    real34Divide(p, q, &tmp);
    real34ToIntegralValue(&tmp, r, DEC_ROUND_DOWN);
}
fn divInt2(p: *const real34_t, q: *const real34_t, r: *real34_t) linksection(code_section) void {
    var tmp: real34_t = undefined;
    real34Divide(p, q, &tmp);
    real34ToIntegralValue(&tmp, r, DEC_ROUND_FLOOR);
}
fn modInt(p: *const real34_t, q: *const real34_t, r: *real34_t) linksection(code_section) void {
    var tmp: real34_t = undefined;
    divInt2(p, q, &tmp);
    real34Multiply(&tmp, q, &tmp);
    real34Subtract(p, &tmp, r);
}

pub export fn composeJulianDay(year: *const real34_t, month: *const real34_t, day: *const real34_t, jd: *real34_t) linksection(code_section) callconv(.c) void {
    var fg: real34_t = undefined;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;

    uInt32ToReal34(firstGregorianDay, &fg);
    real34Copy(year, &y);
    real34Copy(month, &m);
    real34Copy(day, &d);
    composeJulianDay_g(&y, &m, &d, jd);
    if ((firstGregorianDay > 0) and real34CompareLessThan(jd, &fg)) {
        composeJulianDay_j(&y, &m, &d, jd);
    }
}

// Gregorian
pub export fn composeJulianDay_g(year: *const real34_t, month: *const real34_t, day: *const real34_t, jd: *real34_t) linksection(code_section) callconv(.c) void {
    var m_14_12: real34_t = undefined; // round_down((month - 14) / 12)
    var a: real34_t = undefined;

    // round_down((month - 14) / 12)
    real34Subtract(month, const34_14, &m_14_12);
    divInt(&m_14_12, const34_12, &m_14_12);

    real34Add(year, const34_4800, &a);
    real34Add(&a, &m_14_12, &a);
    real34Multiply(&a, const34_1461, &a);
    divInt(&a, const34_4, jd);

    real34Multiply(&m_14_12, const34_12, &a);
    real34Subtract(month, &a, &a);
    real34Subtract(&a, const34_2, &a);
    real34Multiply(&a, const34_367, &a);
    divInt(&a, const34_12, &a);
    real34Add(jd, &a, jd);

    real34Add(year, const34_4900, &a);
    real34Add(&a, &m_14_12, &a);
    divInt(&a, const34_100, &a);
    real34Multiply(&a, const34_3, &a);
    divInt(&a, const34_4, &a);
    real34Subtract(jd, &a, jd);

    real34Add(jd, day, jd);
    real34Subtract(jd, const34_32075, jd);
}

// Julian
pub export fn composeJulianDay_j(year: *const real34_t, month: *const real34_t, day: *const real34_t, jd: *real34_t) linksection(code_section) callconv(.c) void {
    var a: real34_t = undefined;

    real34Multiply(year, const34_367, jd);

    real34Subtract(month, const34_9, &a);
    divInt(&a, const34_7, &a);
    real34Add(&a, year, &a);
    real34Add(&a, const34_5001, &a);
    real34Multiply(&a, const34_7, &a);
    divInt(&a, const34_4, &a);
    real34Subtract(jd, &a, jd);

    real34Multiply(month, const34_275, &a);
    divInt(&a, const34_9, &a);
    real34Add(jd, &a, jd);

    real34Add(jd, day, jd);
    real34Add(jd, const34_1729777, jd);
}

pub export fn decomposeJulianDay(jd: *const real34_t, year: *real34_t, month: *real34_t, day: *real34_t) linksection(code_section) callconv(.c) void {
    var e: real34_t = undefined;
    var h: real34_t = undefined;
    var tmp1: real34_t = undefined;

    real34Add(jd, const34_1401, &e);
    uInt32ToReal34(firstGregorianDay, &tmp1);
    // proleptic Gregorian calendar is used if firstGregorianDay == 0: for special purpose only!
    if ((firstGregorianDay == 0) or real34CompareGreaterEqual(jd, &tmp1)) { // Gregorian
        real34Multiply(jd, const34_4, &tmp1);
        real34Add(&tmp1, const34_274277, &tmp1);
        divInt2(&tmp1, const34_146097, &tmp1);
        real34Multiply(&tmp1, const34_3, &tmp1);
        divInt2(&tmp1, const34_4, &tmp1);
        real34Subtract(&tmp1, const34_38, &tmp1);
        real34Add(&e, &tmp1, &e);
    }

    real34Multiply(&e, const34_4, &e);
    real34Add(&e, const34_3, &e);

    modInt(&e, const34_1461, &h);
    divInt2(&h, const34_4, &h);
    real34Multiply(&h, const34_5, &h);
    real34Add(&h, const34_2, &h);

    modInt(&h, const34_153, day);
    divInt2(day, const34_5, day);
    real34Add(day, const34_1, day);

    divInt2(&h, const34_153, month);
    real34Add(month, const34_2, month);
    modInt(month, const34_12, month);
    real34Add(month, const34_1, month);

    divInt2(&e, const34_1461, year);
    real34Subtract(year, const34_4716, year);
    real34Subtract(const34_14, month, &tmp1);
    divInt2(&tmp1, const34_12, &tmp1);
    real34Add(year, &tmp1, year);
}

pub export fn julianDayToDayOfWeek(jd: *real34_t) linksection(code_section) callconv(.c) u32 {
    var dow: real34_t = undefined;
    modInt(jd, const34_7, &dow);
    real34Add(&dow, const34_1, &dow);
    return real34ToUInt32(&dow);
}

pub export fn getJulianDayOfWeek(regist: calcRegister_t) linksection(code_section) callconv(.c) u32 {
    var date34: real34_t = undefined;
    if (checkDateArgument(regist, &date34)) {
        return julianDayToDayOfWeek(&date34);
    } else {
        return 0;
    }
}

pub export fn checkDateRange(date34: *const real34_t) linksection(code_section) callconv(.c) void {
    if (real34IsNaN(date34) or real34CompareGreaterEqual(date34, const34_maxDate) or real34IsNegative(date34)) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        // The C formats the text into errorMessage first, and that buffer is
        // part of the saved backup state, so the write is kept.
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..ERROR_MESSAGE_LENGTH], "value of date type is too large", .{});
            c_moreInfoOnError("In function checkDateRange:", errorMessage, null, null);
        }
        return;
    }
}

pub export fn hmmssToSeconds(src: *const real34_t, dest: *real34_t) linksection(code_section) callconv(.c) void {
    var time34: real34_t = undefined;
    var real34: real34_t = undefined;
    var value34: real34_t = undefined;
    var sign: i32 = undefined;

    sign = @intFromBool(real34IsNegative(src));

    // Hours
    real34CopyAbs(src, &time34);
    real34ToIntegralValue(&time34, &real34, DEC_ROUND_DOWN);
    real34Multiply(&real34, const34_3600, dest);

    // Minutes
    real34Subtract(&time34, &real34, &time34);
    real34Multiply(&time34, const34_100, &time34);
    real34ToIntegralValue(&time34, &real34, DEC_ROUND_DOWN);
    real34Multiply(const34_60, &real34, &value34);
    real34Add(dest, &value34, dest);

    // Seconds
    real34Subtract(&time34, &real34, &time34);
    real34Multiply(&time34, const34_100, &time34);
    real34Add(dest, &time34, dest);

    // Sign
    if (sign != 0) {
        real34SetNegativeSign(dest);
    }
}

pub export fn hmmssInRegisterToSeconds(regist: calcRegister_t) linksection(code_section) callconv(.c) void {
    var real34: real34_t = undefined;

    real34Copy(reg34(regist), &real34);
    _ = reallocateRegister(regist, dtTime, 0, amNoneU);
    hmmssToSeconds(&real34, reg34(regist));
    // The range compare reads a NaN as too large. A NaN passes through.
    if (!real34IsNaN(reg34(regist))) {
        checkTimeRange(reg34(regist));
    }
}

pub export fn checkTimeRange(time34: *const real34_t) linksection(code_section) callconv(.c) void {
    var t: real34_t = undefined;

    real34CopyAbs(time34, &t);
    if (real34IsNaN(&t) or real34CompareGreaterEqual(&t, const34_maxTime)) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        // The C formats the text into errorMessage first, and that buffer is
        // part of the saved backup state, so the write is kept.
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..ERROR_MESSAGE_LENGTH], "value of time type is too large", .{});
            c_moreInfoOnError("In function checkTimeRange:", errorMessage, null, null);
        }
        return;
    }
}

pub export fn getWeekOfYear(jd: *real34_t) linksection(code_section) callconv(.c) u32 {
    var dsow: real34_t = undefined;
    var sow: real34_t = undefined;
    var rdow: real34_t = undefined;

    uInt32ToReal34(@bitCast(modulo(@as(i32, @intCast(julianDayToDayOfWeek(jd))) - firstDayOfWeek, 7)), &dsow);
    real34Subtract(jd, &dsow, &sow); // 1st day of the week containing the date

    uInt32ToReal34(@bitCast(modulo(@as(i32, firstWeekOfYearDay) - firstDayOfWeek, 7)), &dsow);
    real34Add(&sow, &dsow, &rdow); // reference day of the week containing the date

    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j1: real34_t = undefined;
    decomposeJulianDay(&rdow, &y, &m, &d); // Get the correct year (may be different from the year of jd)
    composeJulianDay(&y, const34_1, const34_1, &j1); // 1st of january of the correct year

    const dow: i32 = @intCast(julianDayToDayOfWeek(&j1));
    if (modulo(@as(i32, firstWeekOfYearDay) - firstDayOfWeek, 7) < modulo(dow - firstDayOfWeek, 7)) { // if the reference day of the week containing the 1st of january is part of previous year…
        real34Add(&j1, const34_7, &j1); // … skip to next week
    }

    uInt32ToReal34(@bitCast(modulo(dow - firstDayOfWeek, 7)), &dsow);
    real34Subtract(&j1, &dsow, &j1); // 1st day of the 1st week of the year

    var woy: real34_t = undefined;
    real34Subtract(&sow, &j1, &woy); // number of days between the 2 dates
    real34Divide(&woy, const34_7, &woy); // number of weeks
    real34Add(&woy, const34_1, &woy); // first week has number 1
    return real34ToUInt32(&woy);
}

fn fnJulianToDateTimeCore() error{JulianBadType}!void {
    var date: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    switch (getRegisterDataType(REGISTER_X)) {
        dtLongInteger => {
            liftStack();
            frontier_register_value_conversions.convertLongIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
            julianDayToInternalDate(reg34(REGISTER_Y), &date);
            _ = reallocateRegister(REGISTER_Y, dtDate, 0, amNoneU);
            real34Copy(&date, reg34(REGISTER_Y));
            _ = reallocateRegister(REGISTER_X, dtTime, 0, amNoneU);
            real34Copy(const34_1on2, reg34(REGISTER_X)); //Added offset so 0.00 -> 12:00:00
            real34Multiply(reg34(REGISTER_X), const34_3600, reg34(REGISTER_X));
            real34Multiply(reg34(REGISTER_X), const34_24, reg34(REGISTER_X));
        },
        dtReal34 => {
            if (real34IsSpecial(reg34(REGISTER_X))) {
                frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
                return;
            }
            // The day is the floor of the Julian day, the time the fraction past noon,
            // rounded to the millisecond, so a day boundary carries into the date.
            var julian: real_t = undefined;
            var integerPart: real_t = undefined;
            var fraction: real_t = undefined;
            var milliseconds: real_t = undefined;
            var dayMilliseconds: real_t = undefined;
            liftStack();
            real34ToReal(reg34(REGISTER_Y), &julian);
            frontier_register_value_conversions.realToIntegralValue(&julian, &integerPart, DEC_ROUND_FLOOR, &ctxtReal39);
            realSubtract(&julian, &integerPart, &fraction, &ctxtReal39);
            const beforeNoon = realCompareLessThan(&fraction, const_1on2);
            if (beforeNoon) {
                realMultiply(&fraction, const_86400, &milliseconds, &ctxtReal39);
            } else {
                realSubtract(&fraction, const_1on2, &fraction, &ctxtReal39);
                realMultiply(&fraction, const_86400, &milliseconds, &ctxtReal39);
                realAdd(&integerPart, const_1, &integerPart, &ctxtReal39);
            }
            milliseconds.exponent += 3;
            frontier_register_value_conversions.realToIntegralValue(&milliseconds, &milliseconds, DEC_ROUND_HALF_UP, &ctxtReal39);
            if (beforeNoon) {
                int32ToReal(43200000, &dayMilliseconds);
                realAdd(&milliseconds, &dayMilliseconds, &milliseconds, &ctxtReal39);
            }
            int32ToReal(86400000, &dayMilliseconds);
            if (realCompareGreaterEqual(&milliseconds, &dayMilliseconds)) {
                realSetZero(&milliseconds);
                realAdd(&integerPart, const_1, &integerPart, &ctxtReal39);
            } else {
                milliseconds.exponent -= 3;
            }

            //Convert date to Y
            _ = reallocateRegister(REGISTER_Y, dtDate, 0, amNoneU);
            realToReal34(&integerPart, reg34(REGISTER_Y));
            julianDayToInternalDate(reg34(REGISTER_Y), &date);
            real34Copy(&date, reg34(REGISTER_Y));

            //Convert x to time to X
            _ = reallocateRegister(REGISTER_X, dtTime, 0, amNoneU); // this must be in front of the next line, otherwise accuracy is gone
            frontier_register_value_conversions.convertRealToReal34ResultRegister(&milliseconds, REGISTER_X);
        },
        else => return error.JulianBadType,
    }

    // check range
    checkDateRange(reg34(REGISTER_Y));
    if (lastErrorCode != 0) {
        undo();
    }
}

pub export fn fnJulianToDateTime(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnJulianToDateTimeCore() catch {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            errorMessageWithDataTypeOf("data type {s} cannot be converted to date!", REGISTER_X);
            c_moreInfoOnError("In function fnJulianToDateTime:", errorMessage, null, null);
        }
    };
}

pub export fn fnDateToJulian(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var jd34: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &jd34)) {
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&jd34, REGISTER_X, DEC_ROUND_FLOOR);
    }
}

pub export fn fnDateTimeToJulian(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var jd34: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (getRegisterDataType(REGISTER_X) == dtDate and getRegisterDataType(REGISTER_Y) == dtTime) {
        if (checkDateArgument(REGISTER_X, &jd34)) {
            fnSwapXY(0);
        }
    }

    if (checkDateArgument(REGISTER_Y, &jd34) and getRegisterDataType(REGISTER_X) == dtTime) {
        // The day fraction is formed at 39 digits from the seconds past noon and added to the day once.
        var julian: real_t = undefined;
        var seconds: real_t = undefined;
        var noon: real_t = undefined;
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&jd34, REGISTER_Y, DEC_ROUND_DOWN); //Y is truncated date in real
        frontier_register_value_conversions.convertLongIntegerRegisterToReal34Register(REGISTER_Y, REGISTER_Y);
        real34ToReal(reg34(REGISTER_X), &seconds);
        _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
        real34ToReal(const34_43200, &noon);
        realSubtract(&seconds, &noon, &seconds, &ctxtReal39);
        realDivide(&seconds, const_86400, &seconds, &ctxtReal39);
        real34ToReal(reg34(REGISTER_Y), &julian);
        realAdd(&julian, &seconds, &julian, &ctxtReal39);
        frontier_register_value_conversions.convertRealToReal34ResultRegister(&julian, REGISTER_X);
        adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, -1);
    }
}

pub export fn fnIsLeap(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (checkDateArgument(REGISTER_X, &j)) {
        decomposeJulianDay(&j, &y, &m, &d);
        SET_TI_TRUE_FALSE(isLeapYear(&y));
    }
}

fn fnSetFirstGregorianDayCore(param: u16) error{ SetFgdDisabled, SetFgdBadType }!void {
    var jd34: real34_t = undefined;
    const fgd: u32 = firstGregorianDay;

    if (param != NOPARAM) {
        switch (param) {
            ITM_JUL_GREG_1752 => firstGregorianDay = 2361222, // 14 Sept 1752
            ITM_JUL_GREG_1949 => firstGregorianDay = 2433191, // 1 Oct   1949
            ITM_JUL_GREG_1582 => firstGregorianDay = 2299161, // 15 Oct  1582
            ITM_JUL_GREG_1873 => firstGregorianDay = 2405160, // 1 Jan   1873
            else => {},
        }
        temporaryInformation = TI_DISP_JULIAN;
        return;
    }

    if ((getRegisterDataType(REGISTER_X) == dtReal34) and (getRegisterAngularMode(REGISTER_X) == amNone)) {
        firstGregorianDay = 0; // proleptic Gregorian mode
        if (checkDateArgument(REGISTER_X, &jd34)) {
            firstGregorianDay = real34ToUInt32(&jd34);
        } else {
            firstGregorianDay = fgd;
        }
        temporaryInformation = TI_DISP_JULIAN;
    } else {
        return if (getRegisterDataType(REGISTER_X) == dtDate) error.SetFgdDisabled else error.SetFgdBadType;
    }
}

pub export fn fnSetFirstGregorianDay(param: u16) linksection(code_section) callconv(.c) void {
    fnSetFirstGregorianDayCore(param) catch |e| {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            switch (e) {
                error.SetFgdDisabled => errorMessageWithDataTypeOf("data type {s} is disabled as input because of complicated Julian-Gregorian issue!", REGISTER_X),
                error.SetFgdBadType => errorMessageWithDataTypeOf("data type {s} cannot be interpreted as a date!", REGISTER_X),
            }
            c_moreInfoOnError("In function fnSetFirstGregorianDay:", errorMessage, null, null);
        }
    };
}

pub export fn fnGetFirstGregorianDay(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var j: real34_t = undefined;

    uInt32ToReal34(firstGregorianDay, &j);
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtDate, 0, amNoneU);
    julianDayToInternalDate(&j, reg34(REGISTER_X));
}

pub export fn fnYYDflt(tmp: u16) linksection(code_section) callconv(.c) void {
    if (tmp == YY_TRACKING) {
        lastCenturyHighUsed = YY_MASK_TRACKING; //0x4000;
    } else if (tmp == YY_OFF) {
        lastCenturyHighUsed = YY_MASK_OFF; //0x8000;
    } else if (tmp < 100) { //allow lowest range 0100 -> 0199
        lastCenturyHighUsed = 0;
    } else {
        lastCenturyHighUsed = tmp;
    }
}

fn fnXToDateRegisterCore(regist: calcRegister_t) error{XToDateBadType}!void {
    if (!saveLastX()) return;

    switch (getRegisterDataType(regist)) {
        dtDate => {
            // already in date: do nothing
        },
        dtReal34 => {
            if (getRegisterAngularMode(regist) == amNone) {
                frontier_register_value_conversions.convertReal34RegisterToDateRegister(regist, regist, false); //no !YYsystem needed here; //change this "false" to "YYSystem" to make [x->D] respect YY
                checkDateRange(reg34(regist));
                temporaryInformation = TI_DAY_OF_WEEK;
                if (lastErrorCode != 0) {
                    undo();
                }
            } else {
                return error.XToDateBadType;
            }
        },
        else => return error.XToDateBadType,
    }
}

pub export fn fnXToDateRegister(regist: calcRegister_t) linksection(code_section) callconv(.c) void {
    // The error register is the dynamic `regist` argument, so the report is
    // inlined in the shim rather than a shared reporter.
    fnXToDateRegisterCore(regist) catch {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            errorMessageWithDataTypeOf("data type {s} cannot be converted to date!", regist);
            c_moreInfoOnError("In function fnXToDate:", errorMessage, null, null);
        }
    };
}

pub export fn fnXToDate(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnXToDateRegister(REGISTER_X);
}

pub export fn fnYear(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &j)) {
        decomposeJulianDay(&j, &y, &m, &d);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&y, REGISTER_X, DEC_ROUND_FLOOR);
    }
}

pub export fn fnMonth(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &j)) {
        decomposeJulianDay(&j, &y, &m, &d);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&m, REGISTER_X, DEC_ROUND_FLOOR);
    }
}

pub export fn fnDay(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &j)) {
        decomposeJulianDay(&j, &y, &m, &d);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&d, REGISTER_X, DEC_ROUND_FLOOR);
    }
}

pub export fn fnWday(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const dayOfWeek: u32 = getJulianDayOfWeek(REGISTER_X);
    var result: mpz_struct = undefined;

    if (!saveLastX()) {
        return;
    }

    if (dayOfWeek != 0) {
        longIntegerInit(&result);
        uInt32ToLongInteger(dayOfWeek, &result);
        frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&result, REGISTER_X);
        longIntegerFree(&result);
        temporaryInformation = TI_DAY_OF_WEEK;
    }
}

pub export fn fnDateTo(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &j)) {
        liftStack();
        setSystemFlag(FLAG_ASLIFT);
        liftStack();
        decomposeJulianDay(&j, &y, &m, &d);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&y, if (getSystemFlag(FLAG_YMD)) REGISTER_Z else REGISTER_X, DEC_ROUND_FLOOR);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&m, if (getSystemFlag(FLAG_MDY)) REGISTER_Z else REGISTER_Y, DEC_ROUND_FLOOR);
        frontier_register_value_conversions.convertReal34ToLongIntegerRegister(&d, if (getSystemFlag(FLAG_DMY)) REGISTER_Z else if (getSystemFlag(FLAG_MDY)) REGISTER_Y else REGISTER_X, DEC_ROUND_FLOOR);
    }
}

const DateError = error{ ToDateBadType, ToDateInvalidDate };

// `badRegister` names the one of Z/Y/X that held the wrong type; C reads it
// straight out of r[i] at the reporting site.
fn reportDateError(e: DateError, badRegister: calcRegister_t) void {
    switch (e) {
        error.ToDateBadType => {
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                errorMessageWithDataTypeOf("data type {s} cannot be converted to a real34!", badRegister);
                c_moreInfoOnError("In function fnToDate:", errorMessage, null, null);
            }
        },
        error.ToDateInvalidDate => {
            frontier_error.displayCalcErrorMessage(ERROR_BAD_TIME_OR_DATE_INPUT, ERR_REGISTER_LINE);
            moreInfoOnError("In function fnToDate:", "Invalid date input like 30 Feb.");
        },
    }
}

fn fnToDateCore(badRegister: *calcRegister_t) DateError!void {
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;
    var part: [3]*real34_t = undefined;
    const r = [3]calcRegister_t{ REGISTER_Z, REGISTER_Y, REGISTER_X };
    var i: i32 = undefined;

    if (!saveLastX()) {
        return;
    }

    if (getSystemFlag(FLAG_DMY)) {
        part[0] = &d;
        part[1] = &m;
        part[2] = &y;
    } else if (getSystemFlag(FLAG_MDY)) {
        part[0] = &m;
        part[1] = &d;
        part[2] = &y;
    } else {
        part[0] = &y;
        part[1] = &m;
        part[2] = &d;
    }

    i = 0;
    while (i < 3) : (i += 1) {
        const idx: usize = @intCast(i);
        switch (getRegisterDataType(r[idx])) {
            dtLongInteger => {
                frontier_register_value_conversions.convertLongIntegerRegisterToReal34(r[idx], part[idx]);
            },
            dtReal34 => {
                if (getRegisterAngularMode(r[idx]) == amNone) {
                    real34ToIntegralValue(reg34(r[idx]), part[idx], DEC_ROUND_DOWN);
                } else {
                    badRegister.* = r[idx];
                    return error.ToDateBadType;
                }
            },
            else => {
                badRegister.* = r[idx];
                return error.ToDateBadType;
            },
        }
    }

    if (!isValidDay(&y, &m, &d)) {
        return error.ToDateInvalidDate;
    }

    // valid date
    fnDropY(NOPARAM);
    if (lastErrorCode == ERROR_NONE) {
        fnDropY(NOPARAM);
        if (lastErrorCode == ERROR_NONE) {
            composeJulianDay(&y, &m, &d, &j);
            _ = reallocateRegister(REGISTER_X, dtDate, 0, amNoneU);
            julianDayToInternalDate(&j, reg34(REGISTER_X));

            // check range
            checkDateRange(reg34(REGISTER_X));
            temporaryInformation = TI_DAY_OF_WEEK;
        }
    }
    if (lastErrorCode != 0) {
        undo();
    }
}

pub export fn fnToDate(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var badRegister: calcRegister_t = REGISTER_X;
    fnToDateCore(&badRegister) catch |e| reportDateError(e, badRegister);
}

// Error surface: the time-conversion command cores return
// an invalid-data-type error instead of calling displayCalcErrorMessage inline;
// reportTimeError maps each to its message (all ERROR_INVALID_DATA_TYPE
// on REGISTER_X). The error paths return before the trailing range-check work,
// so the split is behavior-identical.
const TimeError = error{ ToHrBadType, HMStoTMBadType, HRtoTMBadType };

fn reportTimeError(e: TimeError) void {
    frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    if (comptime !extra_info) return;
    switch (e) {
        error.ToHrBadType => {
            errorMessageWithDataTypeOf("data type {s} cannot be converted to a real34!", REGISTER_X);
            c_moreInfoOnError("In function fnToHr:", errorMessage, null, null);
        },
        error.HMStoTMBadType => {
            errorMessageWithDataTypeOf("data type {s} cannot be converted to time!", REGISTER_X);
            c_moreInfoOnError("In function fnHMStoTM:", errorMessage, null, null);
        },
        error.HRtoTMBadType => {
            errorMessageWithDataTypeOf("data type {s} cannot be converted to time!", REGISTER_X);
            c_moreInfoOnError("In function fnHRtoTM:", errorMessage, null, null);
        },
    }
}

fn fnToHrCore() TimeError!void {
    if (!saveLastX()) return;

    switch (getRegisterDataType(REGISTER_X)) {
        dtTime => {
            frontier_register_value_conversions.convertTimeRegisterToReal34Register(REGISTER_X, REGISTER_X);
        },
        else => return error.ToHrBadType,
    }
}

pub export fn fnToHr(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnToHrCore() catch |e| reportTimeError(e);
}

fn fnHMStoTMCore() TimeError!void {
    if (!saveLastX()) return;

    switch (getRegisterDataType(REGISTER_X)) {
        dtLongInteger => {
            frontier_register_value_conversions.convertLongIntegerRegisterToReal34Register(REGISTER_X, REGISTER_X);
        },
        dtTime => {
            // already in hours: do nothing
            return;
        },
        dtReal34 => {
            if (getRegisterAngularMode(REGISTER_X) == amNone) {
                // break
            } else {
                return error.HMStoTMBadType;
            }
        },
        else => return error.HMStoTMBadType,
    }
    hmmssInRegisterToSeconds(REGISTER_X);
    if (lastErrorCode != 0) {
        undo();
    }
}

pub export fn fnHMStoTM(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnHMStoTMCore() catch |e| reportTimeError(e);
}

fn fnHRtoTMCore() TimeError!void {
    switch (calcMode) { //JM vv
        CM_NIM => {
            frontier_bufferize.addItemToNimBuffer(ITM_HRtoTM);
        },
        else => { //JM ^^
            if (!saveLastX()) {
                return;
            }
        },
    }

    switch (getRegisterDataType(REGISTER_X)) {
        dtLongInteger => {
            frontier_register_value_conversions.convertLongIntegerRegisterToTimeRegister(REGISTER_X, REGISTER_X);
        },
        dtTime => {
            // already in hours: do nothing
        },
        dtReal34 => {
            if (getRegisterAngularMode(REGISTER_X) == amNone) {
                frontier_register_value_conversions.convertReal34RegisterToTimeRegister(REGISTER_X, REGISTER_X);
            } else {
                return error.HRtoTMBadType;
            }
        },
        else => return error.HRtoTMBadType,
    }
    // The range compare reads a NaN as too large. A NaN passes through.
    if (!real34IsNaN(reg34(REGISTER_X))) {
        checkTimeRange(reg34(REGISTER_X));
        if (lastErrorCode != 0) {
            undo();
        }
    }
}

pub export fn fnHRtoTM(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnHRtoTMCore() catch |e| reportTimeError(e);
}

pub export fn fnDate(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;
    var j: real34_t = undefined;

    if (comptime dmcp_build) {
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;

        rom.rtc_read(&timeInfo, &dateInfo);
        uInt32ToReal34(dateInfo.year, &y);
        uInt32ToReal34(dateInfo.month, &m);
        uInt32ToReal34(dateInfo.day, &d);
    } else {
        const epoch: i64 = time(null);
        const timeInfo = localtime(&epoch);

        int32ToReal34(timeInfo.year + 1900, &y);
        int32ToReal34(timeInfo.mon + 1, &m);
        int32ToReal34(timeInfo.mday, &d);
    }

    composeJulianDay(&y, &m, &d, &j);
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtDate, 0, amNoneU);
    julianDayToInternalDate(&j, reg34(REGISTER_X));
    temporaryInformation = TI_DAY_OF_WEEK;
}

pub export fn fnTime(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var time34: real34_t = undefined;
    var centiseconds: u32 = undefined;

    if (comptime dmcp_build) {
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;

        rom.rtc_read(&timeInfo, &dateInfo);
        centiseconds = ((@as(u32, timeInfo.hour) * 60 + timeInfo.min) * 60 + timeInfo.sec) * 100 + timeInfo.csec;
    } else {
        // One sample of the clock carries both halves: the hour, minute and second
        // through localtime, and the centisecond of the same instant. std.c carries
        // timeval's per-target layout, where sec is 32 bits wide on Windows and
        // usec is on macOS, so the two fields are read out into fixed widths.
        var now: std.c.timeval = undefined;
        _ = std.c.gettimeofday(&now, null);
        const epoch: i64 = @intCast(now.sec);
        const timeInfo = localtime(&epoch);
        centiseconds = ((@as(u32, @intCast(timeInfo.hour)) * 60 + @as(u32, @intCast(timeInfo.min))) * 60 + @as(u32, @intCast(timeInfo.sec))) * 100 +
            @as(u32, @intCast(@divTrunc(now.usec, 10_000)));
    }
    uInt32ToReal34(centiseconds, &time34);
    real34Divide(&time34, const34_100, &time34);

    liftStack();
    _ = reallocateRegister(REGISTER_X, dtTime, 0, amNoneU);
    real34Copy(&time34, reg34(REGISTER_X));
}

pub export fn fnSetDate(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime dmcp_build) {
        cancelFilename = true;
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;
        var j: real34_t = undefined;
        var y: real34_t = undefined;
        var m: real34_t = undefined;
        var d: real34_t = undefined;

        if (checkDateArgument(REGISTER_X, &j)) {
            rom.rtc_read(&timeInfo, &dateInfo);
            decomposeJulianDay(&j, &y, &m, &d);
            dateInfo.year = @intCast(real34ToUInt32(&y));
            dateInfo.month = @intCast(real34ToUInt32(&m));
            dateInfo.day = @intCast(real34ToUInt32(&d));
            rom.rtc_write(&timeInfo, &dateInfo);
        }
    }
}

pub export fn fnSetTime(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime dmcp_build) {
        cancelFilename = true;
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;
        var time34: real34_t = undefined;
        var timeVal: i32 = undefined;

        if (getRegisterDataType(REGISTER_X) == dtTime) {
            if (real34IsNegative(reg34(REGISTER_X)) or real34IsNaN(reg34(REGISTER_X)) or real34CompareGreaterEqual(reg34(REGISTER_X), const34_86400)) {
                frontier_error.displayCalcErrorMessage(ERROR_BAD_TIME_OR_DATE_INPUT, ERR_REGISTER_LINE);
            } else {
                rom.rtc_read(&timeInfo, &dateInfo);
                real34Multiply(reg34(REGISTER_X), const34_100, &time34);
                real34ToIntegralValue(&time34, &time34, DEC_ROUND_DOWN);
                timeVal = real34ToInt32(&time34);
                timeInfo.csec = @intCast(@mod(timeVal, 100));
                timeVal = @divTrunc(timeVal, 100);
                timeInfo.sec = @intCast(@mod(timeVal, 60));
                timeVal = @divTrunc(timeVal, 60);
                timeInfo.min = @intCast(@mod(timeVal, 60));
                timeVal = @divTrunc(timeVal, 60);
                timeInfo.hour = @intCast(timeVal);
                rom.rtc_write(&timeInfo, &dateInfo);
            }
        } else if (getRegisterDataType(REGISTER_X) == dtReal34) {
            if (real34IsNegative(reg34(REGISTER_X)) or real34IsNaN(reg34(REGISTER_X)) or real34CompareGreaterEqual(reg34(REGISTER_X), const34_24)) {
                frontier_error.displayCalcErrorMessage(ERROR_BAD_TIME_OR_DATE_INPUT, ERR_REGISTER_LINE);
            } else {
                rom.rtc_read(&timeInfo, &dateInfo);
                real34Multiply(reg34(REGISTER_X), const34_1e6, &time34);
                real34ToIntegralValue(&time34, &time34, DEC_ROUND_DOWN);
                timeVal = real34ToInt32(&time34);
                timeInfo.csec = @intCast(@mod(timeVal, 100));
                timeVal = @divTrunc(timeVal, 100);
                timeInfo.sec = @intCast(@mod(timeVal, 100));
                timeVal = @divTrunc(timeVal, 100);
                timeInfo.min = @intCast(@mod(timeVal, 100));
                timeVal = @divTrunc(timeVal, 100);
                timeInfo.hour = @intCast(timeVal);
                if (timeInfo.sec <= 59 and timeInfo.min <= 59 and timeInfo.hour <= 23) {
                    rom.rtc_write(&timeInfo, &dateInfo);
                } else {
                    frontier_error.displayCalcErrorMessage(ERROR_BAD_TIME_OR_DATE_INPUT, ERR_REGISTER_LINE);
                }
            }
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        }
    }
}

pub export fn fnWeekOfYear(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var jd34: real34_t = undefined;

    if (!saveLastX()) {
        return;
    }

    if (checkDateArgument(REGISTER_X, &jd34)) {
        const woy: u32 = getWeekOfYear(&jd34);
        var li: mpz_struct = undefined;
        longIntegerInit(&li);
        uInt32ToLongInteger(woy, &li);
        frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&li, REGISTER_X);
        temporaryInformation = TI_WOY;
        longIntegerFree(&li);
    }
}

pub export fn fnSetWeekOfYearRule(param: u16) linksection(code_section) callconv(.c) void {
    if (param != NOPARAM) {
        switch (param) {
            ITM_WOY_ISO => {
                firstDayOfWeek = 1;
                firstWeekOfYearDay = 4;
            },
            ITM_WOY_US => {
                firstDayOfWeek = 7;
                firstWeekOfYearDay = 6;
            },
            ITM_WOY_ME => {
                firstDayOfWeek = 6;
                firstWeekOfYearDay = 5;
            },
            else => {},
        }
        temporaryInformation = TI_DISP_WOY;
    }
}

pub export fn fnGetWeekOfYearRule(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var fdow: real34_t = undefined;
    var fwoyd: real34_t = undefined;

    uInt32ToReal34(firstDayOfWeek, &fdow);
    uInt32ToReal34(firstWeekOfYearDay, &fwoyd);
    real34Multiply(&fwoyd, const34_1on10, &fwoyd);
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
    real34Add(&fdow, &fwoyd, reg34(REGISTER_X));
    temporaryInformation = TI_WOY_RULE;
}

// True inside fnSNAP under the testSuite, so a stored capture hash does not move
// with the calendar, and after freezeTestClock. Frozen on 2000-01-01 12:34 fixed, to
// avoid changes by host timezone.
pub export var testClockFrozen: bool = false;
var testClock: Tm = .{ .sec = 0, .min = 34, .hour = 12, .mday = 1, .mon = 0, .year = 100, .wday = 6, .yday = 0, .isdst = 0 };

// Fixes the rendered date for t47's freezeclock, so that the snaps of a capture
// script stop moving with the calendar; the time stays the fixed 12:34. Host only.
fn freezeTestClock(year: u32, month: u32, day: u32) callconv(.c) void {
    testClock.year = @bitCast(year -% 1900);
    testClock.mon = @bitCast(month -% 1);
    testClock.mday = @bitCast(day);
    testClockFrozen = true;
}
comptime {
    if (!dmcp_build) @export(&freezeTestClock, .{ .name = "freezeTestClock" });
}

// Today's local date as YYYY-MM-DD, read from the host clock. Host only: the
// firmware has no localtime.
pub fn isoDateToday(buf: *[11]u8) []const u8 {
    const epoch: i64 = time(null);
    const len = strftime(buf, buf.len, "%Y-%m-%d", localtime(&epoch));
    return buf[0..len];
}

// The host clock, with the freeze applied.
fn localTimeInfo(epoch: *const i64) *const Tm {
    if (testClockFrozen) {
        return &testClock;
    }
    return localtime(epoch);
}

pub export fn getDateString(dateString: [*]u8) linksection(code_section) callconv(.c) void {
    if (comptime dmcp_build) {
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;

        rom.rtc_read(&timeInfo, &dateInfo);
        if (!getSystemFlag(FLAG_TDM24)) { // 2 digit year
            if (getSystemFlag(FLAG_DMY)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>2}.{d:0>2}.{d:0>2}", .{ @as(u32, @intCast(dateInfo.day)), @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.year % 100)) });
            } else if (getSystemFlag(FLAG_YMD)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>2}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(dateInfo.year % 100)), @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.day)) });
            } else if (getSystemFlag(FLAG_MDY)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>2}/{d:0>2}/{d:0>2}", .{ @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.day)), @as(u32, @intCast(dateInfo.year % 100)) });
            } else {
                _ = strcpy(dateString, "?? ?? ????");
            }
        } else { // 4 digit year
            if (getSystemFlag(FLAG_DMY)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>2}.{d:0>2}.{d:0>4}", .{ @as(u32, @intCast(dateInfo.day)), @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.year)) });
            } else if (getSystemFlag(FLAG_YMD)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>4}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(dateInfo.year)), @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.day)) });
            } else if (getSystemFlag(FLAG_MDY)) {
                abi.fmtBufZ(dateString[0..11], "{d:0>2}/{d:0>2}/{d:0>4}", .{ @as(u32, @intCast(dateInfo.month)), @as(u32, @intCast(dateInfo.day)), @as(u32, @intCast(dateInfo.year)) });
            } else {
                _ = strcpy(dateString, "?? ?? ????");
            }
        }
    } else {
        const epoch: i64 = time(null);
        const timeInfo = localTimeInfo(&epoch);

        // For the format string : man strftime
        if (!getSystemFlag(FLAG_TDM24)) { // time format = 12H ==> 2 digit year
            if (getSystemFlag(FLAG_DMY)) {
                _ = strftime(dateString, 11, "%d.%m.%y", timeInfo);
            } else if (getSystemFlag(FLAG_YMD)) {
                _ = strftime(dateString, 11, "%y-%m-%d", timeInfo);
            } else if (getSystemFlag(FLAG_MDY)) {
                _ = strftime(dateString, 11, "%m/%d/%y", timeInfo);
            } else {
                _ = strcpy(dateString, "?? ?? ????");
            }
        } else { // 4 digit year
            if (getSystemFlag(FLAG_DMY)) {
                _ = strftime(dateString, 11, "%d.%m.%Y", timeInfo);
            } else if (getSystemFlag(FLAG_YMD)) {
                _ = strftime(dateString, 11, "%Y-%m-%d", timeInfo);
            } else if (getSystemFlag(FLAG_MDY)) {
                _ = strftime(dateString, 11, "%m/%d/%Y", timeInfo);
            } else {
                _ = strcpy(dateString, "?? ?? ????");
            }
        }
    }
}

pub export fn getTimeString(timeString: [*]u8) linksection(code_section) callconv(.c) void {
    if (comptime dmcp_build) {
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;

        rom.rtc_read(&timeInfo, &dateInfo);
        if (!getSystemFlag(FLAG_TDM24)) {
            abi.fmtBufZ(timeString[0..8], "{d:0>2}:{d:0>2}", .{ @as(u32, @intCast(if ((timeInfo.hour % 12) == 0) 12 else timeInfo.hour % 12)), @as(u32, @intCast(timeInfo.min)) });
            if (timeInfo.hour >= 12) {
                _ = strcat(timeString, "pm");
            } else {
                _ = strcat(timeString, "am");
            }
        } else {
            abi.fmtBufZ(timeString[0..8], "{d:0>2}:{d:0>2}", .{ @as(u32, @intCast(timeInfo.hour)), @as(u32, @intCast(timeInfo.min)) });
        }
    } else {
        const epoch: i64 = time(null);
        const timeInfo = localTimeInfo(&epoch);

        // For the format string : man strftime
        if (getSystemFlag(FLAG_TDM24)) { // time format = 24H
            _ = strftime(timeString, 8, "%H:%M", timeInfo); // %R don't work on Windows
        } else {
            _ = strftime(timeString, 8, "%I:%M", timeInfo); // I could use %p but in many locals the AM and PM string are empty
            if (timeInfo.hour >= 12) {
                _ = strcat(timeString, "pm");
            } else {
                _ = strcat(timeString, "am");
            }
        }
    }
}

pub export fn getWeekOfYearString(weekOfYearString: [*]u8) linksection(code_section) callconv(.c) void {
    var jd: real34_t = undefined;
    var y: real34_t = undefined;
    var m: real34_t = undefined;
    var d: real34_t = undefined;

    if (comptime dmcp_build) {
        var timeInfo: tm_t = undefined;
        var dateInfo: dt_t = undefined;

        rom.rtc_read(&timeInfo, &dateInfo);
        uInt32ToReal34(dateInfo.year, &y);
        uInt32ToReal34(dateInfo.month, &m);
        uInt32ToReal34(dateInfo.day, &d);
    } else {
        const epoch: i64 = time(null);
        const timeInfo = localTimeInfo(&epoch);

        uInt32ToReal34(@intCast(timeInfo.year + 1900), &y);
        uInt32ToReal34(@intCast(timeInfo.mon + 1), &m);
        uInt32ToReal34(@intCast(timeInfo.mday), &d);
    }

    composeJulianDay(&y, &m, &d, &jd);
    const woy: u32 = getWeekOfYear(&jd);
    var dow: i32 = @intCast(julianDayToDayOfWeek(&jd));
    dow = modulo((dow + 7) - firstDayOfWeek, 7) + 1;
    abi.fmtBufZ(weekOfYearString[0..12], "W{d:0>2}-{d}", .{ woy, dow });
}

// DMCP date format (defines.h)
const SYS_MDY: c_int = 0;
const SYS_DMY: c_int = 1;
const SYS_YMD: c_int = 2;

// flagAction_t (typeDefinitions.h)
const FLAG_CLEAR: c_uint = 0;
const FLAG_SET: c_uint = 1;
const FLAG_FLIP: c_uint = 2;

// Sets DMCP's date format from DMY, MDY and YMD, so the system menu and the
// calculator show dates the same way.
pub export fn timeSetSystemDateFormat() linksection(code_section) void {
    if (comptime dmcp_build) {
        const dateFmt: c_int = if (getSystemFlag(FLAG_DMY)) SYS_DMY else if (getSystemFlag(FLAG_MDY)) SYS_MDY else SYS_YMD;
        rom.set_flag_dmy(dateFmt);
    }
}

// Clears, sets or flips DMCP's clk24 flag as the TDM24 flag changes.
pub export fn timeSetSystemTimeFormat(action: c_uint) linksection(code_section) void {
    if (comptime dmcp_build) {
        switch (action) {
            FLAG_CLEAR => rom.set_flag_clk24(0),
            FLAG_SET => rom.set_flag_clk24(1),
            FLAG_FLIP => rom.set_flag_clk24(if (rom.is_flag_clk24()) 0 else 1),
            else => {},
        }
    }
}

fn is42RealRegister(reg: calcRegister_t) bool {
    const dataType = getRegisterDataType(reg);
    return dataType == dtLongInteger or (dataType == dtReal34 and getRegisterAngularMode(reg) == amNone);
}

fn read42Real34(reg: calcRegister_t, out: *real34_t) bool {
    if (getRegisterDataType(reg) == dtLongInteger) {
        frontier_register_value_conversions.convertLongIntegerRegisterToReal34(reg, out);
        return true;
    }
    if (getRegisterDataType(reg) == dtReal34 and getRegisterAngularMode(reg) == amNone) {
        real34Copy(reg34(reg), out);
        return true;
    }
    frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
    return false;
}

fn read42Real(reg: calcRegister_t, out: *real_t, realContext: *realContext_t) void {
    if (getRegisterDataType(reg) == dtLongInteger) {
        frontier_register_value_conversions.convertLongIntegerRegisterToReal(reg, out, realContext);
    } else {
        real34ToReal(reg34(reg), out);
    }
}

// A plain-real date value validated into dtDate in dst, range-checked.
fn validateReal34ToDate(value: *const real34_t, dst: calcRegister_t) linksection(code_section) bool {
    if (real34IsSpecial(value)) {
        frontier_error.displayCalcErrorMessage(ERROR_BAD_TIME_OR_DATE_INPUT, ERR_REGISTER_LINE);
        return false;
    }

    _ = reallocateRegister(dst, dtReal34, 0, amNoneU);
    real34Copy(value, reg34(dst));
    frontier_register_value_conversions.convertReal34RegisterToDateRegister(dst, dst, false);

    if (getRegisterDataType(dst) != dtDate) {
        return false;
    }

    checkDateRange(reg34(dst));
    return lastErrorCode == ERROR_NONE;
}

// Plain-real module date in a register to its range-checked Julian Day, for the 42-compat ops.
fn read42ModuleDateJd(reg: calcRegister_t, jd: *real34_t) linksection(code_section) bool {
    var val: real34_t = undefined;

    if (!read42Real34(reg, &val)) {
        return false;
    }

    if (!validateReal34ToDate(&val, TEMP_REGISTER_1)) {
        return false;
    }

    internalDateToJulianDay(reg34(TEMP_REGISTER_1), jd);
    return true;
}

/// HP-42S / Free42 HMS+ and HMS- (Y ± X in H.MMSS form): HMS+ for a non-zero
/// add, HMS- for zero.
pub export fn fn42HmsAddSub(add: u16) linksection(code_section) callconv(.c) void {
    var r: real34_t = undefined;
    var x: real_t = undefined;
    var y: real_t = undefined;

    if (!is42RealRegister(REGISTER_X) or !is42RealRegister(REGISTER_Y)) {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        return;
    }

    read42Real(REGISTER_X, &x, &ctxtReal39);
    read42Real(REGISTER_Y, &y, &ctxtReal39);

    frontier_conversion_angles.realFromDmsToDeg(&x, &x, &ctxtReal39);
    frontier_conversion_angles.realFromDmsToDeg(&y, &y, &ctxtReal39);
    if (add != 0) {
        realAdd(&y, &x, &y, &ctxtReal39);
    } else {
        realSubtract(&y, &x, &y, &ctxtReal39);
    }
    realToReal34(&y, &r);
    if (real34IsInfinite(&r) and !getSystemFlag(FLAG_SPCRES)) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        return;
    }

    _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNoneU);
    real34Copy(&r, reg34(TEMP_REGISTER_1));
    frontier_register_value_conversions.convertReal34RegisterToTimeRegister(TEMP_REGISTER_1, TEMP_REGISTER_1);
    if (!real34IsNaN(reg34(TEMP_REGISTER_1))) {
        checkTimeRange(reg34(TEMP_REGISTER_1));
        if (lastErrorCode != ERROR_NONE) {
            return;
        }
    }

    if (!saveLastX()) {
        return;
    }

    // the HR sum returns to H.MMSS through the shared HR->TM->HMS decode (fnCvtHMSHR), the 24-hour clock forced and restored so the time display flag does not alter the result
    const tdm24 = getSystemFlag(FLAG_TDM24);
    setSystemFlag(FLAG_TDM24);
    frontier_addons.fnFrom_msRegister(TEMP_REGISTER_1, 0);
    if (!tdm24) {
        clearSystemFlag(FLAG_TDM24);
    }
    copySourceRegisterToDestRegister(TEMP_REGISTER_1, REGISTER_X);
    adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, -1);
}

/// Free42 DATE+: Y = module date, X = days -> new module date.
pub export fn fn42DatePlus(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var days: real34_t = undefined;
    var jd: real34_t = undefined;

    if (!is42RealRegister(REGISTER_Y) or !is42RealRegister(REGISTER_X)) {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        return;
    }

    _ = read42Real34(REGISTER_X, &days);
    if (real34IsSpecial(&days)) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        return;
    }

    if (!read42ModuleDateJd(REGISTER_Y, &jd)) {
        return;
    }

    real34ToIntegralValue(&days, &days, DEC_ROUND_DOWN); // truncate toward zero, matching Free42
    real34Add(&jd, &days, &jd);

    _ = reallocateRegister(TEMP_REGISTER_1, dtDate, 0, amNoneU);
    julianDayToInternalDate(&jd, reg34(TEMP_REGISTER_1));
    checkDateRange(reg34(TEMP_REGISTER_1));
    if (lastErrorCode != ERROR_NONE) {
        return;
    }

    if (!saveLastX()) {
        return;
    }

    frontier_register_value_conversions.convertDateRegisterToReal34Register(TEMP_REGISTER_1, REGISTER_X);
    adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, -1);
}

/// Free42 DDAYS: Y = date1, X = date2 -> jd(date2) - jd(date1).
pub export fn fn42DDays(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var jd1: real34_t = undefined;
    var jd2: real34_t = undefined;

    if (!is42RealRegister(REGISTER_Y) or !is42RealRegister(REGISTER_X)) {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        return;
    }

    if (!read42ModuleDateJd(REGISTER_Y, &jd1) or !read42ModuleDateJd(REGISTER_X, &jd2)) {
        return;
    }

    if (!saveLastX()) {
        return;
    }

    _ = reallocateRegister(REGISTER_X, dtReal34, 0, amNoneU);
    real34Subtract(&jd2, &jd1, reg34(REGISTER_X));
    adjustResult(REGISTER_X, true, true, REGISTER_X, REGISTER_Y, -1);
}

/// Free42 DOW: module date in X -> weekday 0=Sun ... 6=Sat.
pub export fn fn42Dow(unusedButMandatoryParameter: u16) linksection(code_section) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var jd: real34_t = undefined;
    var result: mpz_struct = undefined;

    if (!read42ModuleDateJd(REGISTER_X, &jd)) {
        return;
    }

    if (!saveLastX()) {
        return;
    }

    longIntegerInit(&result);
    uInt32ToLongInteger(julianDayToDayOfWeek(&jd) % 7, &result); // remap 1=Mon...7=Sun to 0=Sun...6=Sat
    frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&result, REGISTER_X);
    longIntegerFree(&result);
    adjustResult(REGISTER_X, false, true, REGISTER_X, -1, -1);
    temporaryInformation = TI_DAY_OF_WEEK_42;
}

comptime {
    _ = REAL34_SIZE_IN_BLOCKS;
    _ = builtin;
}
