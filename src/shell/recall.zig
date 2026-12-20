// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/recall.c: RCL and the recall-arithmetic commands
// (RCL+/-/x// and RCL min/max), LASTx, RCLCFG, RCLS, the indexed-matrix
// element recalls (RCLEL/RCLEL+/RCLIJ) and the vector recall helpers.
// This is a faithful, line-by-line port of the C. The dtConfigDescriptor_t
// layout is replicated byte-exactly from typeDefinitions.h (840 bytes) and
// fnRecallConfig assigns the same named globals in the same order as the C;
// the compatibility_* spare slots are read-and-discarded just as the C reads
// them into unused locals.
//
// recall.c is not reachable from the testSuite; verification is by build/link
// across every target plus the boundary gates.

const std = @import("std");
const frontier_build_options = @import("frontier_build_options");
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const extra_file_checks: bool = frontier_build_options.extra_file_checks;
const option_atext_fonts: bool = frontier_build_options.option_atext_fonts;
const option_drg_cfg: bool = frontier_build_options.option_drg_cfg;
// The units DRG steps through after RESET: radian, grad and degree.
const DRG_CONFIG_DEFAULT: u8 = (1 << 0) | (1 << 1) | (1 << 2);

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const abi = @import("abi"); // shared ABI bindings
const RowCol = struct { row: i32, col: i32 };
fn linearToRowCol(ix: i32, cols: i32) RowCol {
    return .{ .row = @divTrunc(ix - 1, cols) + 1, .col = @rem(ix - 1, cols) + 1 };
}
const frontier_matrix_editor = @import("matrix_editor/matrix_editor.zig");
const frontier_char_string = @import("display/text/char_string.zig");
const frontier_config = @import("config.zig");
const frontier_debug = @import("debug.zig");
const frontier_error = @import("error.zig");
const frontier_next_step = @import("program/next_step.zig");
const frontier_register_value_conversions = @import("register_value_conversions.zig");
const frontier_screen = @import("display/screen.zig");
const frontier_status_bar = @import("display/statusbar/status_bar.zig");
const frontier_store = @import("store.zig");
const frontier_string_funcs = @import("display/text/string_funcs.zig");
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const matrixHeader_t = abi.MatrixHeader;
const real34Matrix_t = abi.Real34Matrix;
const complex34Matrix_t = abi.Complex34Matrix;
const calcRegister_t = i16;
const angularMode_t = c_int;

const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
const longInteger_t = [1]mpz_struct;

// registerHeader_t (typeDefinitions.h) as a packed u32.
const registerHeader_t = abi.RegisterHeader;
const reservedVariableHeader_t = abi.ReservedVariableHeader;

// dtConfigDescriptor_t — byte-exact mirror of typeDefinitions.h (840 bytes).
const calcKey_t = abi.CalcKey;
const normKey_t = abi.NormKey;
const pcg32_random_t = abi.Pcg32Random;
const dtConfigDescriptor_t = abi.DtConfigDescriptor;

comptime {
    if (@sizeOf(dtConfigDescriptor_t) != 840) @compileError("dtConfigDescriptor_t must be 840 bytes");
}

// subroutineLevelHeader_t for the currentNumberOfLocalRegisters macro.
const subroutineLevelHeader_t = abi.SubroutineLevelHeader;

// ---------------------------------------------------------------------------
// Constants / enum values (verified against defines.h / typeDefinitions.h)
// ---------------------------------------------------------------------------
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtLongInteger: u32 = 0;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const dtShortInteger: u32 = 8;
const dtString: u32 = 5;
const dtConfig: u32 = 9;

const amNone: u32 = 5;

const ERROR_NONE: u8 = 0;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_STACK_CLASH: u8 = 12;
const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const ERROR_NO_MATRIX_INDEXED: u8 = 38;

const RM_HALF_EVEN: u8 = 0;
const RM_HALF_UP: u8 = 1;
const RM_FLOOR: u8 = 6;
const DRM_DFLT: u8 = RM_HALF_UP;

const REGISTER_X: calcRegister_t = 100;
const REGISTER_Y: calcRegister_t = 101;
const REGISTER_Z: calcRegister_t = 102;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_D: calcRegister_t = 107;
const REGISTER_L: calcRegister_t = 108;
const REGISTER_I: calcRegister_t = 109;
const REGISTER_J: calcRegister_t = 110;
const REGISTER_W: calcRegister_t = 125;
const SAVED_REGISTER_X: calcRegister_t = 126;
const SAVED_REGISTER_Y: calcRegister_t = 127;
const ERROR_NO_STRING_IN_ALPHA_REGISTER: u8 = 64;
const SAVED_REGISTER_L: calcRegister_t = 134;
const TEMP_REGISTER_1: calcRegister_t = 135;
const FIRST_RESERVED_VARIABLE: u16 = 2000;
const LAST_RESERVED_VARIABLE: u16 = 2047;
const FIRST_LOCAL_REGISTER: u16 = 7000;
const INVALID_VARIABLE: u16 = 2199;
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;

const FLAG_ASLIFT: c_uint = 0xc023;
const FLAG_SSIZE8: c_int = 0x8018;

const PGM_RUNNING: u8 = 1;
const NOPARAM: u16 = 9876;
const INC_FLAG: u16 = 0;
const C47_NULL: u16 = 65535;
const DEC_ROUND_DOWN: c_int = 5;
const REAL34_SIZE_IN_BYTES: u32 = 16;
const NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS = 10;

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var errorMessage: [*c]u8;
extern var alphaRegister: u16;
extern var lastErrorCode: u8;
extern var programRunStop: u8;
extern var shortIntegerMask: u64;
extern var matrixIndex: u16;
extern var currentSubroutineLevelData: ?*subroutineLevelHeader_t;
extern const allReservedVariables: [48]reservedVariableHeader_t;

// Dispatch tables: C arrays of function pointers — declared as Zig arrays.
const Fn0 = ?*const fn () callconv(.c) void;
extern const addition: [NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS][NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS]Fn0;
extern const subtraction: [NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS][NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS]Fn0;
extern const multiplication: [NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS][NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS]Fn0;
extern const division: [NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS][NUMBER_OF_DATA_TYPES_FOR_CALCULATIONS]Fn0;

// Config globals mirrored by RCLCFG.
extern var shortIntegerMode: u8;
extern var shortIntegerWordSize: u8;
extern fn boundShortIntegerWordSize(word_size: u8) callconv(.c) u8;
extern fn updateShortIntegerMasks() callconv(.c) void;
extern fn set_def_Input_Default() callconv(.c) void;
extern fn grpGroupingHexBinDefault() callconv(.c) void;
extern var displayFormat: u8;
extern var displayFormatDigits: u8;
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
extern var graMod: u8;
extern var graFont: u8;
extern var drgConfig: u8;
extern var currentAngularMode: angularMode_t;
extern var lrSelection: u16;
extern var lrChosen: u16;
extern var denMax: u32;
extern var displayStack: u8;
extern var firstGregorianDay: u32;
extern var roundingMode: u8;
extern var displayRoundingMode: u8;
extern var systemFlags0: u64;
extern var systemFlags1: u64;
extern var kbd_usr: [37]calcKey_t;
extern var Input_Default: u8;
extern var dispBase: u8;
extern var Norm_Key_00: normKey_t;
extern var fractionDigits: u8;
extern var IrFractionsCurrentStatus: u8;
extern var displayStackSHOIDISP: u8;
extern var bcdDisplaySign: u8;
extern var DRG_Cycling: u8;
extern var DM_Cycling: u8;
extern var LongPressM: u8;
extern var LongPressF: u8;
extern var lastDenominator: u32;
extern var significantDigits: u8;
extern var xSignificantDigits: u16;
extern var pcg32_global: pcg32_random_t;
extern var exponentLimit: i16;
extern var exponentHideLimit: i16;
extern var lastIntegerBase: u32;
extern var timeDisplayFormatDigits: u8;

// ---------------------------------------------------------------------------
// Function externs
// ---------------------------------------------------------------------------
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;

const c_moreInfoOnError = @extern(*const fn (m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) callconv(.c) void, .{ .name = "moreInfoOnError" });
extern fn sprintf(buf: [*c]u8, fmt: [*:0]const u8, ...) c_int;

extern fn copySourceRegisterToDestRegister(rSource: calcRegister_t, rDest: calcRegister_t) void;

extern fn liftStack() void;
extern fn saveLastX() bool;
extern fn fnRollUp(unusedButMandatoryParameter: u16) void;

extern fn fnDrop(unusedButMandatoryParameter: u16) void;

extern fn getSystemFlag(flag: c_int) bool;
extern fn setSystemFlag(flag: c_uint) void;
extern fn adjustResult(result: calcRegister_t, dropY: bool, setCpxRes: bool, op1: calcRegister_t, op2: calcRegister_t, op3: calcRegister_t) void;
extern fn registerMin(regist1: calcRegister_t, regist2: calcRegister_t, dest: calcRegister_t) void;
extern fn registerMax(regist1: calcRegister_t, regist2: calcRegister_t, dest: calcRegister_t) void;

extern fn reallocateRegister(regist: calcRegister_t, data_type: u32, size_blocks: u16, tag: u32) bool;

extern fn getMatrixDims(regist: calcRegister_t, funcName: [*:0]const u8, rows: *u16, cols: *u16) bool;

extern fn callByIndexedMatrix(real_f: ?*const fn (*real34Matrix_t) callconv(.c) bool, complex_f: ?*const fn (*complex34Matrix_t) callconv(.c) bool) void;

extern fn __gmpz_init(p: *mpz_struct) void;
extern fn __gmpz_clear(p: *mpz_struct) void;

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8) void {
    if (comptime extra_info) c_moreInfoOnError(m1, m2, m3, null);
}
fn dataPtr(reg: calcRegister_t) [*]u8 {
    return abi.registerBytes(reg);
}
const reg34 = abi.registerReal34;
const regComplex34 = abi.registerComplex34;
const regShortInt = abi.registerShortInteger;
fn regConfig(reg: calcRegister_t) *align(4) dtConfigDescriptor_t {
    return abi.registerConfig(reg);
}
fn getStackTop() calcRegister_t {
    return if (getSystemFlag(FLAG_SSIZE8)) REGISTER_D else REGISTER_T;
}
fn currentNumberOfLocalRegisters() u16 {
    return currentSubroutineLevelData.?.numberOfLocalRegisters;
}
// TO_BLOCKS(sizeof(real34_t) = 16) and TO_BLOCKS(sizeof(complex34_t) = 32).
const REAL34_SIZE_IN_BLOCKS: u16 = 4;
const COMPLEX34_SIZE_IN_BLOCKS: u16 = 8;

fn real34Copy(src: *const real34_t, dst: *real34_t) void {
    dst.* = src.*;
}
const complex34Copy = abi.complex34Copy;

// ===========================================================================
// Indexed-matrix element recall callbacks (static in the C)
// ===========================================================================
fn recallElementReal(matrix: *real34Matrix_t) callconv(.c) bool {
    const i: i16 = frontier_matrix_editor.getIRegisterAsInt(true);
    const j: i16 = frontier_matrix_editor.getJRegisterAsInt(true);

    liftStack();
    const idx: usize = @intCast(@as(i32, i) * @as(i32, @as(u16, matrix.header.matrixColumns)) + @as(i32, j));
    frontier_register_value_conversions.convertReal34ToReal34Register(&matrix.matrixElements.?[idx], REGISTER_X);
    return false;
}

fn recallElementComplex(matrix: *complex34Matrix_t) callconv(.c) bool {
    const i: i16 = frontier_matrix_editor.getIRegisterAsInt(true);
    const j: i16 = frontier_matrix_editor.getJRegisterAsInt(true);

    liftStack();
    _ = reallocateRegister(REGISTER_X, dtComplex34, 0, amNone);
    const idx: usize = @intCast(@as(i32, i) * @as(i32, @as(u16, matrix.header.matrixColumns)) + @as(i32, j));
    complex34Copy(&matrix.matrixElements.?[idx], regComplex34(REGISTER_X));
    return false;
}

// ===========================================================================
// fnRecall
// ===========================================================================
pub export fn fnRecall(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (@as(u16, @intCast(REGISTER_X)) <= regist and regist <= @as(u16, @intCast(getStackTop()))) {
            copySourceRegisterToDestRegister(@intCast(regist), TEMP_REGISTER_1);
            liftStack();
            copySourceRegisterToDestRegister(TEMP_REGISTER_1, REGISTER_X);
        } else {
            if (getSystemFlag(@bitCast(FLAG_ASLIFT))) {
                fnRollUp(NOPARAM);
            }
            copySourceRegisterToDestRegister(@intCast(regist), REGISTER_X);
            if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
                regShortInt(REGISTER_X).* &= shortIntegerMask;
            }
        }
    }
}

pub export fn fn2Rcl(regist: u16) callconv(.c) void {
    if ((regist <= (@as(u16, @intCast(REGISTER_X)) - 1) - 1) or
        (regist >= @as(u16, @intCast(REGISTER_X)) and regist <= @as(u16, @intCast(REGISTER_W)) - 1) or
        (FIRST_LOCAL_REGISTER <= regist and @as(i32, regist) < @as(i32, FIRST_LOCAL_REGISTER) + @as(i32, currentNumberOfLocalRegisters()) - 1))
    {
        setSystemFlag(FLAG_ASLIFT);
        fnRecall(regist + 1);
        setSystemFlag(FLAG_ASLIFT);
        fnRecall(regist + 0);
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "{d:0>4}", .{@as(u32, @intCast(regist))});
            moreInfoOnError("In function fn2Rcl:", errorMessage, " is not defined!");
        }
    }
}

pub export fn fn3Rcl(regist: u16) callconv(.c) void {
    if ((regist <= (@as(u16, @intCast(REGISTER_X)) - 1) - 2) or
        (regist >= @as(u16, @intCast(REGISTER_X)) and regist <= @as(u16, @intCast(REGISTER_W)) - 2) or
        (FIRST_LOCAL_REGISTER <= regist and @as(i32, regist) < @as(i32, FIRST_LOCAL_REGISTER) + @as(i32, currentNumberOfLocalRegisters()) - 2))
    {
        setSystemFlag(FLAG_ASLIFT);
        fnRecall(regist + 2);
        setSystemFlag(FLAG_ASLIFT);
        fnRecall(regist + 1);
        setSystemFlag(FLAG_ASLIFT);
        fnRecall(regist + 0);
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "{d:0>4}", .{@as(u32, @intCast(regist))});
            moreInfoOnError("In function fn3Rcl:", errorMessage, " is not defined!");
        }
    }
}

pub export fn fnLastX(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    fnRecall(@intCast(REGISTER_L));
}

pub export fn fnRecallPlusSkip(regist: u16) callconv(.c) void {
    fnRecall(regist);
    frontier_next_step.fnSkip(0);
}

// ===========================================================================
// Recall arithmetic
// ===========================================================================
pub export fn fnRecallAdd(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (programRunStop == PGM_RUNNING) {
            copySourceRegisterToDestRegister(REGISTER_Y, SAVED_REGISTER_Y);
        }
        copySourceRegisterToDestRegister(REGISTER_X, REGISTER_Y);
        copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_Y))) SAVED_REGISTER_Y else if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), REGISTER_X);
        if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
            regShortInt(REGISTER_X).* &= shortIntegerMask;
        }

        addition[getRegisterDataType(REGISTER_X)][getRegisterDataType(REGISTER_Y)].?();

        copySourceRegisterToDestRegister(SAVED_REGISTER_Y, REGISTER_Y);

        adjustResult(REGISTER_X, false, true, REGISTER_X, @intCast(regist), -1);
    }
}

pub export fn fnRecallSub(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (programRunStop == PGM_RUNNING) {
            copySourceRegisterToDestRegister(REGISTER_Y, SAVED_REGISTER_Y);
        }
        copySourceRegisterToDestRegister(REGISTER_X, REGISTER_Y);
        copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_Y))) SAVED_REGISTER_Y else if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), REGISTER_X);
        if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
            regShortInt(REGISTER_X).* &= shortIntegerMask;
        }

        subtraction[getRegisterDataType(REGISTER_X)][getRegisterDataType(REGISTER_Y)].?();

        copySourceRegisterToDestRegister(SAVED_REGISTER_Y, REGISTER_Y);

        adjustResult(REGISTER_X, false, true, REGISTER_X, @intCast(regist), -1);
    }
}

pub export fn fnRecallMult(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (programRunStop == PGM_RUNNING) {
            copySourceRegisterToDestRegister(REGISTER_Y, SAVED_REGISTER_Y);
        }
        copySourceRegisterToDestRegister(REGISTER_X, REGISTER_Y);
        copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_Y))) SAVED_REGISTER_Y else if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), REGISTER_X);
        if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
            regShortInt(REGISTER_X).* &= shortIntegerMask;
        }

        multiplication[getRegisterDataType(REGISTER_X)][getRegisterDataType(REGISTER_Y)].?();

        copySourceRegisterToDestRegister(SAVED_REGISTER_Y, REGISTER_Y);

        adjustResult(REGISTER_X, false, true, REGISTER_X, @intCast(regist), -1);
    }
}

pub export fn fnRecallDiv(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (programRunStop == PGM_RUNNING) {
            copySourceRegisterToDestRegister(REGISTER_Y, SAVED_REGISTER_Y);
        }
        copySourceRegisterToDestRegister(REGISTER_X, REGISTER_Y);
        copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_Y))) SAVED_REGISTER_Y else if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), REGISTER_X);
        if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
            regShortInt(REGISTER_X).* &= shortIntegerMask;
        }

        division[getRegisterDataType(REGISTER_X)][getRegisterDataType(REGISTER_Y)].?();

        copySourceRegisterToDestRegister(SAVED_REGISTER_Y, REGISTER_Y);

        adjustResult(REGISTER_X, false, true, REGISTER_X, @intCast(regist), -1);
    }
}

pub export fn fnRecallMin(regist_arg: u16) callconv(.c) void {
    var regist = regist_arg;
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (FIRST_RESERVED_VARIABLE <= regist and regist < LAST_RESERVED_VARIABLE and allReservedVariables[regist - FIRST_RESERVED_VARIABLE].header.bits.pointerToRegisterData == C47_NULL) {
            copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), TEMP_REGISTER_1);
            regist = @intCast(TEMP_REGISTER_1);
        }
        registerMin(REGISTER_X, @intCast(regist), REGISTER_X);
    }
}

pub export fn fnRecallMax(regist_arg: u16) callconv(.c) void {
    var regist = regist_arg;
    if (frontier_store.regInRange(regist)) {
        if (programRunStop == PGM_RUNNING and regist == @as(u16, @intCast(REGISTER_L))) {
            copySourceRegisterToDestRegister(REGISTER_L, SAVED_REGISTER_L);
            if (lastErrorCode != ERROR_NONE) {
                return;
            }
        }
        if (!saveLastX()) {
            return;
        }
        if (FIRST_RESERVED_VARIABLE <= regist and regist < LAST_RESERVED_VARIABLE and allReservedVariables[regist - FIRST_RESERVED_VARIABLE].header.bits.pointerToRegisterData == C47_NULL) {
            copySourceRegisterToDestRegister(if (regist == @as(u16, @intCast(REGISTER_L))) SAVED_REGISTER_L else @as(calcRegister_t, @intCast(regist)), TEMP_REGISTER_1);
            regist = @intCast(TEMP_REGISTER_1);
        }
        registerMax(REGISTER_X, @intCast(regist), REGISTER_X);
    }
}

// ===========================================================================
// fnRecallConfig
// ===========================================================================
pub export fn fnRecallConfig(regist: u16) callconv(.c) void {
    if (getRegisterDataType(@intCast(regist)) == dtConfig) {
        const configToRecall = regConfig(@intCast(regist));

        shortIntegerMode = configToRecall.shortIntegerMode;
        shortIntegerWordSize = configToRecall.shortIntegerWordSize;
        shortIntegerWordSize = boundShortIntegerWordSize(shortIntegerWordSize);
        updateShortIntegerMasks(); // rederive shortIntegerMask and shortIntegerSignBit from the recalled word size; the config descriptor stores the size but neither mask
        displayFormat = configToRecall.displayFormat;
        displayFormatDigits = configToRecall.displayFormatDigits;
        gapItemLeft = configToRecall.gapItemLeft;
        gapItemRight = configToRecall.gapItemRight;
        gapItemRadix = configToRecall.gapItemRadix;
        grpGroupingLeft = configToRecall.grpGroupingLeft;
        grpGroupingGr1LeftOverflow = configToRecall.grpGroupingGr1LeftOverflow;
        grpGroupingGr1Left = configToRecall.grpGroupingGr1Left;
        grpGroupingRight = configToRecall.grpGroupingRight;
        currentAngularMode = @intCast(configToRecall.currentAngularMode);
        lrSelection = configToRecall.lrSelection;
        lrChosen = configToRecall.lrChosen;
        denMax = configToRecall.denMax;
        displayStack = configToRecall.displayStack;
        firstGregorianDay = configToRecall.firstGregorianDay;
        roundingMode = configToRecall.roundingMode;
        if (roundingMode > RM_FLOOR) {
            roundingMode = RM_HALF_EVEN;
        }
        frontier_config.setRoundingMode(roundingMode);
        systemFlags0 = configToRecall.systemFlags0;
        systemFlags1 = configToRecall.systemFlags1;
        _ = frontier_char_string.xcopy(&kbd_usr, &configToRecall.kbd_usr, @sizeOf(@TypeOf(kbd_usr)));
        // Spare/compatibility slots: the C reads these into unused locals.
        _ = configToRecall.compatibility_byte1;
        _ = configToRecall.compatibility_byte19;
        _ = configToRecall.compatibility_byte28;
        _ = configToRecall.compatibility_byte29;
        _ = configToRecall.compatibility_byte21;
        _ = configToRecall.compatibility_byte30; // fixed!
        _ = configToRecall.compatibility_byte00; // spare
        xSignificantDigits = configToRecall.xSignificantDigits;
        Input_Default = configToRecall.Input_Default;
        set_def_Input_Default();
        dispBase = @intFromBool(configToRecall.dispBase);
        _ = configToRecall.compatibility_byte31;
        _ = configToRecall.compatibility_byte26;
        _ = configToRecall.compatibility_float1; // spare
        _ = configToRecall.compatibility_float2; // spare
        Norm_Key_00.func = configToRecall.Norm_Key_00.func;
        _ = frontier_char_string.xcopy(&Norm_Key_00.funcParam, &configToRecall.Norm_Key_00.funcParam, @sizeOf(@TypeOf(Norm_Key_00.funcParam)));
        {
            // The descriptor is a raw byte image, so a crafted register can arrive
            // unterminated. Terminating at a fixed offset would leave the lead byte of
            // a two-byte glyph as the last byte, which every consumer of the name would
            // then read as a glyph one byte past the string. Walk the glyphs instead
            // and cut at the last boundary the field can hold, terminator included; a
            // descriptor that carries its own terminator inside the field is unchanged.
            const field = &Norm_Key_00.funcParam;
            const size = @sizeOf(@TypeOf(Norm_Key_00.funcParam));
            var cut: usize = 0;
            while (cut < size and field[cut] != 0) {
                const next = cut + @as(usize, if ((field[cut] & 0x80) != 0) 2 else 1);
                // The second byte of a two-byte glyph can itself be the terminator, and
                // stepping over it would leave that glyph's lead byte last in the string.
                if (next >= size or field[next - 1] == 0) {
                    break;
                }
                cut = next;
            }
            field[cut] = 0;
        }
        Norm_Key_00.used = configToRecall.Norm_Key_00.used;
        if (comptime extra_file_checks) {
            frontier_config.boundItemNumbers();
        }
        grpGroupingHex = configToRecall.grpGroupingHex;
        grpGroupingBin = configToRecall.grpGroupingBin;
        grpGroupingHexBinDefault();
        graMod = configToRecall.graMod;
        if (graMod > 4) {
            graMod = 0;
        }
        if (comptime option_atext_fonts) {
            graFont = configToRecall.graFont;
            frontier_screen.graFontCheck();
        }
        // Stored relative to the default, so a 0 in the byte recalls the default.
        if (comptime option_drg_cfg) drgConfig = configToRecall.drgConfig ^ DRG_CONFIG_DEFAULT;
        _ = configToRecall.compatibility_byte7;
        _ = configToRecall.compatibility_byte8;
        _ = configToRecall.compatibility_byte9;
        _ = configToRecall.compatibility_byte10;
        _ = configToRecall.compatibility_byte11;
        _ = configToRecall.compatibility_byte12;
        _ = configToRecall.compatibility_byte13;
        displayRoundingMode = configToRecall.displayRoundingMode ^ DRM_DFLT;
        if (displayRoundingMode > RM_FLOOR) {
            displayRoundingMode = DRM_DFLT;
        }
        _ = configToRecall.compatibility_byte15;
        fractionDigits = @bitCast(configToRecall.fractionDigits);
        _ = configToRecall.compatibility_byte23;
        _ = configToRecall.compatibility_byte16; // spare
        _ = configToRecall.compatibility_byte20;
        _ = configToRecall.compatibility_byte17;
        IrFractionsCurrentStatus = configToRecall.IrFractionsCurrentStatus;
        _ = configToRecall.compatibility_byte18;
        displayStackSHOIDISP = configToRecall.displayStackSHOIDISP;
        _ = configToRecall.compatibility_byte25;
        _ = configToRecall.compatibility_byte24;
        bcdDisplaySign = configToRecall.bcdDisplaySign;
        DRG_Cycling = configToRecall.DRG_Cycling;
        DM_Cycling = configToRecall.DM_Cycling;
        _ = configToRecall.compatibility_byte22;
        LongPressM = configToRecall.LongPressM;
        LongPressF = configToRecall.LongPressF;
        lastDenominator = configToRecall.lastDenominator;
        significantDigits = configToRecall.significantDigits;
        pcg32_global = configToRecall.pcg32_global;
        exponentLimit = configToRecall.exponentLimit;
        exponentHideLimit = configToRecall.exponentHideLimit;
        lastIntegerBase = configToRecall.lastIntegerBase;
        lastIntegerBase = abi.config_bounds.boundLastIntegerBase(lastIntegerBase);
        _ = configToRecall.compatibility_byte27;
        timeDisplayFormatDigits = configToRecall.timeDisplayFormatDigits;
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "data type {s} cannot be used to recall a configuration!", .{std.mem.span(frontier_debug.getRegisterDataTypeName(@intCast(regist), false, false))});
            moreInfoOnError("In function fnRecallConfig:", errorMessage, null);
        }
    }
    frontier_status_bar.forceSBupdate();
}

// ===========================================================================
// fnRecallStack
// ===========================================================================
pub export fn fnRecallStack(regist: u16) callconv(.c) void {
    const size: u16 = if (getSystemFlag(FLAG_SSIZE8)) 8 else 4;

    if (@as(i32, REGISTER_X) - @as(i32, size) <= @as(i32, regist) and @as(i32, regist) < REGISTER_X) {
        frontier_error.displayCalcErrorMessage(ERROR_STACK_CLASH, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "Cannot execute RCLS, destination register would overlap the stack: {d}", .{@as(i32, regist)});
            moreInfoOnError("In function fnRecallStack:", errorMessage, null);
        }
    } else if ((@as(u16, @intCast(REGISTER_X)) <= regist and regist < FIRST_LOCAL_REGISTER) or @as(i32, regist) + @as(i32, size) > @as(i32, FIRST_LOCAL_REGISTER) + @as(i32, currentNumberOfLocalRegisters())) {
        frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "Cannot execute RCLS, destination register is out of range: {d}", .{@as(i32, regist)});
            moreInfoOnError("In function fnRecallStack:", errorMessage, null);
        }
    } else {
        if (!saveLastX()) {
            return;
        }

        var i: i32 = 0;
        while (i < size) : (i += 1) {
            copySourceRegisterToDestRegister(@intCast(@as(i32, regist) + i), @intCast(@as(i32, REGISTER_X) + i));
        }

        i = 0;
        while (i < 4) : (i += 1) {
            adjustResult(@intCast(@as(i32, REGISTER_X) + i), false, true, @intCast(@as(i32, REGISTER_X) + i), -1, -1);
        }
    }
}

// ===========================================================================
// Matrix element recall
// ===========================================================================
pub export fn fnRecallVElement(ix: u16) callconv(.c) void {
    var rows: u16 = undefined;
    var cols: u16 = undefined;
    if (getMatrixDims(REGISTER_X, "In function fnRecallVElement:", &rows, &cols)) {
        var bak: frontier_matrix_editor.MatrixIndexState = undefined;
        frontier_matrix_editor.saveMatrixIndexState(&bak);
        // C int promotion: (ix-1)/cols is signed int arithmetic.
        const rc = linearToRowCol(@as(i32, ix), @as(i32, cols));
        frontier_matrix_editor.setIRegisterAsInt(false, @intCast(rc.row));
        frontier_matrix_editor.setJRegisterAsInt(false, @intCast(rc.col));
        matrixIndex = @intCast(REGISTER_X);
        _fnRecallElement(false);
        frontier_matrix_editor.restoreMatrixIndexState(&bak);
    }
}

// Element `ix` of the vector in X into register `r`. The element is copied out
// first: reallocating `r` can move the pool block the matrix lives in.
fn elementToRegister(ix: u16, r: calcRegister_t) void {
    const idx: usize = @as(usize, ix) - 1;
    if (getRegisterDataType(REGISTER_X) == dtComplex34Matrix) {
        var c: complex34_t = undefined;
        complex34Copy(&abi.registerComplex34MatrixElements(REGISTER_X)[idx], &c);
        _ = reallocateRegister(r, dtComplex34, COMPLEX34_SIZE_IN_BLOCKS, amNone);
        complex34Copy(&c, regComplex34(r));
    } else {
        var v: real34_t = undefined;
        real34Copy(&abi.registerReal34MatrixElements(REGISTER_X)[idx], &v);
        frontier_register_value_conversions.convertReal34ToReal34Register(&v, r);
    }
}

pub export fn fnRecallVector(regist: u16) callconv(.c) void {
    var rows: u16 = undefined;
    var cols: u16 = undefined;
    if (!getMatrixDims(REGISTER_X, "In function fnRecallVector:", &rows, &cols)) {
        return;
    }
    // A stack target is written top down, the order the stack is shown in; X, if
    // in the span, comes last.
    const stack = regist >= @as(u16, @intCast(REGISTER_X)) and regist <= @as(u16, @intCast(REGISTER_D));
    const n: u16 = @intCast(@as(u32, rows) * @as(u32, cols));
    if (!frontier_store.vectorSpanOk(regist, n, "In function fnRecallVector:")) {
        return;
    }
    var ix: u16 = 1;
    while (ix <= n) : (ix += 1) { // for 5x5, from 1 to 25
        const r: calcRegister_t = @intCast(if (stack) regist + n - ix else regist + ix - 1);
        if (!frontier_store.regInRange(@intCast(r))) {
            return;
        }
        elementToRegister(ix, r);
    }
}

pub export fn fnRecallElementPlus(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    _fnRecallElement(true);
}

pub export fn fnRecallElement(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    _fnRecallElement(false);
}

fn _fnRecallElement(stepForward: bool) void {
    if (matrixIndex == INVALID_VARIABLE) {
        frontier_error.displayCalcErrorMessage(ERROR_NO_MATRIX_INDEXED, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "Cannot execute RCLEL without a matrix indexed", .{});
            moreInfoOnError("In function fnRecallElement:", errorMessage, null);
        }
    } else {
        callByIndexedMatrix(recallElementReal, recallElementComplex);
        if (stepForward and lastErrorCode == ERROR_NONE) {
            frontier_matrix_editor.fnIncDecJ(INC_FLAG);
        }
    }
}

// ===========================================================================
// fnRecallIJ
// ===========================================================================
pub export fn fnRecallIJ(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (matrixIndex == INVALID_VARIABLE) {
        frontier_error.displayCalcErrorMessage(ERROR_NO_MATRIX_INDEXED, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "Cannot execute RCLIJ without a matrix indexed", .{});
            moreInfoOnError("In function fnRecallIJ:", errorMessage, null);
        }
    } else {
        var zero: longInteger_t = undefined;
        __gmpz_init(&zero[0]); // longIntegerInit
        defer __gmpz_clear(&zero[0]); // longIntegerFree, on the saveLastX early return too

        if (!saveLastX()) {
            return;
        }

        liftStack();
        setSystemFlag(FLAG_ASLIFT);
        liftStack();

        if (matrixIndex == INVALID_VARIABLE or !frontier_store.regInRange(matrixIndex) or !((getRegisterDataType(@intCast(matrixIndex)) == dtReal34Matrix) or (getRegisterDataType(@intCast(matrixIndex)) == dtComplex34Matrix))) {
            frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&zero[0], REGISTER_Y);
            frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&zero[0], REGISTER_X);
        } else {
            if (getRegisterDataType(REGISTER_I) == dtLongInteger) {
                copySourceRegisterToDestRegister(REGISTER_I, REGISTER_Y);
            } else if (getRegisterDataType(REGISTER_I) == dtReal34) {
                frontier_register_value_conversions.convertReal34ToLongIntegerRegister(reg34(REGISTER_I), REGISTER_Y, DEC_ROUND_DOWN);
            } else {
                frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&zero[0], REGISTER_Y);
            }
            if (getRegisterDataType(REGISTER_J) == dtLongInteger) {
                copySourceRegisterToDestRegister(REGISTER_J, REGISTER_X);
            } else if (getRegisterDataType(REGISTER_J) == dtReal34) {
                frontier_register_value_conversions.convertReal34ToLongIntegerRegister(reg34(REGISTER_J), REGISTER_X, DEC_ROUND_DOWN);
            } else {
                frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&zero[0], REGISTER_X);
            }
        }

        adjustResult(REGISTER_X, false, true, REGISTER_X, -1, -1);
        adjustResult(REGISTER_Y, false, true, REGISTER_Y, -1, -1);
    }
}

// ===========================================================================
// fn42AlphaRecall — the 42S ARCL op, dispatched from the 42ARCL item. Appends
// `regist` to the alpha register via the type-dispatched addition[][] table, then
// restores X/Y.
// ===========================================================================
pub export fn fn42AlphaRecall(regist: u16) callconv(.c) void {
    if (frontier_store.regInRange(regist)) {
        if (getRegisterDataType(@intCast(alphaRegister)) == dtString) {
            if (programRunStop == PGM_RUNNING) {
                copySourceRegisterToDestRegister(REGISTER_Y, SAVED_REGISTER_Y);
                copySourceRegisterToDestRegister(REGISTER_X, SAVED_REGISTER_X);
            }

            copySourceRegisterToDestRegister(@intCast(regist), REGISTER_X);
            copySourceRegisterToDestRegister(@intCast(alphaRegister), REGISTER_Y);

            if (getRegisterDataType(REGISTER_X) == dtShortInteger) {
                regShortInt(REGISTER_X).* &= shortIntegerMask;
            }

            addition[getRegisterDataType(REGISTER_X)][getRegisterDataType(REGISTER_Y)].?();

            copySourceRegisterToDestRegister(REGISTER_X, @intCast(alphaRegister));
            frontier_string_funcs.truncateAlphaRegisterTo44Char();

            copySourceRegisterToDestRegister(SAVED_REGISTER_Y, REGISTER_Y);
            copySourceRegisterToDestRegister(SAVED_REGISTER_X, REGISTER_X);
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_NO_STRING_IN_ALPHA_REGISTER, ERR_REGISTER_LINE);
        }
    }
}
