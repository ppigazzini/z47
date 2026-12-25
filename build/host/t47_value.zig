// SPDX-License-Identifier: GPL-3.0-only
//! The T47 DSL's values: upstream's src/t47/value.c, function for function in
//! the C's order. It parses a script's arguments into catalog parameters and
//! into TEMP_REGISTER_1, and renders a register as the text a script reads. The
//! six exports are value.h's, so upstream's dsl.c links against this owner as it
//! links against value.c.
//!
//! Strings arrive from Jim terminated, and each is read as the slice up to its
//! terminator. The C reads `arg[1]` of an argument that may be empty. Wherever it
//! does, the test that byte feeds is false for an empty argument whatever the
//! byte holds, so the port reads the length instead.
const std = @import("std");
const abi = @import("abi");
const jim = @import("jim");

const Interp = jim.Jim_Interp;
const Real34 = abi.Real34;
const RealContext = abi.RealContext;
const Mpz = abi.Mpz;
const calcRegister_t = i16;

const JIM_OK = jim.JIM_OK;
const JIM_ERR = jim.JIM_ERR;

// value.h
const DSL_NUM_LEN = 24;

// defines.h, typeDefinitions.h and items.h, as value.c reads them.
const FIRST_GLOBAL_REGISTER: calcRegister_t = 0;
const FIRST_LETTERED_REGISTER: calcRegister_t = 100;
const REGISTER_K: calcRegister_t = 111;
const FIRST_STAT_REGISTER: calcRegister_t = 112;
const REGISTER_S: calcRegister_t = 117;
const FIRST_SPARE_REGISTER: calcRegister_t = 118;
const FIRST_TEMP_REGISTER: calcRegister_t = 135;
const TEMP_REGISTER_1 = FIRST_TEMP_REGISTER;
const INVALID_VARIABLE: calcRegister_t = 2199;
const LAST_ITEM = 3616;
const INVALID_MENU = LAST_ITEM;
const TM_SOLVE = 10010;
const ITM_INFINITY = 924;
const ITM_INTEGRAL_YX = 1690;
const ITM_INTEGRAL = 1700;
const ITM_PNORM = 2704;
const FIRST_LC_LOCAL_LABEL = 112;
const STRING_LABEL_VARIABLE = 253;
const LAST_GLOBAL_FLAG = 111;
const FLAG_X = 100;
const FLAG_K = 111;
const FLAG_M = 211;
const CAT_STATUS = 0x00f0;
const CAT_SYFL = 8 << 4;
const CMP_NAME = 3;
const TAM_MAX_BITS = 14;
const TAM_MAX_MASK = 0x3fff;
const PTP_STATUS = 0x1e00;
const PTP_NUMBER_8_16 = 10 << 9;
const PARAM_DECLARE_LABEL = 1;
const PARAM_LABEL = 2;
const PARAM_REGISTER = 3;
const PARAM_FLAG = 4;
const PARAM_NUMBER_8 = 5;
const PARAM_NUMBER_16 = 6;
const PARAM_COMPARE = 7;
const PARAM_SKIP_BACK = 9;
const PARAM_NUMBER_8_16 = 10;
const PARAM_SHUFFLE = 11;
const PARAM_MENU = 12;
const pNorm_0_NNZ = 0;
const pNorm_1_CNORM = 1;
const pNorm_2_ENORM = 2;
const pNorm_inf_RNORM = ITM_INFINITY;
const MAX_STRING_BYTE_LENGTH = 1020;
const BYTES_PER_BLOCK = 4;
const REAL34_SIZE_IN_BYTES = 16;
const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtTime: u32 = 3;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtShortInteger: u32 = 8;
const amNone: u32 = 5;
const amAngleMask: u32 = 15;

// decContext.h's enum rounding.
const DEC_ROUND_DOWN: c_int = 5;

extern const registerFlagLetters: [27]u8;
extern const indexOfItems: [LAST_ITEM + 1]abi.Item;
extern var ctxtReal34: RealContext;

extern fn regInRange(regist: u16) bool;
extern fn utf8ToString(utf8In: [*:0]const u8, strIn: [*]u8) void;
extern fn stringToUtf8(strIn: [*]const u8, utf8In: [*]u8) void;
extern fn isFunctionAllowingNewVariable(op: u16) bool;
extern fn findOrAllocateNamedVariable(variableName: [*]const u8) calcRegister_t;
extern fn findNamedVariable(variableName: [*]const u8) calcRegister_t;
extern fn findNamedLabel(labelName: [*]const u8, labelType: u8) calcRegister_t;
extern fn compareString(stra: [*]const u8, strb: [*]const u8, comparisonType: i32) i32;
extern fn findMenu(buffer: [*]u8) i16;
extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterTag(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) ?[*]align(4) u8;
extern fn getAngularModeName(angularMode: c_int) [*:0]const u8;
extern fn getGapChar1Radix() [*:0]const u8;
extern fn timeToDisplayString(regist: calcRegister_t, displayString: [*]u8, ignoreTDisp: u8) void;
extern fn convertLongIntegerRegisterToLongInteger(regist: calcRegister_t, lgInt: *Mpz) void;
extern fn convertLongIntegerToLongIntegerRegister(lgInt: *const Mpz, regist: calcRegister_t) void;
extern fn longIntegerToAllocatedString(lgInt: *const Mpz, str: [*]u8, strLen: i32) void;
extern fn convertUInt64ToShortIntegerRegister(sign: i16, value: u64, base: u32, regist: calcRegister_t) void;
extern fn internalDateToJulianDay(source: *const Real34, destination: *Real34) void;
extern fn decomposeJulianDay(jd: *const Real34, year: *Real34, month: *Real34, day: *Real34) void;
extern fn composeJulianDay(year: *const Real34, month: *const Real34, day: *const Real34, jd: *Real34) void;
extern fn julianDayToInternalDate(source: *const Real34, destination: *Real34) void;
extern fn xcopy(dest: ?[*]u8, source: ?[*]const u8, n: u32) ?[*]u8;

// unitAlgebra.c. The C asks for OPTION_UNIT_ALGEBRA, which every PC_BUILD defines.
extern fn unitToAsciiString(blob: *const abi.units.UnitBlob, out: [*]u8) void;
extern fn unitParseAscii(in: [*:0]const u8, blob: *abi.units.UnitBlob) bool;

extern fn decQuadFromString(result: *Real34, string: [*:0]const u8, set: *RealContext) *Real34;
extern fn decQuadToString(source: *const Real34, string: [*]u8) [*]u8;
extern fn decQuadIsNaN(source: *const Real34) u32;
extern fn decQuadIsSigned(source: *const Real34) u32;
extern fn decQuadCopyAbs(result: *Real34, source: *const Real34) *Real34;
extern fn decQuadToInt32(source: *const Real34, set: *RealContext, round: c_int) i32;
extern fn decQuadToUInt32(source: *const Real34, set: *RealContext, round: c_int) u32;
extern fn decQuadZero(result: *Real34) *Real34;
extern fn decQuadFromInt32(result: *Real34, value: i32) *Real34;
extern fn decQuadMultiply(result: *Real34, lhs: *const Real34, rhs: *const Real34, set: *RealContext) *Real34;
extern fn decQuadAdd(result: *Real34, lhs: *const Real34, rhs: *const Real34, set: *RealContext) *Real34;

extern fn __gmpz_init(x: *Mpz) void;
extern fn __gmpz_clear(x: *Mpz) void;
extern fn __gmpz_set_str(rop: *Mpz, str: [*:0]const u8, base: c_int) c_int;

fn registerData(regist: calcRegister_t) [*]align(4) u8 {
    return getRegisterDataPointer(regist).?;
}

/// REGISTER_REAL34_DATA.
fn registerReal34(regist: calcRegister_t) *Real34 {
    return std.mem.bytesAsValue(Real34, registerData(regist)[0..REAL34_SIZE_IN_BYTES]);
}

/// REGISTER_IMAG34_DATA.
fn registerImag34(regist: calcRegister_t) *Real34 {
    return std.mem.bytesAsValue(Real34, registerData(regist)[REAL34_SIZE_IN_BYTES..][0..REAL34_SIZE_IN_BYTES]);
}

/// REGISTER_STRING_DATA: the text after the string header.
fn registerString(regist: calcRegister_t) [*]u8 {
    return registerData(regist) + @sizeOf(abi.StrLgIntHeader);
}

/// TO_BLOCKS.
fn toBlocks(n: usize) usize {
    return (n + BYTES_PER_BLOCK - 1) / BYTES_PER_BLOCK;
}

/// True for a non-empty argument of decimal digits only, the C's
/// `arg[0] != '\0' && arg[strspn(arg, "0123456789")] == '\0'`.
fn isDigits(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

/// strtol over an argument `isDigits` admitted: no sign, no space, and a value
/// past the range saturates, which every caller reads as out of range.
fn digitsValue(digits: []const u8) u64 {
    return std.fmt.parseUnsigned(u64, digits, 10) catch std.math.maxInt(u64);
}

/// strncpy into `destination` with its last byte set to the terminator.
fn copyTruncated(destination: []u8, source: []const u8) [:0]u8 {
    const n = @min(source.len, destination.len - 1);
    @memcpy(destination[0..n], source[0..n]);
    @memset(destination[n..], 0);
    return destination[0..n :0];
}

/// strncat: at most `n` bytes of `source` after the terminator, then a
/// terminator.
fn appendBounded(destination: []u8, source: []const u8, n: usize) void {
    const end = std.mem.indexOfScalar(u8, destination, 0).?;
    const count = @min(source.len, n);
    @memcpy(destination[end..][0..count], source[0..count]);
    destination[end + count] = 0;
}

/// snprintf: as much of the text as fits before the last byte, then a
/// terminator.
fn printTruncated(buffer: []u8, comptime format: []const u8, args: anytype) void {
    var writer: std.Io.Writer = .fixed(buffer[0 .. buffer.len - 1]);
    writer.print(format, args) catch {};
    buffer[writer.end] = 0;
}

/// Render a number for a message text. Jim_SetResultFormatted takes %s and %#s
/// and nothing else, so a number reaches a message as text. DSL_NUM_LEN holds
/// the longest long long, its sign and the terminator.
pub export fn dslNum(buffer: [*]u8, value: c_longlong) [*:0]const u8 {
    return std.mem.printSentinel(buffer[0..DSL_NUM_LEN], "{d}", .{value}, 0) catch unreachable;
}

/// True when the argument is not supported in scripts.
fn dslUnsupportedArg(interp: *Interp, arg: []const u8, kind: [*:0]const u8) bool {
    if (arg.len >= 2 and arg[0] == '.') {
        jim.Jim_SetResultFormatted(interp, "local %s '.NN' not supported in scripts", kind);
        return true;
    }
    if (arg.len >= 2 and arg[0] == '-' and arg[1] == '>') {
        jim.Jim_SetResultFormatted(interp, "indirect %s '->...' not supported in scripts", kind);
        return true;
    }
    return false;
}

/// The index of `letter` in registerFlagLetters, its terminator included, as
/// strchr finds it.
fn letterIndex(letter: u8) ?u16 {
    const index = std.mem.indexOfScalar(u8, &registerFlagLetters, std.ascii.toUpper(letter)) orelse return null;
    return @intCast(index);
}

/// Return the register number for a given letter.
fn dslRegisterFromLetter(letter: u8) calcRegister_t {
    const idx: calcRegister_t = @intCast(letterIndex(letter) orelse return INVALID_VARIABLE);
    if (idx <= REGISTER_K - FIRST_LETTERED_REGISTER) {
        return FIRST_LETTERED_REGISTER + idx;
    }
    if (idx <= REGISTER_S - FIRST_STAT_REGISTER + 12) {
        return FIRST_STAT_REGISTER + (idx - 12);
    }
    return FIRST_SPARE_REGISTER + (idx - 18);
}

/// Parse a register argument.
pub export fn dslParseRegisterArg(interp: *Interp, op: i16, arg: [*:0]const u8, outParam: *u16) c_int {
    var internalName: [64]u8 = undefined;
    const text = std.mem.span(arg);

    if (dslUnsupportedArg(interp, text, "register")) {
        return JIM_ERR;
    }

    if (isDigits(text)) {
        const n = digitsValue(text);
        if (n > 99) {
            jim.Jim_SetResultFormatted(interp, "register number out of range: '%s'", arg);
            return JIM_ERR;
        }
        const reg: calcRegister_t = FIRST_GLOBAL_REGISTER + @as(calcRegister_t, @intCast(n));
        if (!regInRange(@bitCast(reg))) {
            jim.Jim_SetResultFormatted(interp, "invalid register: '%s'", arg);
            return JIM_ERR;
        }
        outParam.* = @bitCast(reg);
        return JIM_OK;
    }

    // A solver/integrator variable operand names a variable, never a lettered stack register, so a single-letter name like x must resolve as the named
    // variable below, not as register X. SOLVE and PLT f carry param TM_SOLVE; the two integrate items take the integration variable but carry TM_REGISTER,
    // so list them by index. STO/RCL-style operands keep the bare letter as a stack register.
    const solverVariableOperand = (op >= 0 and op < LAST_ITEM) and
        (indexOfItems[@intCast(op)].param == TM_SOLVE or op == ITM_INTEGRAL or op == ITM_INTEGRAL_YX);

    if (!solverVariableOperand and text.len == 1 and std.ascii.isAlphabetic(text[0])) {
        const reg = dslRegisterFromLetter(text[0]);
        if (reg == INVALID_VARIABLE or !regInRange(@bitCast(reg))) {
            jim.Jim_SetResultFormatted(interp, "invalid register letter: '%s'", arg);
            return JIM_ERR;
        }
        outParam.* = @bitCast(reg);
        return JIM_OK;
    }

    if (text.len >= internalName.len / 2) {
        jim.Jim_SetResultFormatted(interp, "register name too long: '%s'", arg);
        return JIM_ERR;
    }
    utf8ToString(arg, &internalName);
    var reg: calcRegister_t = undefined;
    if (isFunctionAllowingNewVariable(@bitCast(op))) {
        reg = findOrAllocateNamedVariable(&internalName);
    } else {
        reg = findNamedVariable(&internalName);
        if (reg == INVALID_VARIABLE) {
            jim.Jim_SetResultFormatted(interp, "undefined variable: '%s'", arg);
            return JIM_ERR;
        }
    }
    if (reg == INVALID_VARIABLE) {
        jim.Jim_SetResultFormatted(interp, "could not allocate variable: '%s'", arg);
        return JIM_ERR;
    }
    outParam.* = @bitCast(reg);
    return JIM_OK;
}

/// Parse a label argument.
fn dslParseLabelArg(interp: *Interp, arg: [*:0]const u8, outParam: *u16) c_int {
    var internalName: [64]u8 = undefined;
    const text = std.mem.span(arg);

    if (isDigits(text)) {
        const n = digitsValue(text);
        if (n > 99) {
            jim.Jim_SetResultFormatted(interp, "label number out of range: '%s'", arg);
            return JIM_ERR;
        }
        outParam.* = @intCast(n);
        return JIM_OK;
    }

    if (text.len == 1) {
        const c = text[0];
        // A single letter A-L / a-l names a local label, but a global label with that exact name would otherwise be unreachable, so prefer an
        // existing global label (resolved below) and map to the local-label number only when no such global label exists.
        utf8ToString(arg, &internalName);
        if (findNamedLabel(&internalName, STRING_LABEL_VARIABLE) == INVALID_VARIABLE) {
            if (c >= 'A' and c <= 'L') {
                outParam.* = 100 + @as(u16, c - 'A');
                return JIM_OK;
            }
            if (c >= 'a' and c <= 'l') {
                outParam.* = FIRST_LC_LOCAL_LABEL + @as(u16, c - 'a');
                return JIM_OK;
            }
        }
    }

    if (text.len >= internalName.len / 2) {
        jim.Jim_SetResultFormatted(interp, "label name too long: '%s'", arg);
        return JIM_ERR;
    }
    utf8ToString(arg, &internalName);
    const label = findNamedLabel(&internalName, STRING_LABEL_VARIABLE);
    if (label == INVALID_VARIABLE) {
        jim.Jim_SetResultFormatted(interp, "label not found: '%s'", arg);
        return JIM_ERR;
    }
    outParam.* = @bitCast(label);
    return JIM_OK;
}

/// Parse a flag argument.
pub export fn dslParseFlagArg(interp: *Interp, arg: [*:0]const u8, outParam: *u16) c_int {
    var internalName: [64]u8 = undefined;
    const text = std.mem.span(arg);

    if (dslUnsupportedArg(interp, text, "flag")) {
        return JIM_ERR;
    }

    if (isDigits(text)) {
        const n = digitsValue(text);
        if (n > LAST_GLOBAL_FLAG) {
            jim.Jim_SetResultFormatted(interp, "flag number out of range: '%s'", arg);
            return JIM_ERR;
        }
        outParam.* = @intCast(n);
        return JIM_OK;
    }

    if (text.len == 1 and std.ascii.isAlphabetic(text[0])) {
        const idx = letterIndex(text[0]) orelse {
            jim.Jim_SetResultFormatted(interp, "invalid flag letter: '%s'", arg);
            return JIM_ERR;
        };
        if (idx <= FLAG_K - FLAG_X) {
            outParam.* = FLAG_X + idx;
        } else {
            outParam.* = FLAG_M + (idx - 12);
        }
        return JIM_OK;
    }

    if (text.len >= internalName.len / 2) {
        jim.Jim_SetResultFormatted(interp, "flag name too long: '%s'", arg);
        return JIM_ERR;
    }
    utf8ToString(arg, &internalName);
    for (indexOfItems[0..LAST_ITEM]) |*item| {
        if ((item.status & CAT_STATUS) == CAT_SYFL and compareString(&internalName, &item.itemCatalogName, CMP_NAME) == 0) {
            outParam.* = item.param;
            return JIM_OK;
        }
    }
    jim.Jim_SetResultFormatted(interp, "system flag not found: '%s'", arg);
    return JIM_ERR;
}

/// Parse a numeric argument.
fn dslParseNumericArg(interp: *Interp, index: i16, arg: [*:0]const u8, outParam: *u16) c_int {
    const item = indexOfItems[@intCast(index)];
    const minVal: u16 = item.tamMinMax >> TAM_MAX_BITS;
    const maxVal: u16 = item.tamMinMax & TAM_MAX_MASK;
    const text = std.mem.span(arg);

    if (index == ITM_PNORM) {
        if (std.ascii.eqlIgnoreCase(text, "NNZ")) {
            outParam.* = pNorm_0_NNZ;
            return JIM_OK;
        }
        if (std.ascii.eqlIgnoreCase(text, "CNORM")) {
            outParam.* = pNorm_1_CNORM;
            return JIM_OK;
        }
        if (std.ascii.eqlIgnoreCase(text, "ENORM")) {
            outParam.* = pNorm_2_ENORM;
            return JIM_OK;
        }
        if (std.ascii.eqlIgnoreCase(text, "RNORM") or std.ascii.eqlIgnoreCase(text, "inf") or std.ascii.eqlIgnoreCase(text, "INFINITY")) {
            outParam.* = pNorm_inf_RNORM;
            return JIM_OK;
        }
    }

    if (!isDigits(text)) {
        jim.Jim_SetResultFormatted(interp, "expected numeric argument, got '%s'", arg);
        return JIM_ERR;
    }
    const n = digitsValue(text);
    if ((item.status & PTP_STATUS) == PTP_NUMBER_8_16 and n >= 250 and n <= 499) {
        outParam.* = @intCast(n);
        return JIM_OK;
    }
    if (n < minVal or n > maxVal) {
        var lo: [DSL_NUM_LEN]u8 = undefined;
        var hi: [DSL_NUM_LEN]u8 = undefined;
        jim.Jim_SetResultFormatted(interp, "value out of range [%s,%s]: '%s'", dslNum(&lo, minVal), dslNum(&hi, maxVal), arg);
        return JIM_ERR;
    }
    outParam.* = @intCast(n);
    return JIM_OK;
}

/// Parse a menu argument.
fn dslParseMenuArg(interp: *Interp, arg: [*:0]const u8, outParam: *u16) c_int {
    var internalName: [64]u8 = undefined;

    if (std.mem.len(arg) >= internalName.len / 2) {
        jim.Jim_SetResultFormatted(interp, "menu name too long: '%s'", arg);
        return JIM_ERR;
    }
    utf8ToString(arg, &internalName);
    const menu = findMenu(&internalName);
    if (menu == INVALID_MENU) {
        jim.Jim_SetResultFormatted(interp, "menu not found: '%s'", arg);
        return JIM_ERR;
    }
    outParam.* = @bitCast(menu);
    return JIM_OK;
}

/// Generic parameter parser for catalog functions. Dispatches calls to the above
/// type-specific parsers.
pub export fn dslParseParam(interp: *Interp, index: i16, arg: [*:0]const u8, outParam: *u16) c_int {
    const paramMode: u16 = (indexOfItems[@intCast(index)].status & PTP_STATUS) >> 9;

    switch (paramMode) {
        PARAM_REGISTER => return dslParseRegisterArg(interp, index, arg, outParam),
        PARAM_LABEL, PARAM_DECLARE_LABEL => return dslParseLabelArg(interp, arg, outParam),
        PARAM_FLAG => return dslParseFlagArg(interp, arg, outParam),
        PARAM_COMPARE => {
            const text = std.mem.span(arg);
            if (std.mem.eql(u8, text, "0")) {
                _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
                _ = decQuadZero(registerReal34(TEMP_REGISTER_1));
                outParam.* = TEMP_REGISTER_1;
                return JIM_OK;
            }
            if (std.mem.eql(u8, text, "1")) {
                _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
                _ = decQuadFromInt32(registerReal34(TEMP_REGISTER_1), 1);
                outParam.* = TEMP_REGISTER_1;
                return JIM_OK;
            }
            return dslParseRegisterArg(interp, index, arg, outParam);
        },
        PARAM_NUMBER_8, PARAM_NUMBER_16, PARAM_NUMBER_8_16, PARAM_SKIP_BACK => return dslParseNumericArg(interp, index, arg, outParam),
        PARAM_SHUFFLE => return dslParseNumericArg(interp, index, arg, outParam),
        PARAM_MENU => return dslParseMenuArg(interp, arg, outParam),
        else => {
            var pm: [DSL_NUM_LEN]u8 = undefined;
            jim.Jim_SetResultFormatted(interp, "parameter type %s not supported in scripts", dslNum(&pm, paramMode));
            return JIM_ERR;
        },
    }
}

/// Convert register contents to Tcl string representation: a real, a real with
/// a unit, a complex, a string, a short or long integer, a date or a time. Any other type reads
/// "<unsupported>".
pub export fn convertRegisterToString(regist: calcRegister_t, buffer: [*]u8, bufferSize: usize) c_int {
    if (bufferSize < 256) {
        return JIM_ERR;
    }
    const out = buffer[0..bufferSize];

    switch (getRegisterDataType(regist)) {
        dtReal34 => {
            _ = decQuadToString(registerReal34(regist), buffer);
            const am = getRegisterTag(regist) & amAngleMask;
            if (am != amNone) {
                const len = std.mem.indexOfScalar(u8, out, 0).?;
                appendBounded(out, " ", bufferSize - len - 1);
                appendBounded(out, std.mem.span(getAngularModeName(@intCast(am))), bufferSize - len - 2);
            }
        },
        abi.units.dtUnitReal34 => {
            var unit: [abi.units.UNIT_ASCII_MAX + 1]u8 = undefined;
            unitToAsciiString(abi.registerUnitBlob(regist), &unit);
            _ = decQuadToString(registerReal34(regist), buffer);
            const len = std.mem.indexOfScalar(u8, out, 0).?;
            printTruncated(out[len..], " U{{{s}}}", .{std.mem.sliceTo(&unit, 0)});
        },
        dtComplex34 => {
            var realStr: [512]u8 = undefined;
            var imagStr: [512]u8 = undefined;
            _ = decQuadToString(registerReal34(regist), &realStr);
            _ = decQuadToString(registerImag34(regist), &imagStr);
            const realText = std.mem.sliceTo(&realStr, 0);
            const imagText = std.mem.sliceTo(&imagStr, 0);

            if (decQuadIsSigned(registerImag34(regist)) != 0) {
                printTruncated(out, "{s} - ix{s}", .{ realText, imagText[1..] });
            } else {
                printTruncated(out, "{s} + ix{s}", .{ realText, imagText });
            }
        },
        dtString => {
            stringToUtf8(registerString(regist), buffer);
        },
        dtShortInteger => {
            const value = std.mem.readInt(u64, registerData(regist)[0..8], .native);
            printTruncated(out, "{x:0>8}-{x:0>8} (base {d})", .{ @as(u32, @truncate(value >> 32)), @as(u32, @truncate(value)), getRegisterTag(regist) });
        },
        dtLongInteger => {
            var lgInt: Mpz = undefined;
            convertLongIntegerRegisterToLongInteger(regist, &lgInt);
            longIntegerToAllocatedString(&lgInt, buffer, @intCast(bufferSize));
            __gmpz_clear(&lgInt);
        },
        dtDate => {
            var j: Real34 = undefined;
            var y: Real34 = undefined;
            var m: Real34 = undefined;
            var d: Real34 = undefined;

            internalDateToJulianDay(registerReal34(regist), &j);
            decomposeJulianDay(&j, &y, &m, &d);

            const sign: []const u8 = if (decQuadIsSigned(&y) != 0) "-" else "";
            _ = decQuadCopyAbs(&y, &y);

            // Format as YYYY-MM-DD (ISO format)
            printTruncated(out, "{s}{d:0>4}-{d:0>2}-{d:0>2}", .{
                sign,
                decQuadToUInt32(&y, &ctxtReal34, DEC_ROUND_DOWN),
                decQuadToUInt32(&m, &ctxtReal34, DEC_ROUND_DOWN),
                decQuadToUInt32(&d, &ctxtReal34, DEC_ROUND_DOWN),
            });
        },
        dtTime => {
            // Zeroed: the radix test below compares radixLen bytes where strncmp
            // stops at the terminator, so it may read past the formatted text.
            var timeStr: [512]u8 = @splat(0);
            var radix: [4]u8 = undefined;
            var src: usize = 0;
            var dst: usize = 0;

            // The calculator's own formatter. ignoreTDisp gives every digit, as the register browser does.
            timeToDisplayString(regist, &timeStr, 1);

            const mark = getGapChar1Radix();
            if (mark[1] != 1) {
                const markText = std.mem.span(mark);
                @memcpy(radix[0..markText.len], markText);
                radix[markText.len] = 0;
            } else {
                radix[0] = mark[0];
                radix[1] = 0;
            }
            const radixLen = std.mem.indexOfScalar(u8, &radix, 0).?;

            // Digits, colons and a '.' radix only. The sign column and the group separators are display, not value.
            while (timeStr[src] != 0) {
                const c = timeStr[src];
                if (std.ascii.isDigit(c) or c == ':' or c == '-') {
                    out[dst] = c;
                    dst += 1;
                    src += 1;
                } else if (std.mem.eql(u8, timeStr[src..][0..radixLen], radix[0..radixLen])) {
                    out[dst] = '.';
                    dst += 1;
                    src += radixLen;
                } else {
                    src += 1;
                }
            }
            out[dst] = 0;

            if (out[1] == ':') { // pad a single digit hour, so the reading parses back as a time
                std.mem.copyBackwards(u8, out[1 .. dst + 2], out[0 .. dst + 1]);
                out[0] = '0';
            }
        },
        else => {
            const unsupported = "<unsupported>";
            @memcpy(out[0..unsupported.len], unsupported);
            @memset(out[unsupported.len .. bufferSize - 1], 0);
            out[bufferSize - 1] = 0;
        },
    }
    return JIM_OK;
}

fn isIx(text: []const u8, i: usize) bool {
    return (text[i] == 'i' or text[i] == 'I') and (text[i + 1] == 'x' or text[i + 1] == 'X');
}

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

/// The first "ix" that starts before the last two bytes.
fn ixPosition(text: []const u8) ?usize {
    for (0..text.len - 2) |i| {
        if (isIx(text, i)) return i;
    }
    return null;
}

/// The last '+' and the last '-' followed by a blank, before the last two bytes.
const SignPositions = struct { plus: ?usize, minus: ?usize };

fn signPositions(text: []const u8) SignPositions {
    var positions: SignPositions = .{ .plus = null, .minus = null };
    for (0..text.len - 2) |i| {
        if (text[i] == '+' and isBlank(text[i + 1])) {
            positions.plus = i;
        } else if (text[i] == '-' and isBlank(text[i + 1])) {
            positions.minus = i;
        }
    }
    return positions;
}

fn before(position: ?usize, limit: usize) bool {
    const p = position orelse return false;
    return p < limit;
}

/// True for "a + ix b" and "a - ix b": an "ix", with a sign and a blank before it.
fn isComplexNumber(str: []const u8) bool {
    if (str.len < 5) {
        return false;
    }

    const ixPos = ixPosition(str) orelse return false;
    const signs = signPositions(str);
    return before(signs.plus, ixPos) or before(signs.minus, ixPos);
}

/// The text after a sign and its blanks, copied, with a trailing "ix" dropped.
fn imaginaryText(destination: []u8, text: []const u8, signPos: usize) usize {
    var startImag = signPos + 2;
    while (startImag < text.len and isBlank(text[startImag])) {
        startImag += 1;
    }
    var imagLen = copyTruncated(destination[0..512], text[startImag..]).len;
    if (imagLen > 2 and (destination[imagLen - 2] == 'i' or destination[imagLen - 2] == 'I') and (destination[imagLen - 1] == 'x' or destination[imagLen - 1] == 'X')) {
        destination[imagLen - 2] = 0;
        imagLen -= 2;
    }
    return imagLen;
}

fn parseComplexToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    _ = interp;
    var buffer: [1024]u8 = undefined;
    const text = copyTruncated(&buffer, std.mem.span(valueArg));

    const ixPos = ixPosition(text) orelse return JIM_ERR;
    const signs = signPositions(text);

    var realPart: [512]u8 = undefined;
    // One byte beyond the C's 512: a 511-byte imaginary part gains its sign in
    // place below, and the C writes that byte past its array.
    var imagPart: [512 + 1]u8 = undefined;

    if (before(signs.plus, ixPos)) {
        const plusPos = signs.plus.?;
        _ = copyTruncated(&realPart, text[0..plusPos]);
        _ = imaginaryText(&imagPart, text, plusPos);
    } else if (before(signs.minus, ixPos)) {
        const minusPos = signs.minus.?;
        _ = copyTruncated(&realPart, text[0..minusPos]);
        const len = imaginaryText(&imagPart, text, minusPos);

        if (len > 0 and imagPart[0] != '-') {
            std.mem.copyBackwards(u8, imagPart[1 .. len + 2], imagPart[0 .. len + 1]);
            imagPart[0] = '-';
        }
    } else {
        return JIM_ERR;
    }

    _ = reallocateRegister(TEMP_REGISTER_1, dtComplex34, 0, amNone);

    var realVal: Real34 = undefined;
    var imagVal: Real34 = undefined;
    _ = decQuadFromString(&realVal, realPart[0..std.mem.indexOfScalar(u8, &realPart, 0).? :0], &ctxtReal34);
    _ = decQuadFromString(&imagVal, imagPart[0..std.mem.indexOfScalar(u8, &imagPart, 0).? :0], &ctxtReal34);

    if (decQuadIsNaN(&realVal) != 0 or decQuadIsNaN(&imagVal) != 0) {
        return JIM_ERR;
    }

    registerReal34(TEMP_REGISTER_1).* = realVal;
    registerImag34(TEMP_REGISTER_1).* = imagVal;

    return JIM_OK;
}

/// A digit of a base up to 16, either case.
fn digitValue(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'A'...'F' => 10 + (c - 'A'),
        'a'...'f' => 10 + (c - 'a'),
        else => null,
    };
}

/// atoi over the base after '#', which isShortInteger admitted as at most two
/// digits; none reads as 0.
fn baseValue(text: []const u8) u32 {
    var value: u32 = 0;
    for (text) |c| {
        if (!std.ascii.isDigit(c)) break;
        value = value * 10 + (c - '0');
    }
    return value;
}

/// strtoull over what isShortInteger admitted: an optional '-' and digits of
/// `base`. Past 64 bits the value saturates, sign or not, and otherwise a '-'
/// negates it modulo 2^64. Null where strtoull would stop before the end.
fn unsignedValue(text: []const u8, base: u32) ?u64 {
    const negative = text.len > 0 and text[0] == '-';
    const digits = text[@intFromBool(negative)..];
    if (digits.len == 0) return null;

    var value: u64 = 0;
    var overflow = false;
    for (digits) |c| {
        const digit = digitValue(c) orelse return null;
        if (digit >= base) return null;
        if (overflow) continue;
        const product = @mulWithOverflow(value, base);
        const sum = @addWithOverflow(product[0], digit);
        if (product[1] != 0 or sum[1] != 0) {
            overflow = true;
        } else {
            value = sum[0];
        }
    }
    if (overflow) return std.math.maxInt(u64);
    return if (negative) 0 -% value else value;
}

/// Check if a string represents a short integer in the format NNN#bb (base 2-16).
fn isShortInteger(str: []const u8) bool {
    // Must have at least one digit, '#', and 1-2 digit base (e.g., "42#10" or "FF#16")
    if (str.len < 4) {
        return false;
    }

    // Find the '#' separator
    const hashPos = std.mem.indexOfScalar(u8, str, '#') orelse return false;
    if (hashPos == 0) {
        return false;
    }

    // Base should be 1-2 digits (2-16)
    const baseStr = str[hashPos + 1 ..];
    if (baseStr.len < 1 or baseStr.len > 2) {
        return false;
    }
    for (baseStr) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    const base = baseValue(baseStr);
    if (base < 2 or base > 16) {
        return false;
    }

    // Validate the integer part (before '#'), after an optional negative sign
    var intPart = str[0..hashPos];
    if (intPart[0] == '-') {
        intPart = intPart[1..];
    }
    if (intPart.len == 0) {
        return false;
    }

    // Validate digits are valid for the base
    for (intPart) |c| {
        const digit = digitValue(c) orelse return false;
        if (digit >= base) return false;
    }

    return true;
}

fn parseShortIntegerToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    _ = interp;
    var buffer: [64]u8 = undefined;
    const text = copyTruncated(&buffer, std.mem.span(valueArg));

    const hashPos = std.mem.indexOfScalar(u8, text, '#') orelse return JIM_ERR;
    if (hashPos == 0) {
        return JIM_ERR;
    }

    const base = baseValue(text[hashPos + 1 ..]);
    if (base < 2 or base > 16) {
        return JIM_ERR;
    }

    const intVal = unsignedValue(text[0..hashPos], base) orelse return JIM_ERR;

    _ = reallocateRegister(TEMP_REGISTER_1, dtShortInteger, 0, amNone);
    convertUInt64ToShortIntegerRegister(0, intVal, base, TEMP_REGISTER_1);

    return JIM_OK;
}

fn isLongInteger(str: []const u8) bool {
    // Long integers are just digit strings (optionally with negative sign)
    if (str.len < 1) {
        return false;
    }
    const intPart = if (str[0] == '-') str[1..] else str;
    if (intPart.len == 0) {
        return false;
    }
    for (intPart) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

fn parseLongIntegerToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    _ = interp;
    var lgInt: Mpz = undefined;
    __gmpz_init(&lgInt);

    // GMP's string conversion, decimal
    _ = __gmpz_set_str(&lgInt, valueArg, 10);

    _ = reallocateRegister(TEMP_REGISTER_1, dtLongInteger, 0, amNone);
    convertLongIntegerToLongIntegerRegister(&lgInt, TEMP_REGISTER_1);

    __gmpz_clear(&lgInt);

    return JIM_OK;
}

fn digitsAt(str: []const u8, comptime positions: []const usize) bool {
    inline for (positions) |i| {
        if (!std.ascii.isDigit(str[i])) return false;
    }
    return true;
}

fn isDateString(str: []const u8) bool {
    if (str.len < 10) {
        return false;
    }

    // Check for YYYY-MM-DD format (ISO-like)
    return str[4] == '-' and str[7] == '-' and digitsAt(str, &.{ 0, 1, 2, 3, 5, 6, 8, 9 });
}

fn isTimeString(str: []const u8) bool {
    if (str.len < 8) {
        return false;
    }

    // Check for HH:MM:SS format (ISO-like), optionally with a fraction
    if (str[2] != ':' or str[5] != ':' or !digitsAt(str, &.{ 0, 1, 3, 4, 6, 7 })) {
        return false;
    }
    if (str.len > 8) {
        if (str[8] != '.') {
            return false;
        }
        for (str[9..]) |c| {
            if (!std.ascii.isDigit(c)) return false;
        }
    }
    return true;
}

fn parseDateToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    _ = interp;
    var buffer: [32]u8 = undefined;
    const text = copyTruncated(&buffer, std.mem.span(valueArg));

    var y: Real34 = undefined;
    var m: Real34 = undefined;
    var d: Real34 = undefined;

    // Parse YYYY-MM-DD format
    if (text[4] == '-' and text[7] == '-') {
        buffer[4] = 0;
        _ = decQuadFromString(&y, buffer[0..4 :0], &ctxtReal34);
        buffer[7] = 0;
        _ = decQuadFromString(&m, buffer[5..7 :0], &ctxtReal34);
        _ = decQuadFromString(&d, buffer[8..text.len :0], &ctxtReal34);
    } else {
        return JIM_ERR;
    }

    // Compose Julian day
    var jd: Real34 = undefined;
    composeJulianDay(&y, &m, &d, &jd);

    _ = reallocateRegister(TEMP_REGISTER_1, dtDate, 0, amNone);
    julianDayToInternalDate(&jd, registerReal34(TEMP_REGISTER_1));

    return JIM_OK;
}

fn parseTimeToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    _ = interp;
    var buffer: [48]u8 = undefined; // HH:MM:SS. and 34 digits of fraction, the most a register holds
    const text = copyTruncated(&buffer, std.mem.span(valueArg));

    var h: Real34 = undefined;
    var m: Real34 = undefined;
    var s: Real34 = undefined;

    // Parse HH:MM:SS format
    if (text[2] == ':' and text[5] == ':') {
        var hourStr: [8]u8 = undefined;
        var minStr: [8]u8 = undefined;

        @memcpy(hourStr[0..2], text[0..2]);
        hourStr[2] = 0;
        _ = decQuadFromString(&h, hourStr[0..2 :0], &ctxtReal34);

        @memcpy(minStr[0..2], text[3..5]);
        minStr[2] = 0;
        _ = decQuadFromString(&m, minStr[0..2 :0], &ctxtReal34);

        // Seconds can have fractional part
        _ = decQuadFromString(&s, buffer[6..text.len :0], &ctxtReal34);
    } else {
        return JIM_ERR;
    }

    const hour = decQuadToInt32(&h, &ctxtReal34, DEC_ROUND_DOWN);
    const min = decQuadToInt32(&m, &ctxtReal34, DEC_ROUND_DOWN);
    const sec = decQuadToInt32(&s, &ctxtReal34, DEC_ROUND_DOWN);

    if (hour < 0 or hour > 23 or min < 0 or min > 59 or sec < 0 or sec > 59) {
        return JIM_ERR;
    }

    // Total seconds, real34 throughout. The seconds string carries its own fraction. A time register holds no half second offset.
    var total: Real34 = undefined;
    _ = decQuadMultiply(&h, &h, abi.constants.const34_3600(), &ctxtReal34);
    _ = decQuadMultiply(&m, &m, abi.constants.const34_60(), &ctxtReal34);
    _ = decQuadAdd(&total, &h, &m, &ctxtReal34);
    _ = decQuadAdd(&total, &total, &s, &ctxtReal34);

    _ = reallocateRegister(TEMP_REGISTER_1, dtTime, 0, amNone);
    registerReal34(TEMP_REGISTER_1).* = total;

    return JIM_OK;
}

/// A unit value into the temporary register: its number and the text between the
/// braces.
fn parseUnitValueToTempRegister(interp: *Interp, valueArg: [*:0]const u8, number: []const u8, unit: []const u8) c_int {
    var numPart: [128]u8 = undefined;
    var expr: [128]u8 = undefined; // eight ascii terms with exponents outgrow 64
    var blob: abi.units.UnitBlob = undefined;
    if (number.len < numPart.len and unit.len < expr.len) {
        if (unitParseAscii(copyTruncated(&expr, unit).ptr, &blob)) {
            _ = reallocateRegister(TEMP_REGISTER_1, abi.units.dtUnitReal34, 0, amNone);
            _ = decQuadFromString(registerReal34(TEMP_REGISTER_1), copyTruncated(&numPart, number).ptr, &ctxtReal34);
            abi.registerUnitBlob(TEMP_REGISTER_1).* = blob;
            return JIM_OK;
        }
    }
    jim.Jim_SetResultFormatted(interp, "cannot parse unit value: '%s'", valueArg);
    return JIM_ERR;
}

/// Parse a value string into TEMP_REGISTER_1 as the first type that reads it: a
/// unit value, a date, a time, a short integer, a long integer, a complex, a
/// real, and failing those a string.
pub export fn parseValueToTempRegister(interp: *Interp, valueArg: [*:0]const u8) c_int {
    const text = std.mem.span(valueArg);
    // Try parsing in documented order: unit value, date, time, short int, long int, complex, real, string

    // 0. Try a unit value: the display form "0.9144 U{m/s^2}", as convertRegisterToString prints it
    if (std.mem.indexOf(u8, text, " U{")) |at| {
        if (std.mem.indexOfScalarPos(u8, text, at, '}') == text.len - 1) {
            return parseUnitValueToTempRegister(interp, valueArg, text[0..at], text[at + 3 .. text.len - 1]);
        }
    }

    // 1. Try date (YYYY-MM-DD format)
    if (isDateString(text)) {
        if (parseDateToTempRegister(interp, valueArg) == JIM_OK) {
            return JIM_OK;
        }
    }

    // 2. Try time (HH:MM:SS format)
    if (isTimeString(text)) {
        if (parseTimeToTempRegister(interp, valueArg) == JIM_OK) {
            return JIM_OK;
        }
    }

    // 3. Try short integer (NNN#bb format where NNN is the integer and bb is base 2-16)
    if (isShortInteger(text)) {
        if (parseShortIntegerToTempRegister(interp, valueArg) == JIM_OK) {
            return JIM_OK;
        }
    }

    // 3. Try long integer - plain digit strings without base affix (e.g., "12345")
    if (isLongInteger(text)) {
        if (parseLongIntegerToTempRegister(interp, valueArg) == JIM_OK) {
            return JIM_OK;
        }
    }

    // 4. Try complex number (a + ix b format)
    if (isComplexNumber(text)) {
        if (parseComplexToTempRegister(interp, valueArg) == JIM_OK) {
            return JIM_OK;
        }
    }

    // 6. Try real number
    _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
    _ = decQuadFromString(registerReal34(TEMP_REGISTER_1), valueArg, &ctxtReal34);

    if (decQuadIsNaN(registerReal34(TEMP_REGISTER_1)) == 0) {
        return JIM_OK;
    }

    // 7. Fall back to string. The register takes as many bytes as the UTF-8
    // text; the internal form is never longer, and the bytes past it are zero
    // rather than whatever the allocation held.
    const stringLen = text.len + 1;
    const internalStr = std.heap.c_allocator.alloc(u8, stringLen) catch @panic("out of memory");
    defer std.heap.c_allocator.free(internalStr);
    @memset(internalStr, 0);
    utf8ToString(valueArg, internalStr.ptr);

    if (std.mem.indexOfScalar(u8, internalStr, 0).? >= MAX_STRING_BYTE_LENGTH) {
        jim.Jim_SetResultString(interp, "string too long for a register", -1);
        return JIM_ERR;
    }

    _ = reallocateRegister(TEMP_REGISTER_1, dtString, @intCast(toBlocks(stringLen)), amNone);
    _ = xcopy(registerString(TEMP_REGISTER_1), internalStr.ptr, @intCast(stringLen));

    return JIM_OK;
}
