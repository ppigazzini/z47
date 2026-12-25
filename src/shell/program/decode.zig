// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/programming/decode.c: the opcode -> display-string
// decoder used by the program editor and step display. decodeOneStep (and the
// _XPORT/_ALIAS variants) render one program step into tmpString; decodeOp
// formats instruction parameters (registers, labels, flags, numbers, menus,
// shuffles, KEYG/KEYX pairs); decodeLiteral renders embedded literals
// (numbers, strings, complex, date/time/DMS angles); _decodeNumeral applies
// the digit-grouping / radix / exponent display rules. The shuffleReg /
// supDigit / baseChars / angleChars tables are exported (print.c and
// manage.c index them) and live in QSPI on old_hw exactly like the C TO_QSPI.
//
// Faithful, line-by-line port of the C. listPrograms / listLabelsAndPrograms
// are host-only console dumps with no caller in the tree (only a commented-out
// reference in config.c), exported on every non-DMCP build the way the C
// declares them. The sprintf bug-path diagnostics and !DMCP_BUILD printf
// diagnostics carry no control flow and are dropped, matching the sibling
// owners. Not reachable from the testSuite; verified by build/link on every
// target plus the boundary gates.

const std = @import("std");
const builtin = @import("builtin");
const frontier_build_options = @import("frontier_build_options");
const frontier_print = @import("../print/print.zig");
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;
const ir_printing: bool = frontier_build_options.ir_printing;

// TO_QSPI data tables go to the executable QSPI region on old_hw DM42.
const code_section = abi.codeSection(frontier_build_options.dmcp_build and frontier_build_options.old_hw);
const code_data_section = abi.codeDataSection(frontier_build_options.dmcp_build and frontier_build_options.old_hw);

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const calcRegister_t = i16;
const bool_t = u8; // C bool_t is one byte (typeDefinitions.h: typedef bool bool_t); u32 here made every store through it write 3 bytes past the global
const angularMode_t = c_int;

const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const abi = @import("abi"); // shared ABI bindings
const numeral_decode = @import("numeral_decode.zig"); // std-only numeral -> display-string formatter
const program_step_opcode = @import("program_step_opcode.zig"); // std-only program-step opcode/bound
const frontier_char_string = @import("../display/text/char_string.zig");
const frontier_conversion_units = @import("../convert/conversion_units.zig");
const frontier_date_time = @import("../convert/date_time.zig");
const frontier_display = @import("../display/display.zig");
const frontier_items = @import("../display/items/items.zig");
const frontier_structured = @import("structured.zig");

// stringToSub lives in the radio-button catalog owner. Reached by its C-ABI symbol,
// as decode.c reaches it through the header: importing that owner would close an
// @import cycle across shell/display.
extern fn stringToSub(showText: [*c]const u8) [*c]u8;
const frontier_next_step = @import("next_step.zig");
const realContext_t = abi.RealContext;
const font_t = abi.Font;

const item_t = abi.Item;
const labelList_t = abi.LabelList;
const programList_t = abi.ProgramList;

// ---------------------------------------------------------------------------
// Constants / enum values (verified against defines.h / items.h / display.h)
// ---------------------------------------------------------------------------
const REGISTER_X_IN_KS_CODE: u8 = 100;
const REGISTER_K_IN_KS_CODE: u8 = 111;
const FIRST_LOCAL_REGISTER_IN_KS_CODE: u8 = 112;
const LAST_LOCAL_REGISTER_IN_KS_CODE: u8 = 210;
const REGISTER_M_IN_KS_CODE: u8 = 211;
const REGISTER_W_IN_KS_CODE: u8 = 224;

const LAST_UC_LOCAL_LABEL: u8 = 111;
const FIRST_LC_LOCAL_LABEL: u8 = 112;
const LAST_LOCAL_LABEL: u8 = 123;

const FLAG_X: u8 = 100;
const FLAG_K: u8 = 111;
const FIRST_LOCAL_FLAG: u8 = 112;
const SCREEN_WIDTH: i16 = 400; // defines.h
const LAST_LOCAL_FLAG: u8 = 143;
const FLAG_M: u8 = 211;
const FLAG_W: u8 = 224;

const CNST_BEYOND_250: u8 = 250;
const SYSTEM_FLAG_NUMBER: u8 = 250;
const VALUE_0: u8 = 251;
const VALUE_1: u8 = 252;
const STRING_LABEL_VARIABLE: u8 = 253;
const LOCAL_LABEL_VARIABLE: u8 = 249;
const INDIRECT_REGISTER: u8 = 254;
const INDIRECT_VARIABLE: u8 = 255;

const PARAM_DECLARE_LABEL: u16 = 1;
const PARAM_LABEL: u16 = 2;
const PARAM_REGISTER: u16 = 3;
const PARAM_FLAG: u16 = 4;
const PARAM_NUMBER_8: u16 = 5;
const PARAM_NUMBER_16: u16 = 6;
const PARAM_COMPARE: u16 = 7;
const PARAM_KEYG_KEYX: u16 = 8;
const PARAM_SKIP_BACK: u16 = 9;
const PARAM_NUMBER_8_16: u16 = 10;
const PARAM_SHUFFLE: u16 = 11;
const PARAM_MENU: u16 = 12;

const PTP_STATUS: u16 = 0x1e00;
const PTP_NONE: u16 = 0 << 9;
const PTP_LITERAL: u16 = 13 << 9;
const PTP_REM: u16 = 14 << 9;
const PTP_DISABLED: u16 = 15 << 9;

const BINARY_SHORT_INTEGER: u8 = 1;
const BINARY_REAL34: u8 = 3;
const BINARY_COMPLEX34: u8 = 4;
const STRING_SHORT_INTEGER: u8 = 7;
const STRING_LONG_INTEGER: u8 = 8;
const STRING_REAL34: u8 = 9;
const STRING_COMPLEX34: u8 = 10;
const STRING_TIME: u8 = 11;
const STRING_DATE: u8 = 12;
const STRING_ANGLE_RADIAN: u8 = 18;
const STRING_UNIT_REAL34: u8 = 23;
const STRING_ANGLE_GRAD: u8 = 19;
const STRING_ANGLE_DEGREE: u8 = 20;
const STRING_ANGLE_DMS: u8 = 21;
const STRING_ANGLE_MULTPI: u8 = 22;

const ITM_REG_X: u16 = 527;
const ITM_REG_M: u16 = 2336;
const SFL_TDM24: u16 = 463;
const SFL_MONIT: u16 = 2251;
const ITM_PNORM: u16 = 2704;
const units = abi.units;
const ITM_UNITOP: u16 = units.ITM_UNITOP;
const ITM_UNITPFX: u16 = units.ITM_UNITPFX;
const ITM_INFINITY: u16 = 924; // pNorm_inf_RNORM
const ITM_INTEGRAL: u16 = 1700;
const ITM_INTEGRAL_YX: u16 = 1690;
const ITM_op_j: u16 = 1830;
const ITM_op_j_pol: u16 = 1795;
const FIRST_CONSTANT: u16 = 128; // CST_01
const LAST_CONSTANT: u16 = 212; // CST_84

const TAM_MAX_MASK: u16 = 0x3fff;

const MODE_RTF: u16 = 1;
const MODE_NRM: u16 = 2;
const MODE_ALIAS: u16 = 3;

const TEMP_REGISTER_1: calcRegister_t = 135;
const dtDate: u32 = 4;
const dtShortInteger: u32 = 8;
const amNone: angularMode_t = 5;
const amNoneU: u32 = @bitCast(@as(c_int, amNone));

const SHORT_INTEGER_SIZE_IN_BLOCKS: u16 = 2;
const REAL34_SIZE_IN_BYTES: u32 = 16;
const TMP_STR_LENGTH: usize = 2560;

const CM_PEM: u8 = 3;

const FLAG_POLAR: c_int = 0x8006;
const FLAG_CPXj: c_int = 0x8005;
const FLAG_MULTx: c_int = 0x801b;
const FLAG_CPXMULT: c_int = 0x8044;

const noBaseOverride: u8 = 0;
const NOIRFRAC: c_int = 0; // irfracOption_t

const multiply_param: u16 = 0; // typeDefinitions.h: multiply = 0
const divide_param: u16 = 0x8000; // typeDefinitions.h: divide = 0x8000

const LAST_ITEM: u32 = 3616;

// STD_* glyph strings (fonts.h).
const STD_RIGHT_ARROW = "\xa1\x92";
const STD_LEFT_SINGLE_QUOTE = "\xa0\x18";
const STD_RIGHT_SINGLE_QUOTE = "\xa0\x19";
const STD_SPACE_PUNCTUATION = "\xa0\x08";
const STD_SUB_10 = "\xa4\x7d";
const STD_SUP_MINUS = "\xa1\x6b";
const STD_DEGREE = "\x80\xb0";
const STD_SUP_r = "\xa4\x93";
const STD_SUP_g = "\xa4\x88";
const STD_SUP_pir = "\xac\x66";
const STD_INFINITY = "\xa2\x1e";
const STD_CROSS = "\x80\xd7";
const STD_DOT = "\x80\xb7";
const STD_op_i = "\xa1\x48";
const STD_op_j = "\xa1\x49";

// ---------------------------------------------------------------------------
// TO_QSPI data tables (exported: print.c uses shuffleReg, manage.c uses
// baseChars/angleChars).
// ---------------------------------------------------------------------------
pub export const shuffleReg linksection(code_data_section) = [4]u8{ 'x', 'y', 'z', 't' };
// STD_SUP_0 .. STD_SUP_9 ("\xa1\x60" .. "\xa1\x69").
pub export const supDigit linksection(code_data_section) = [24]u8{
    0xa1, 0x60, 0xa1, 0x61, 0xa1, 0x62, 0xa1, 0x63, 0xa1, 0x64,
    0xa1, 0x65, 0xa1, 0x66, 0xa1, 0x67, 0xa1, 0x68, 0xa1, 0x69,
    0,    0,    0,    0,
};
// "??" then STD_BASE_1 .. STD_BASE_16 ("\xa4\x60" .. "\xa4\x6f").
pub export const baseChars linksection(code_data_section) = [36]u8{
    '?',  '?',
    0xa4, 0x60,
    0xa4, 0x61,
    0xa4, 0x62,
    0xa4, 0x63,
    0xa4, 0x64,
    0xa4, 0x65,
    0xa4, 0x66,
    0xa4, 0x67,
    0xa4, 0x68,
    0xa4, 0x69,
    0xa4, 0x6a,
    0xa4, 0x6b,
    0xa4, 0x6c,
    0xa4, 0x6d,
    0xa4, 0x6e,
    0xa4, 0x6f,
    0,    0,
};
// STD_SUP_r STD_SUP_g STD_DEGREE "??" STD_SUP_pir.
pub export const angleChars linksection(code_data_section) = [12]u8{
    0xa4, 0x93, 0xa4, 0x88, 0x80, 0xb0, '?', '?', 0xac, 0x66, 0, 0,
};

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var tmpString: [*c]u8;
extern var tmpStringLabelOrVariableName: [*c]u8;
extern var aimBuffer: [*c]u8;
extern var currentStep: [*c]u8;
extern var firstFreeProgramByte: [*c]u8;
extern var calcMode: u8;
extern var decodedIntegerBase: u32;
extern var currentAngularMode: angularMode_t;
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingRight: u8;
extern const indexOfItems: [LAST_ITEM + 1]item_t;
extern const registerFlagLetters: [27]u8;
extern var ctxtReal34: realContext_t;
extern const standardFont: font_t;

// ---------------------------------------------------------------------------
// Function externs
// ---------------------------------------------------------------------------

extern fn strlen(s: [*c]const u8) usize;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;
// The unit engine; reached only under option_unit_algebra.
extern fn numMasterUnits() u8;
extern fn numUnitPrefixes() u8;
extern fn unitSymbolOf(idx: u8) [*:0]const u8;
extern fn unitPrefixLabelOfSlot(slot: u8) [*:0]const u8;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn sprintf(buf: [*c]u8, fmt: [*:0]const u8, ...) c_int;
extern fn getSystemFlag(sf: c_int) bool;

extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;

extern fn decQuadFromString(r: *real34_t, s: [*c]const u8, ctx: *realContext_t) *real34_t;
extern fn abs(x: c_int) c_int;

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
fn stringByteLength(str: [*c]const u8) i32 {
    return @intCast(strlen(str));
}
fn stringCopy(dest: [*c]u8, source: [*c]const u8) [*c]u8 {
    // stpcpy semantics: copy incl. NUL, return pointer to dest's NUL.
    var d = dest;
    var s = source;
    while (s[0] != 0) {
        d[0] = s[0];
        d += 1;
        s += 1;
    }
    d[0] = 0;
    return d;
}
const reg34 = abi.registerReal34;
fn stringToReal34(source: [*c]const u8, destination: *real34_t) void {
    _ = decQuadFromString(destination, source, &ctxtReal34);
}
fn toBytes(n: u16) u32 {
    return @as(u32, n) << 2;
}
fn productSign() [*c]const u8 {
    return if (getSystemFlag(FLAG_MULTx)) STD_CROSS else STD_DOT;
}
fn complexUnit() [*c]const u8 {
    return if (getSystemFlag(FLAG_CPXj)) STD_op_j else STD_op_i;
}

// The gap-character macros from defines.h, which display.c defines.
const gapChar1Left = frontier_display.getGapChar1Left;
const gapChar1Right = frontier_display.getGapChar1Right;
const radix34MarkChar = frontier_display.getRadix34MarkChar;
fn groupWidthLeft() u8 {
    return grpGroupingLeft;
}
fn groupWidthRight() u8 {
    return grpGroupingRight;
}
fn groupLeftDisabled() bool {
    return grpGroupingLeft == 0 or gapItemLeft == 0;
}
fn groupRightDisabled() bool {
    return grpGroupingRight == 0 or gapItemRight == 0;
}

// ===========================================================================
// Static helpers
// ===========================================================================
// decode.c declares this in decode.h and the step decoders in lblGtoXeq.c,
// clcvar.c, programmableMenu.c and addons.c all call THIS one. It is public for
// the same reason: one reader of a step's name means one clamp to maintain.
//
// The length byte is taken from the program step on trust. A corrupt step can
// claim a name longer than the bytes that remain in program memory, so
// boundProgramNameLength cuts it to firstFreeProgramByte before xcopy reads the
// name; without that a damaged imported program would read past the program
// region. A name starting at or past firstFreeProgramByte has no valid bytes at
// all and reads nothing.
pub fn getStringLabelOrVariableName(stringAddress: [*c]u8) void {
    const nameStart: [*c]u8 = stringAddress + 1;
    const stringLength = program_step_opcode.boundProgramNameLength(nameStart, stringAddress[0], firstFreeProgramByte);
    _ = frontier_char_string.xcopy(tmpStringLabelOrVariableName, nameStart, stringLength);
    tmpStringLabelOrVariableName[stringLength] = 0;
}

fn getIndirectRegister(paramAddress: [*c]u8, op: [*c]const u8) void {
    const opParam: u8 = paramAddress[0];
    if (opParam < REGISTER_X_IN_KS_CODE) { // Global register from 00 to 99
        abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_RIGHT_ARROW ++ "{d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
    } else if (opParam <= REGISTER_K_IN_KS_CODE) { // Lettered register from X to K
        abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_RIGHT_ARROW ++ "{s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_X + opParam - REGISTER_X_IN_KS_CODE].itemSoftmenuName)) });
    } else if (opParam <= LAST_LOCAL_REGISTER_IN_KS_CODE) { // Local register from .00 to .98
        abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_RIGHT_ARROW ++ ".{d:0>2}", .{ std.mem.span(op), @as(u32, @intCast(@as(c_int, opParam) - FIRST_LOCAL_REGISTER_IN_KS_CODE)) });
    } else if (opParam <= REGISTER_W_IN_KS_CODE) { // Lettered register from M to S and E to W
        abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_RIGHT_ARROW ++ "{s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_M + opParam - REGISTER_M_IN_KS_CODE].itemSoftmenuName)) });
    } else {
        abi.fmtBufZ(tmpString[0..2560], "\nIn function getIndirectRegister: {s} " ++ STD_RIGHT_ARROW ++ " {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
    }
}

fn getIndirectVariable(stringAddress: [*c]u8, op: [*c]const u8) void {
    var str: [*c]u8 = tmpString;
    getStringLabelOrVariableName(stringAddress);
    str = stringCopy(str, op);
    str = stringCopy(str, " " ++ STD_RIGHT_ARROW ++ STD_LEFT_SINGLE_QUOTE);
    str = stringCopy(str, tmpStringLabelOrVariableName);
    str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
}

fn decodeOp(paramAddress_arg: [*c]u8, opCode: u16, op: [*c]const u8, paramMode: u16, tamMax: u16) void {
    var paramAddress = paramAddress_arg;
    const opParam: u8 = paramAddress[0];
    paramAddress += 1;

    switch (paramMode) {
        PARAM_DECLARE_LABEL => {
            if (opParam <= 99) { // Local label from 00 to 99
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam <= LAST_UC_LOCAL_LABEL) { // Local label from A to L
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), @as(u8, @intCast(@as(c_int, 'A') + (@as(c_int, opParam) - 100))) });
            } else if (opParam <= LAST_LOCAL_LABEL) { // Local label from a to l
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), @as(u8, @intCast(@as(c_int, 'a') + (@as(c_int, opParam) - FIRST_LC_LOCAL_LABEL))) });
            } else if ((opParam == STRING_LABEL_VARIABLE) or (opParam == LOCAL_LABEL_VARIABLE)) {
                var str: [*c]u8 = tmpString;
                getStringLabelOrVariableName(paramAddress);
                str = stringCopy(str, op);
                str = stringCopy(str, if (opParam == LOCAL_LABEL_VARIABLE) @as([*c]const u8, " :") else " " ++ STD_LEFT_SINGLE_QUOTE);
                str = stringCopy(str, tmpStringLabelOrVariableName);
                str = stringCopy(str, if (opParam == LOCAL_LABEL_VARIABLE) @as([*c]const u8, ":") else STD_RIGHT_SINGLE_QUOTE);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp case PARAM_DECLARE_LABEL: opParam {d} is not a valid label!\n", .{@as(u32, opParam)});
            }
        },

        PARAM_LABEL => {
            if (opParam <= 99) { // Local label from 00 to 99
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam <= LAST_UC_LOCAL_LABEL) { // Local label from A to L
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), @as(u8, @intCast(@as(c_int, 'A') + (@as(c_int, opParam) - 100))) });
            } else if (opParam <= LAST_LOCAL_LABEL) { // Local label from a to l
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), @as(u8, @intCast(@as(c_int, 'a') + (@as(c_int, opParam) - FIRST_LC_LOCAL_LABEL))) });
            } else if ((opParam == STRING_LABEL_VARIABLE) or (opParam == LOCAL_LABEL_VARIABLE)) {
                var str: [*c]u8 = tmpString;
                getStringLabelOrVariableName(paramAddress);
                str = stringCopy(str, op);
                str = stringCopy(str, if (opParam == LOCAL_LABEL_VARIABLE) @as([*c]const u8, " :") else " " ++ STD_LEFT_SINGLE_QUOTE);
                str = stringCopy(str, tmpStringLabelOrVariableName);
                str = stringCopy(str, if (opParam == LOCAL_LABEL_VARIABLE) @as([*c]const u8, ":") else STD_RIGHT_SINGLE_QUOTE);
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_LABEL, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_REGISTER => {
            if (opParam < REGISTER_X_IN_KS_CODE) { // Global register from 00 to 99
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam <= REGISTER_K_IN_KS_CODE) { // Lettered register from X to K
                abi.fmtBufZ(tmpString[0..2560], "{s} {s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_X + opParam - REGISTER_X_IN_KS_CODE].itemSoftmenuName)) });
            } else if (opParam <= LAST_LOCAL_REGISTER_IN_KS_CODE) { // Local register from .00 to .98
                abi.fmtBufZ(tmpString[0..2560], "{s} .{d:0>2}", .{ std.mem.span(op), @as(u32, @intCast(@as(c_int, opParam) - FIRST_LOCAL_REGISTER_IN_KS_CODE)) });
            } else if (opParam <= REGISTER_W_IN_KS_CODE) { // Lettered register from M to S and E to W
                abi.fmtBufZ(tmpString[0..2560], "{s} {s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_M + opParam - REGISTER_M_IN_KS_CODE].itemSoftmenuName)) });
            } else if (opParam == STRING_LABEL_VARIABLE) {
                var str: [*c]u8 = tmpString;
                getStringLabelOrVariableName(paramAddress);
                str = stringCopy(str, op);
                str = stringCopy(str, " " ++ STD_LEFT_SINGLE_QUOTE);
                str = stringCopy(str, tmpStringLabelOrVariableName);
                str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_REGISTER, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_FLAG => {
            if (opParam < FLAG_X) { // Global flag from 00 to 99
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (FLAG_X <= opParam and opParam <= FLAG_K) { // Lettered flag from X to K
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), registerFlagLetters[opParam - FLAG_X] });
            } else if (opParam <= LAST_LOCAL_FLAG) { // Local flag from .00 to .31
                abi.fmtBufZ(tmpString[0..2560], "{s} .{d:0>2}", .{ std.mem.span(op), @as(u32, @intCast(@as(c_int, opParam) - FIRST_LOCAL_FLAG)) });
            } else if (opParam < FLAG_M) { // Local flag from .32 to .98 are illegal
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_FLAG, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam <= FLAG_W) { // Lettered flag from M to S and E to W
                abi.fmtBufZ(tmpString[0..2560], "{s} {c}", .{ std.mem.span(op), registerFlagLetters[opParam - FLAG_M + (FLAG_K - FLAG_X + 1)] });
            } else if (opParam < SYSTEM_FLAG_NUMBER) { // illegal operands
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_FLAG, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam == SYSTEM_FLAG_NUMBER) {
                if (paramAddress[0] < 64) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[@as(u16, paramAddress[0]) + SFL_TDM24].itemSoftmenuName)) });
                } else {
                    abi.fmtBufZ(tmpString[0..2560], "{s} " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[@as(u16, paramAddress[0]) + SFL_MONIT - 64].itemSoftmenuName)) });
                }
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_FLAG, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_NUMBER_8 => {
            if (opParam <= tamMax) { // Value from 0 to 99
                if (tamMax <= 9) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d}", .{ std.mem.span(op), @as(u32, opParam) });
                } else if (tamMax <= 99) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
                } else if (tamMax <= 999) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>3}", .{ std.mem.span(op), @as(u32, opParam) });
                } else {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>4}", .{ std.mem.span(op), @as(u32, opParam) });
                }
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_NUMBER, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_NUMBER_8_16 => {
            if (opParam <= 249) { // Value from 0 to 249
                if (tamMax <= 9) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d}", .{ std.mem.span(op), @as(u32, opParam) });
                } else if (tamMax <= 99) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
                } else if (tamMax <= 999) {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>3}", .{ std.mem.span(op), @as(u32, opParam) });
                } else {
                    abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>4}", .{ std.mem.span(op), @as(u32, opParam) });
                }
            } else if (opParam == CNST_BEYOND_250) { // Value from 250 to 499
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>3}", .{ std.mem.span(op), 250 + @as(u32, paramAddress[0]) });
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_NUMBER, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_NUMBER_16 => {
            var func: u16 = (@as(u16, (paramAddress - 3)[0]) << 8) +% @as(u16, (paramAddress - 2)[0]);
            func &= 0x7fff;
            if (frontier_items.isFunctionOldParam16(func) != 0) { // original Param16 functions without indirection support (little endian parameter)
                abi.fmtBufZ(tmpString[0..2560], "{s} {d}", .{ std.mem.span(op), @as(u32, opParam) + 256 * @as(u32, paramAddress[0]) });
            } else { // new Param16 functions with indirection support (big endian parameter)
                if (opParam == INDIRECT_REGISTER) {
                    getIndirectRegister(paramAddress, op);
                } else if (opParam == INDIRECT_VARIABLE) {
                    getIndirectVariable(paramAddress, op);
                } else {
                    if (opCode == ITM_PNORM and (@as(u32, opParam) * 256) + paramAddress[0] == ITM_INFINITY) {
                        abi.fmtBufZ(tmpString[0..2560], "{s} {s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, STD_INFINITY)) });
                    } else if (option_unit_algebra and opCode == ITM_UNITOP and opParam <= units.UNIT_OP_DIVIDE and paramAddress[0] < numMasterUnits()) {
                        // the high byte is the operation, the low the unit
                        const opMark: [*:0]const u8 = switch (opParam) {
                            units.UNIT_OP_CONVERT => STD_RIGHT_ARROW,
                            units.UNIT_OP_DIVIDE => "/",
                            else => STD_CROSS,
                        };
                        abi.fmtBufZ(tmpString[0..2560], "{s} {s}{s}", .{ std.mem.span(op), opMark, unitSymbolOf(paramAddress[0]) });
                    } else if (option_unit_algebra and opCode == ITM_UNITPFX and opParam <= units.UNIT_PFX_CONVERT and paramAddress[0] <= numUnitPrefixes()) {
                        const opMark: [*:0]const u8 = if (opParam == units.UNIT_PFX_CONVERT) STD_RIGHT_ARROW else STD_CROSS;
                        abi.fmtBufZ(tmpString[0..2560], "{s} {s}{s}", .{ std.mem.span(op), opMark, unitPrefixLabelOfSlot(paramAddress[0]) });
                    } else {
                        abi.fmtBufZ(tmpString[0..2560], "{s} {d}", .{ std.mem.span(op), (@as(u32, opParam) * 256) + @as(u32, paramAddress[0]) });
                    }
                }
            }
        },

        PARAM_COMPARE => {
            if (opParam < REGISTER_X_IN_KS_CODE) { // Global register from 00 to 99
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>2}", .{ std.mem.span(op), @as(u32, opParam) });
            } else if (opParam <= REGISTER_K_IN_KS_CODE) { // Lettered register from X to K
                abi.fmtBufZ(tmpString[0..2560], "{s} {s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_X + opParam - REGISTER_X_IN_KS_CODE].itemSoftmenuName)) });
            } else if (opParam <= LAST_LOCAL_REGISTER_IN_KS_CODE) { // Local register from .00 to .98
                abi.fmtBufZ(tmpString[0..2560], "{s} .{d:0>2}", .{ std.mem.span(op), @as(u32, @intCast(@as(c_int, opParam) - FIRST_LOCAL_REGISTER_IN_KS_CODE)) });
            } else if (opParam <= REGISTER_W_IN_KS_CODE) { // Lettered register from M to S and E to W
                abi.fmtBufZ(tmpString[0..2560], "{s} {s}", .{ std.mem.span(op), std.mem.span(@as([*c]const u8, &indexOfItems[ITM_REG_M + opParam - REGISTER_M_IN_KS_CODE].itemSoftmenuName)) });
            } else if (opParam == STRING_LABEL_VARIABLE) {
                var str: [*c]u8 = tmpString;
                getStringLabelOrVariableName(paramAddress);
                str = stringCopy(str, op);
                str = stringCopy(str, " " ++ STD_LEFT_SINGLE_QUOTE);
                str = stringCopy(str, tmpStringLabelOrVariableName);
                str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
            } else if (opParam == VALUE_0) {
                abi.fmtBufZ(tmpString[0..2560], "{s} 0.", .{std.mem.span(op)});
            } else if (opParam == VALUE_1) {
                abi.fmtBufZ(tmpString[0..2560], "{s} 1.", .{std.mem.span(op)});
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_COMPARE, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_KEYG_KEYX => {
            const secondParam: [*c]u8 = frontier_next_step.findKey2ndParam(paramAddress - 3);
            if (secondParam != null) {
                decodeOp(secondParam + 1, secondParam[0], &indexOfItems[secondParam[0]].itemCatalogName, PARAM_LABEL, indexOfItems[secondParam[0]].tamMinMax & TAM_MAX_MASK);
                _ = frontier_char_string.xcopy(tmpString + TMP_STR_LENGTH / 2, tmpString, @intCast(stringByteLength(tmpString) + 1));
                decodeOp(paramAddress - 1, secondParam[0], op, PARAM_NUMBER_8, 21);
                tmpString[@intCast(stringByteLength(tmpString) + 1)] = 0;
                tmpString[@intCast(stringByteLength(tmpString))] = ' ';
                _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(stringByteLength(tmpString))), tmpString + TMP_STR_LENGTH / 2, @intCast(stringByteLength(tmpString + TMP_STR_LENGTH / 2) + 1));
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_KEYG_KEYX, {s} has no valid second key parameter!", .{std.mem.span(op)});
            }
        },

        PARAM_SKIP_BACK => {
            if (frontier_structured.structOpHasNumber(opCode) != 0) { // a STRUCT number reads as subscript digits joined to the name, IF1, and not numbered reads as IF0
                var digits: [4]u8 = undefined;

                abi.fmtBufZ(digits[0..4], "{d}", .{@as(u32, opParam)});
                _ = stringCopy(tmpString, op);
                _ = stringCopy(tmpString + @as(usize, @intCast(stringByteLength(op))), stringToSub(&digits));
            } else {
                abi.fmtBufZ(tmpString[0..2560], "{s} {d:0>3}", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        PARAM_SHUFFLE => {
            abi.fmtBufZ(tmpString[0..2560], "{s} {c}{c}{c}{c}", .{ std.mem.span(op), shuffleReg[opParam & 0x03], shuffleReg[(opParam & 0x0c) >> 2], shuffleReg[(opParam & 0x30) >> 4], shuffleReg[(opParam & 0xc0) >> 6] });
        },

        PARAM_MENU => {
            if (opParam == STRING_LABEL_VARIABLE) {
                var str: [*c]u8 = tmpString;
                getStringLabelOrVariableName(paramAddress);
                str = stringCopy(str, op);
                str = stringCopy(str, " " ++ STD_LEFT_SINGLE_QUOTE);
                str = stringCopy(str, tmpStringLabelOrVariableName);
                str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
            } else if (opParam == INDIRECT_REGISTER) {
                getIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                getIndirectVariable(paramAddress, op);
            } else {
                abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: case PARAM_MENU, {s}  {d} is not a valid parameter!", .{ std.mem.span(op), @as(u32, opParam) });
            }
        },

        else => {
            abi.fmtBufZ(tmpString[0..2560], "\nIn function decodeOp: paramMode {d} is not valid!\n", .{@as(u32, paramMode)});
        },
    }
}

// ===========================================================================
// _decodeNumeral (static)
// ===========================================================================
fn _decodeNumeral(startPtr: [*c]u8, srcStartPtr: [*c]const u8, isLongInt: bool, updatedTgtPtr: ?*[*c]u8, updatedSrcPtr: ?*[*c]const u8) void {
    // Resolve the display formatting from the grouping/gap globals, then hand the
    // pure byte-shuffling transform off to numeral_decode (std-only, tested).
    const fmt = numeral_decode.Format{
        .radix_mark = radix34MarkChar(),
        .group_left_disabled = groupLeftDisabled(),
        .group_right_disabled = groupRightDisabled(),
        .group_width_left = groupWidthLeft(),
        .group_width_right = groupWidthRight(),
        .gap_left = gapChar1Left(),
        .gap_right = gapChar1Right(),
        .product_sign = productSign(),
        .sub_10 = STD_SUB_10,
        .sup_minus = STD_SUP_MINUS,
        .sup_digit = &supDigit,
    };
    const w = numeral_decode.decodeNumeral(startPtr, srcStartPtr, isLongInt, fmt);
    if (updatedTgtPtr) |p| {
        p.* = w.tgt;
    }
    if (updatedSrcPtr) |p| {
        p.* = w.src;
    }
}

// ===========================================================================
// decodeLiteral (static)
// ===========================================================================
fn decodeLiteral(literalAddress_arg: [*c]u8) void {
    var literalAddress = literalAddress_arg;
    decodedIntegerBase = 0;
    const kind: u8 = literalAddress[0];
    literalAddress += 1;
    switch (kind) {
        BINARY_SHORT_INTEGER => {
            const base: u8 = literalAddress[0];
            literalAddress += 1;

            _ = reallocateRegister(TEMP_REGISTER_1, dtShortInteger, 0, if (abi.config_bounds.isShortIntegerBase(base)) base else 10);
            _ = frontier_char_string.xcopy(getRegisterDataPointer(TEMP_REGISTER_1), literalAddress, toBytes(SHORT_INTEGER_SIZE_IN_BLOCKS));
            frontier_display.shortIntegerToDisplayString(TEMP_REGISTER_1, tmpString, @intFromBool(false), noBaseOverride, SCREEN_WIDTH);
            if (!abi.config_bounds.isShortIntegerBase(base)) { // the digits are in base 10, and the ?? of a text literal without a base replaces the base 10 glyph
                _ = frontier_char_string.xcopy(tmpString + @as(usize, @intCast(stringByteLength(tmpString))) - 2, &baseChars, 2);
            }
        },

        BINARY_REAL34 => {
            var realLiteral: real34_t = undefined;
            _ = frontier_char_string.xcopy(&realLiteral, literalAddress, REAL34_SIZE_IN_BYTES);
            frontier_display.real34ToDisplayString(&realLiteral, amNoneU, tmpString, &standardFont, 9999, 34, @intFromBool(false), @intFromBool(false), NOIRFRAC);
        },

        BINARY_COMPLEX34 => {
            var complexLiteral: complex34_t = undefined;
            _ = frontier_char_string.xcopy(&complexLiteral.real, literalAddress, REAL34_SIZE_IN_BYTES);
            _ = frontier_char_string.xcopy(&complexLiteral.imag, literalAddress + REAL34_SIZE_IN_BYTES, REAL34_SIZE_IN_BYTES);
            frontier_display.complex34ToDisplayString(&complexLiteral, tmpString, &standardFont, 9999, 34, @intFromBool(false), @intFromBool(false), NOIRFRAC, @intCast(@as(u32, @bitCast(currentAngularMode))), @intFromBool(getSystemFlag(FLAG_POLAR)), abi.register_tag.EXP_STEP_OFF);
        },

        STRING_SHORT_INTEGER => {
            var digit: i32 = 0;
            var gap: u8 = groupWidthLeft();
            var dispStringPtr: [*c]u8 = tmpString;
            var sourceStringPtr: [*c]u8 = tmpStringLabelOrVariableName;
            var base: u8 = literalAddress[0];
            if (!abi.config_bounds.isShortIntegerBase(base)) { // baseChars[] only spans 0..16, and 0 is no base for the entry that edits the literal
                base = 0;
            }
            decodedIntegerBase = base;
            getStringLabelOrVariableName(literalAddress + 1);

            if (!groupLeftDisabled()) {
                if (base == 2) {
                    gap = 4;
                } else if (base == 4 or base == 8 or base == 16) {
                    gap = 2;
                }
            }

            if (sourceStringPtr[0] == '-') {
                sourceStringPtr += 1;
            }
            digit = 0;
            while ((sourceStringPtr[0] >= '0' and sourceStringPtr[0] <= '9') or (sourceStringPtr[0] >= 'A' and sourceStringPtr[0] <= 'F')) {
                digit += 1;
                sourceStringPtr += 1;
            }
            sourceStringPtr = tmpStringLabelOrVariableName;

            if (sourceStringPtr[0] == '-') {
                dispStringPtr[0] = sourceStringPtr[0];
                dispStringPtr += 1;
                sourceStringPtr += 1;
            }
            while ((sourceStringPtr[0] >= '0' and sourceStringPtr[0] <= '9') or (sourceStringPtr[0] >= 'A' and sourceStringPtr[0] <= 'F')) {
                dispStringPtr[0] = sourceStringPtr[0];
                dispStringPtr += 1;
                sourceStringPtr += 1;
                if (gap > 0 and digit > 1 and @rem(digit, @as(i32, gap)) == 1) {
                    dispStringPtr[0] = STD_SPACE_PUNCTUATION[0];
                    dispStringPtr += 1;
                    dispStringPtr[0] = STD_SPACE_PUNCTUATION[1];
                    dispStringPtr += 1;
                }
                digit -= 1;
            }
            dispStringPtr[0] = baseChars[@as(usize, base) * 2];
            dispStringPtr += 1;
            dispStringPtr[0] = baseChars[@as(usize, base) * 2 + 1];
            dispStringPtr += 1;
            dispStringPtr[0] = 0;
        },

        STRING_LONG_INTEGER => {
            getStringLabelOrVariableName(literalAddress);
            _decodeNumeral(tmpString, tmpStringLabelOrVariableName, true, null, null);
        },

        STRING_REAL34 => {
            getStringLabelOrVariableName(literalAddress);
            _decodeNumeral(tmpString, tmpStringLabelOrVariableName, false, null, null);
        },

        STRING_UNIT_REAL34 => { // the number, then the unit part as typed behind its underscore; listed on every build
            getStringLabelOrVariableName(literalAddress);
            const underscore = strchr(tmpStringLabelOrVariableName, '_');
            if (underscore != null) {
                underscore[0] = 0;
            }
            _decodeNumeral(tmpString, tmpStringLabelOrVariableName, false, null, null);
            if (underscore != null) {
                underscore[0] = '_';
                _ = strcat(tmpString, underscore);
            }
        },

        STRING_ANGLE_RADIAN, STRING_ANGLE_GRAD, STRING_ANGLE_DEGREE, STRING_ANGLE_MULTPI => {
            getStringLabelOrVariableName(literalAddress);
            _decodeNumeral(tmpString, tmpStringLabelOrVariableName, false, null, null);
            switch ((literalAddress - 1)[0]) {
                STRING_ANGLE_RADIAN => _ = strcat(tmpString, STD_SUP_r),
                STRING_ANGLE_GRAD => _ = strcat(tmpString, STD_SUP_g),
                STRING_ANGLE_DEGREE => _ = strcat(tmpString, STD_DEGREE),
                STRING_ANGLE_MULTPI => _ = strcat(tmpString, STD_SUP_pir),
                else => {},
            }
        },

        STRING_COMPLEX34 => {
            var dispStringPtr: [*c]u8 = tmpString;
            var sourceStringPtr: [*c]const u8 = tmpStringLabelOrVariableName;
            getStringLabelOrVariableName(literalAddress);
            _decodeNumeral(dispStringPtr, sourceStringPtr, false, &dispStringPtr, &sourceStringPtr);
            if (!getSystemFlag(FLAG_CPXMULT) and aimBuffer[0] == 0 and tmpString[0] == '0' and tmpString[1] == '.' and tmpString[2] == 0) {
                // remove "0." (not "0.0", "0.00" etc.)
                tmpString[0] = 0;
                dispStringPtr = tmpString;
            }
            if (sourceStringPtr[0] == 'i' or sourceStringPtr[0] == 'j') { // unlikely
                if (getSystemFlag(FLAG_CPXMULT) or aimBuffer[0] != 0 or tmpString[0] != 0) {
                    dispStringPtr[0] = '+';
                    dispStringPtr += 1;
                }
                if (getSystemFlag(FLAG_CPXMULT) or aimBuffer[0] != 0) {
                    const cu = complexUnit();
                    dispStringPtr[0] = cu[0];
                    dispStringPtr += 1;
                    dispStringPtr[0] = cu[1];
                    dispStringPtr += 1;
                }
                sourceStringPtr += 1;
            } else if (sourceStringPtr[0] == '+' or sourceStringPtr[0] == '-') {
                dispStringPtr[0] = sourceStringPtr[0];
                dispStringPtr += 1;
                sourceStringPtr += 1;
                if (!getSystemFlag(FLAG_CPXMULT) and aimBuffer[0] == 0 and (@intFromPtr(dispStringPtr) - @intFromPtr(tmpString)) == 1 and (sourceStringPtr - 1)[0] == '+') {
                    dispStringPtr -= 1;
                }
                if (getSystemFlag(FLAG_CPXMULT) or aimBuffer[0] != 0) {
                    const cu = complexUnit();
                    dispStringPtr[0] = cu[0];
                    dispStringPtr += 1;
                    dispStringPtr[0] = cu[1];
                    dispStringPtr += 1;
                }
                sourceStringPtr += 1;
            }
            if (getSystemFlag(FLAG_CPXMULT) or aimBuffer[0] != 0) {
                const ps = productSign();
                dispStringPtr[0] = ps[0];
                dispStringPtr += 1;
                dispStringPtr[0] = ps[1];
                dispStringPtr += 1;
            }
            _decodeNumeral(dispStringPtr, sourceStringPtr, calcMode == CM_PEM and aimBuffer[0] != 0 and (currentStep + 2 == literalAddress), &dispStringPtr, null);
            if (!getSystemFlag(FLAG_CPXMULT) and aimBuffer[0] == 0) {
                const cu = complexUnit();
                dispStringPtr[0] = cu[0];
                dispStringPtr += 1;
                dispStringPtr[0] = cu[1];
                dispStringPtr += 1;
                dispStringPtr[0] = 0;
            }
        },

        STRING_LABEL_VARIABLE => {
            var str: [*c]u8 = tmpString;
            getStringLabelOrVariableName(literalAddress);
            str = stringCopy(str, STD_LEFT_SINGLE_QUOTE);
            str = stringCopy(str, tmpStringLabelOrVariableName);
            str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
        },

        STRING_DATE => {
            getStringLabelOrVariableName(literalAddress);
            _ = reallocateRegister(TEMP_REGISTER_1, dtDate, 0, amNoneU);
            stringToReal34(tmpStringLabelOrVariableName, reg34(TEMP_REGISTER_1));
            frontier_date_time.julianDayToInternalDate(reg34(TEMP_REGISTER_1), reg34(TEMP_REGISTER_1));
            frontier_display.dateToDisplayString(TEMP_REGISTER_1, tmpString);
        },

        STRING_TIME => {
            var timeStringPtr: [*c]u8 = tmpString;
            var sourceStringPtr: [*c]u8 = tmpStringLabelOrVariableName;
            getStringLabelOrVariableName(literalAddress);
            while (sourceStringPtr[0] != '.' and sourceStringPtr[0] != 0) : (sourceStringPtr += 1) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
            }
            if (sourceStringPtr[0] == '.') {
                sourceStringPtr += 1;
            }
            timeStringPtr[0] = ':';
            timeStringPtr += 1;
            if (sourceStringPtr[0] != 0) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                timeStringPtr[0] = '0';
                timeStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                timeStringPtr[0] = '0';
                timeStringPtr += 1;
            }
            timeStringPtr[0] = ':';
            timeStringPtr += 1;
            if (sourceStringPtr[0] != 0) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                timeStringPtr[0] = '0';
                timeStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                timeStringPtr[0] = '0';
                timeStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                timeStringPtr[0] = '.';
                timeStringPtr += 1;
            }
            while (sourceStringPtr[0] != 0) : (sourceStringPtr += 1) {
                timeStringPtr[0] = sourceStringPtr[0];
                timeStringPtr += 1;
            }
            timeStringPtr[0] = 0;
            timeStringPtr += 1;
        },

        STRING_ANGLE_DMS => {
            var angleStringPtr: [*c]u8 = tmpString;
            var sourceStringPtr: [*c]u8 = tmpStringLabelOrVariableName;
            getStringLabelOrVariableName(literalAddress);
            while (sourceStringPtr[0] != '.' and sourceStringPtr[0] != 0) : (sourceStringPtr += 1) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
            }
            if (sourceStringPtr[0] == '.') {
                sourceStringPtr += 1;
            }
            angleStringPtr[0] = STD_DEGREE[0];
            angleStringPtr += 1;
            angleStringPtr[0] = STD_DEGREE[1];
            angleStringPtr += 1;
            if (sourceStringPtr[0] != 0) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                angleStringPtr[0] = '0';
                angleStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                angleStringPtr[0] = '0';
                angleStringPtr += 1;
            }
            angleStringPtr[0] = '\'';
            angleStringPtr += 1;
            if (sourceStringPtr[0] != 0) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                angleStringPtr[0] = '0';
                angleStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
                sourceStringPtr += 1;
            } else {
                angleStringPtr[0] = '0';
                angleStringPtr += 1;
            }
            if (sourceStringPtr[0] != 0) {
                angleStringPtr[0] = '.';
                angleStringPtr += 1;
            }
            while (sourceStringPtr[0] != 0) : (sourceStringPtr += 1) {
                angleStringPtr[0] = sourceStringPtr[0];
                angleStringPtr += 1;
            }
            angleStringPtr[0] = '"';
            angleStringPtr += 1;
            angleStringPtr[0] = 0;
            angleStringPtr += 1;
        },

        else => {
            // !DMCP_BUILD printf diagnostics dropped.
        },
    }
}

// ===========================================================================
// decodeRem (static)
// ===========================================================================
fn decodeRem(literalAddress_arg: [*c]u8, op: u16) void {
    var literalAddress = literalAddress_arg;
    const kind: u8 = literalAddress[0];
    literalAddress += 1;
    if (kind == STRING_LABEL_VARIABLE) {
        var str: [*c]u8 = tmpString;
        getStringLabelOrVariableName(literalAddress);
        str = stringCopy(str, &indexOfItems[op].itemCatalogName);
        str = stringCopy(str, " " ++ STD_LEFT_SINGLE_QUOTE);
        str = stringCopy(str, tmpStringLabelOrVariableName);
        str = stringCopy(str, STD_RIGHT_SINGLE_QUOTE);
    }
    // else: !DMCP_BUILD printf diagnostic dropped.
}

// ===========================================================================
// _decodeOneStep (static) and the public entry points
// ===========================================================================
fn _decodeOneStep(step_arg: [*c]u8, textVersion: u16) void {
    var step = step_arg;
    var op: u16 = step[0];
    step += 1;
    if (op & 0x80 != 0) {
        op &= 0x7f;
        op <<= 8;
        op |= step[0];
        step += 1;
    }

    if (op == 0x7fff) { // .END.
        _ = frontier_char_string.xcopy(tmpString, ".END.", 6);
    } else if (op >= LAST_ITEM) { // render the step rather than index past the item table
        _ = frontier_char_string.xcopy(tmpString, "???", 4);
    } else {
        var nameOp: [36]u8 = undefined;
        nameOp[0] = 0;
        switch (indexOfItems[op].status & PTP_STATUS) {
            PTP_NONE => {
                if (FIRST_CONSTANT <= op and op <= LAST_CONSTANT) {
                    abi.fmtBufZ(&nameOp, "{d: >2}", .{@as(u32, @intCast(@as(c_int, op) - FIRST_CONSTANT + 1))});
                    _ = strcat(&nameOp, " ");
                    _ = strcat(&nameOp, &indexOfItems[op].itemCatalogName);
                    _ = strcat(&nameOp, " ");
                    _ = strcat(&nameOp, &indexOfItems[op].itemSoftmenuName);
                }
                if (op == ITM_op_j) {
                    abi.fmtBufZ(&nameOp, "op_{s}", .{std.mem.span(complexUnit())});
                } else if (op == ITM_op_j_pol) {
                    abi.fmtBufZ(&nameOp, "op_{s}" ++ "\xa2\x9a", .{std.mem.span(complexUnit())});
                }
                if (nameOp[0] == 0) {
                    if (textVersion == MODE_ALIAS) {
                        if (comptime ir_printing) frontier_print.nameAlias(op, &nameOp);
                    } else {
                        _ = strcpy(&nameOp, if (indexOfItems[op].itemCatalogName[0] != 0) @as([*c]const u8, &indexOfItems[op].itemCatalogName) else @as([*c]const u8, &indexOfItems[op].itemSoftmenuName));
                    }
                }
                if (frontier_conversion_units.isItemConversion(@intCast(op))) {
                    frontier_conversion_units.fullConvSoftMenuItemNameInclHPCONV(@intCast(op), &nameOp); //Display only the standard display partner, as a program cannot contain a custom conversion
                }
                abi.fmtBufZ(tmpString[0..2560], "{s}{s}", .{ std.mem.span(@as([*c]const u8, if (FIRST_CONSTANT <= op and op <= LAST_CONSTANT) "# " else "")), std.mem.span(@as([*c]const u8, &nameOp)) });
            },

            PTP_DISABLED => {
                const item = &indexOfItems[op];
                _ = strcpy(tmpString, if (item.itemCatalogName[0] != 0) &item.itemCatalogName else &item.itemSoftmenuName);
            },

            PTP_LITERAL => {
                decodeLiteral(step);
            },

            PTP_REM => {
                decodeRem(step, op);
            },

            else => {
                if (op == ITM_INTEGRAL) {
                    _ = strcpy(&nameOp, &indexOfItems[op].itemCatalogName);
                } else if (op == ITM_INTEGRAL_YX) {
                    _ = strcpy(&nameOp, &indexOfItems[op].itemCatalogName);
                } else {
                    if (nameOp[0] == 0) {
                        if (textVersion == MODE_ALIAS) {
                            if (comptime ir_printing) frontier_print.nameAlias(op, &nameOp);
                        } else {
                            _ = strcpy(&nameOp, &indexOfItems[op].itemCatalogName);
                        }
                    }
                }
                decodeOp(step, op, &nameOp, (indexOfItems[op].status & PTP_STATUS) >> 9, indexOfItems[op].tamMinMax & TAM_MAX_MASK);
            },
        }
    }
}

pub export fn decodeOneStep(step: [*c]u8) callconv(.c) void {
    _decodeOneStep(step, MODE_NRM);
}

pub export fn decodeOneStep_XPORT(step: [*c]u8) callconv(.c) void {
    _decodeOneStep(step, MODE_RTF);
}

pub export fn decodeOneStep_ALIAS(step: [*c]u8) callconv(.c) void {
    _decodeOneStep(step, MODE_ALIAS);
}

// ===========================================================================
// listPrograms / listLabelsAndPrograms
// ===========================================================================
// Two console dumps of program memory, declared in decode.h and compiled only
// off the firmware. Nothing in the tree calls them; the only reference is
// commented out in config.c. They exist so that reference can be re-enabled.
const ITM_LBL: u16 = 1;
const ITM_END: u16 = 1458;

extern var beginOfProgramMemory: [*c]u8;
extern var labelList: [*c]align(4) labelList_t;
extern var programList: [*c]align(4) programList_t;
extern var numberOfLabels: u16;
extern var numberOfPrograms: u16;
extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn fflush(f: ?*anyopaque) c_int;

fn listProgramsImpl() callconv(.c) void {
    var stepNumber: u16 = 0;
    var programNumber: u16 = 0;

    _ = printf("\nProgram listing");
    var step: [*c]u8 = beginOfProgramMemory;
    while (step != null) {
        if (step == programList[programNumber].instructionPointer) {
            programNumber += 1;
            if (programNumber != 1) {
                _ = printf("\n------------------------------------------------------------");
            }
            _ = printf("\nPgm Step   Bytes         OP");
        }

        const nextStep: [*c]u8 = frontier_next_step.findNextStep(step);
        if (nextStep != null) {
            const numberOfBytesInStep: u16 = @truncate(@intFromPtr(nextStep) -% @intFromPtr(step));
            const lastByteIndex: i32 = @as(i32, numberOfBytesInStep) - 1; // C promotes the uint16_t before the -1
            stepNumber +%= 1; // a uint16_t in C, which wraps past 65535 steps
            _ = printf("\n%02d  %4d  ", @as(c_int, programNumber), @as(c_int, stepNumber) - programList[programNumber - 1].step + 1);
            _ = fflush(null);

            var i: u16 = 0;
            while (i < numberOfBytesInStep) : (i += 1) {
                _ = printf(" %02x", @as(c_uint, step[i]));
                _ = fflush(null);
                if (i == 3 and numberOfBytesInStep > 4) {
                    decodeOneStep(step);
                    frontier_char_string.stringToUtf8(tmpString, tmpString + 2000);

                    if (!program_step_opcode.checkOpCodeOfStep(step, ITM_LBL) and !program_step_opcode.checkOpCodeOfStep(step, ITM_END)) { // Not LBL and not END
                        _ = printf("   ");
                        _ = fflush(null);
                    }

                    _ = printf("   %s", tmpString + 2000);
                    _ = fflush(null);
                }

                if (i % 4 == 3 and @as(i32, i) != lastByteIndex) {
                    _ = printf("\n          ");
                    _ = fflush(null);
                }
            }

            if (numberOfBytesInStep <= 4) {
                const padding: i32 = 4 - @rem(lastByteIndex, 4);
                var pad: i32 = 1;
                while (pad <= padding) : (pad += 1) {
                    _ = printf("   ");
                    _ = fflush(null);
                }
                decodeOneStep(step);
                frontier_char_string.stringToUtf8(tmpString, tmpString + 2000);

                if (!program_step_opcode.checkOpCodeOfStep(step, ITM_LBL) and !program_step_opcode.checkOpCodeOfStep(step, ITM_END)) { // Not LBL and not END
                    _ = printf("   ");
                    _ = fflush(null);
                }

                _ = printf("%s", tmpString + 2000);
                _ = fflush(null);
            }
        }

        step = nextStep;
    }
    _ = printf("\n");
}

fn listLabelsAndProgramsImpl() callconv(.c) void {
    _ = printf("\nContent of labelList\n");
    _ = printf("num program  step label\n");
    var i: u16 = 0;
    while (i < numberOfLabels) : (i += 1) {
        _ = printf("%3d%8d%6d ", @as(c_int, i), @as(c_int, labelList[i].program), @as(c_int, labelList[i].step));
        if (labelList[i].step < 0) { // Local label
            const localLabel: u8 = labelList[i].labelPointer[0];
            if (localLabel <= 99) { // Local label from 00 to 99
                _ = printf("%02d\n", @as(c_int, localLabel));
            } else if (localLabel <= LAST_UC_LOCAL_LABEL) { // Local label from A to L
                _ = printf("%c\n", @as(c_int, localLabel) - 100 + 'A');
            } else if (localLabel <= LAST_LOCAL_LABEL) { // Local label from a to l
                _ = printf("%c\n", @as(c_int, localLabel) - FIRST_LC_LOCAL_LABEL + 'a');
            }
        } else { // Global label
            const lblNameLen: u8 = program_step_opcode.boundProgramNameLength(labelList[i].labelPointer + 1, labelList[i].labelPointer[0], firstFreeProgramByte);
            _ = frontier_char_string.xcopy(tmpString + 100, labelList[i].labelPointer + 1, lblNameLen);
            tmpString[100 + @as(usize, lblNameLen)] = 0;
            frontier_char_string.stringToUtf8(tmpString + 100, tmpString);
            _ = printf("'%s'\n", tmpString);
        }
    }

    _ = printf("\nContent of programList\n");
    _ = printf("program  step OP\n");
    var p: u16 = 0;
    while (p < numberOfPrograms) : (p += 1) {
        decodeOneStep(programList[p].instructionPointer);
        frontier_char_string.stringToUtf8(tmpString, tmpString + 2000);
        _ = printf("%7d %5d %s\n", @as(c_int, p), @as(c_int, programList[p].step), tmpString);
    }
}

comptime {
    if (!frontier_build_options.dmcp_build) {
        @export(&listProgramsImpl, .{ .name = "listPrograms", .linkage = .strong });
        @export(&listLabelsAndProgramsImpl, .{ .name = "listLabelsAndPrograms", .linkage = .strong });
    }
}
