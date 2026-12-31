const std = @import("std");
const print_register = @import("print_register.zig");
// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/printing/print.c: the HP-82240 / Martel infrared
// printing engine (charMap / findPrinterGlyph / findMartelGlyph / printIR /
// printAdvance / printTab / printGraphic* / printGlyph* / printLine /
// printJustified* / printReg / printAlpha / print_lf / cmdPrint / setPrintMode /
// reverse / printLcd / printTrace* / printInputPrompt / printViewAview /
// nameAlias / printProgram), the always-on printer command entry points
// (fnP_PrinterOnOff / fnP_PrinterMode / fnSetPrinter / fnP_GetDelay /
// fnP_SetDelay / fnP_Advance / fnP_PrinterList / fnP_Byte / fnP_Char / fnP_Tab /
// fnP_User / fnP_LCD / fnP_Alpha / fnP_Regs / fnP_Sigma / fnP_All_Regs /
// fnP_PrintAllItems), the NamesAlias / hp82240CharMap / summationRegisterName
// data tables, and the z47_frontier_* C-helper functions the print command
// entry points call. Faithful, line-by-line port.
//
// OPTION_IR_PRINTING gating: print.c's infrared engine is one
// `#if defined(OPTION_IR_PRINTING)` block spanning print.c:7-1941, and each
// fnP_* entry point below it repeats the guard around its own body. defines.h
// defines the option by default and keeps it for the host (PC_BUILD) and for
// the NEW_HW dmcp5 firmware; inside the TWO_FILE_PGM package blocks some DM42
// packages `#undef` it and the others `#define` it again (build/firmware.zig's
// dm42Package table). That is a per-package answer no target-shape expression
// can restate, so it is read from the build option.
// On the dead branch print.c's `#else` stubs are reproduced. The DMCP ROM functions
// (printer_advance_buf / printer_busy_for / sys_timer_* / sys_sleep /
// start_buzzer_freq / stop_buzzer / sys_delay) are entries of the DMCP ROM function
// table, only referenced under `if (comptime dmcp_build)`; lcd_line_addr is one too,
// and dmcp_rom binds it to the LCD of the host build. sendByteIR / getLineDelay /
// setLineDelay are provided by the firmware/host runtime layer and are externed here.
//
// VERBOSE_LEVEL is -1 for every z47 build, so the VERBOSE_LEVEL>=1
// print_linestr diagnostic blocks are dead and omitted; INCLUDE_FONT_ESCAPE is
// not defined, so that pixel_length escape block is dead and omitted; the
// PC_BUILD && MONITOR_IRPRINT printf trace diagnostics are host-only and off in
// t47, via `if (comptime !dmcp_build and monitor_irprint)`.
//
// print.c is reached from the testSuite only indirectly; verification is by
// build/link across every target plus the boundary gates.

const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
pub const is_dmcp_build = dmcp_build;
// MONITOR_IRPRINT: defined for the simulator and the testSuite, undefined for t47.
const monitor_irprint: bool = frontier_build_options.monitor_irprint;
const old_hw: bool = frontier_build_options.old_hw;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;
pub const extra_info: bool = frontier_build_options.extra_info_on_calc_error;

// OPTION_IR_PRINTING: on for host and dmcp5, and per package on the DM42.
pub const ir_printing: bool = frontier_build_options.ir_printing;

const rom = @import("dmcp_rom");

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const bool_t = bool;
const calcRegister_t = i16;
const print_modes_t = c_int;
const print_area_t = c_int;
const printArgument_t = c_int;
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const abi = @import("abi"); // shared ABI bindings
const frontier_matrix_editor = @import("../matrix_editor/matrix_editor.zig");
const frontier_addons = @import("../extensions/addons.zig");
const frontier_bufferize = @import("../display/bufferize.zig");
const frontier_char_string = @import("../display/text/char_string.zig");
const printer_glyph_search = @import("printer_glyph_search.zig"); // std+abi glyph search
const printer_char_map = @import("printer_char_map.zig"); // std-only HP82240 reverse lookup
const frontier_conversion_angles = @import("../convert/conversion_angles.zig");
const frontier_date_time = @import("../convert/date_time.zig");
const frontier_debug = @import("../debug.zig");
const frontier_decode = @import("../program/decode.zig");
const frontier_display = @import("../display/display.zig");
const frontier_error = @import("../error.zig");
const frontier_fonts = @import("../../core/text/fonts.zig");
const frontier_graph_text = @import("../plot/graph_text.zig");
const frontier_lbl_gto_xeq = @import("../program/lbl_gto_xeq.zig");
const frontier_manage = @import("../program/manage.zig");
const frontier_next_step = @import("../program/next_step.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const frontier_screen = @import("../display/screen.zig");
const frontier_screen_snap = @import("../display/screen_snap.zig");
const frontier_sort = @import("../display/sort.zig");
const frontier_status_bar = @import("../display/statusbar/status_bar.zig");
const frontier_tam = @import("../input/tam.zig");
const frontier_textfiles = @import("../extensions/textfiles.zig");
const frontier_timer = @import("../timer.zig");
const real_t = abi.Real;
const realContext_t = abi.RealContext;
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
const longInteger_t = [1]mpz_struct;
const font_t = abi.Font;

// glyph / font structs (typeDefinitions.h)
const glyphPrinter_t = abi.GlyphPrinter;
const printerFont_t = extern struct {
    numberOfGlyphs: u16,
    glyphs: [0]glyphPrinter_t, // the C flexible array member
};
const glyphMartelPrinter_t = abi.GlyphMartelPrinter;
const martelFont24_t = extern struct {
    numberOfGlyphs: u16,
    glyphs: [0]glyphMartelPrinter_t, // the C flexible array member
};
const glyph_t = abi.Glyph;
// nameAlias_t / summationRegisterName_t layouts centralized in abi
// (oracle-verified == C).
const nameAlias_t = abi.NameAlias;
const summationRegisterName_t = abi.SummationRegisterName;
const printerState_t = abi.PrinterState;
// (rows:12, cols:12, mtag:6, notUsed:2); only rows/cols are read.
const matrixHeader_t = abi.MatrixHeader;
const real34Matrix_t = abi.Real34Matrix;
const complex34Matrix_t = abi.Complex34Matrix;

// item_t (typeDefinitions.h)
const ItemFn = ?*const fn (u16) callconv(.c) void;
const item_t = abi.Item;

// registerHeader_t is 4 bytes; namedVariableHeader_t / reservedVariableHeader_t.
const namedVariableHeader_t = abi.NamedVariableHeader;
const reservedVariableHeader_t = abi.ReservedVariableHeader;

// labelList_t (typeDefinitions.h)
const labelList_t = abi.LabelList;

// userMenuItem_t / userMenu_t (typeDefinitions.h)
const userMenuItem_t = abi.UserMenuItem;
const userMenu_t = abi.UserMenu;
// programmableMenu_t
const programmableMenu_t = abi.ProgrammableMenu;
// subroutineLevelHeader_t (only numberOfLocalRegisters read)
const subroutineLevelHeader_t = abi.SubroutineLevelHeader;

// ---------------------------------------------------------------------------
// Constants (verified via C probe against the sim build)
// ---------------------------------------------------------------------------
const PAPER_WIDTH: c_int = 166;
const LINE_LENGTH_HP: i32 = 24; // characters per line
const Y_POSITION_OF_REGISTER_X_LINE: i32 = 132;
const SCREEN_WIDTH: i32 = 400;
const SCREEN_HEIGHT: i32 = 240;
const ERROR_MESSAGE_LENGTH: usize = 512;
const AIM_BUFFER_LENGTH: usize = 1024;
const NIM_BUFFER_LENGTH: usize = 200;
const NUMBER_OF_STATISTICAL_SUMS: usize = 28;
const NUMBER_OF_DISPLAY_DIGITS: i32 = 20;
const REAL34_SIZE_IN_BYTES: usize = 16;
const STR_LGINT_HEADER_SIZE: usize = 4;
const MATRIX_HEADER_SIZE: usize = 4;
const DISPLAY_WAIT_FOR_RELEASE: c_int = 1;

const FLAG_PRTACT: c_int = 0xc020;
const FLAG_QUIET: c_int = 0x8019; // defines.h
const FLAG_PRTEN: c_uint = 0x8067;
const FLAG_NORM: c_uint = 0x8068;
const FLAG_TRACE: c_int = 0x8013;
const FLAG_MULTx: c_int = 0x801b;
const FLAG_CPXj: c_int = 0x8005;
const FLAG_CPXMULT: c_int = 0x8044;
const FLAG_SSIZE8: c_int = 0x8018;
const FLAG_2TO10: c_int = 0x803D;

const TO_CL_DROP: u8 = 6;
const JM_CLRDROP_TIMER: u32 = if (dmcp_build) 900 else 500; // defines.h: DMCP 900 / host 500
const TMR_RUNNING: u8 = 2;

const REGISTER_X: calcRegister_t = 100;
const REGISTER_Y: calcRegister_t = 101;
const REGISTER_T: calcRegister_t = 103;
const REGISTER_D: calcRegister_t = 107;
const REGISTER_W: calcRegister_t = 125;
const REGISTER_K: calcRegister_t = 111;
const REGISTER_M: calcRegister_t = 112;
const ITM_REG_X: i32 = 527;
const ITM_REG_M: i32 = 2336;
const TEMP_REGISTER_1: calcRegister_t = 135;
const ERR_REGISTER_LINE: calcRegister_t = 102;
const NIM_REGISTER_LINE: calcRegister_t = 100;

const FIRST_LOCAL_REGISTER: u16 = 7000;
const LAST_LOCAL_REGISTER: u16 = 7098;
const FIRST_NAMED_VARIABLE: u16 = 256;
const LAST_NAMED_VARIABLE: u16 = 1999;
// defines.h: RESERVED_VARIABLE_ACC. Was 2026, which is
// where the five RESERVED_VARIABLE_SPARE placeholders start.
const FIRST_NAMED_RESERVED_VARIABLE: u16 = 2031;
const FIRST_RESERVED_VARIABLE: u16 = 2000;
const LAST_RESERVED_VARIABLE: u16 = 2047;

const FIRST_LABEL: i32 = 2200;
const LAST_LABEL: i32 = 6999;
const LAST_LOCAL_LABEL: i32 = 123;
const LAST_UC_LOCAL_LABEL: i32 = 111;
const FIRST_LC_LOCAL_LABEL: i32 = 112;

const FLAG_X: i32 = 100;
const FLAG_K: i32 = 111;
const FLAG_M: i32 = 211;
const FLAG_W: i32 = 224;
const FIRST_LOCAL_FLAG: i32 = 112;
const LAST_LOCAL_FLAG: i32 = 143;
const SFL_TDM24: i32 = 463;
const SFL_MONIT: i32 = 2251;

const ITM_LBL: i32 = 1;
const ITM_PRINTERALPHA: i16 = 2682;
const ITM_XEQ: i32 = 3;
const ITM_OPEN_MENU: i32 = 2405;
const ITM_MENU: i32 = 1520;
const ITM_PROMPT: u16 = 2020;
const ITM_INPUT: u16 = 43;
const ITM_VIEW: u16 = 101;
const ITM_PRINTERADV: i32 = 1708;
const ITM_PRINTERX: i32 = 1676;
const ITM_BACKSPACE: i32 = 1738;
const ITM_EXIT1: i32 = 1737; // items.h:1786
const MNU_DYNAMIC: i32 = 3052;

const TM_VALUE: u16 = 10001;
const TM_SHUFFLE: u16 = 10008;
const TM_LABEL: u16 = 10009;
const TM_LBLONLY: u16 = 10018;
const TM_FLAGR: u16 = 10004;
const TM_FLAGW: u16 = 10005;
const TM_CMP: u16 = 10022; // defines.h: 10022 (matches comparison items' .param=10022); was 10021 (=TM_STRING) -> interactive comparisons broke

const TAM_MAX_MASK: u16 = 0x3fff;
const PTP_STATUS: u16 = 0x1e00;
const PTP_NONE: u16 = 0;

const TI_FALSE: u8 = 12;
const TI_TRUE: u8 = 13;
const TI_PRINT_COMPLETE: u8 = 136;

const CM_NORMAL: u8 = 0;
const CM_AIM: u8 = 1;
const CM_MIM: u8 = 12;
const CM_NO_UNDO: u8 = 16;
const DF_ALL: u8 = 0;
const DF_FIX: u8 = 1;
const DF_SCI: u8 = 2;
const DF_ENG: u8 = 3;
const DF_UN: u8 = 5;

const PGM_RUNNING: u8 = 1;
const PGM_SINGLE_STEP: u8 = 6;
const PGM_WAITING: u8 = 2;

const PROFF: u16 = 0;
const PRON: u16 = 1;
const MAN: u16 = 0;
const NORM: u16 = 1;
const TRACE: u16 = 2;
const STRACE: u16 = 3;

const PRINT_BYTE: c_int = 0;
const PRINT_CHAR: c_int = 1;
const PRINT_TAB: c_int = 2;
const PRINT_ALPHA: c_int = 3;
const PRINT_ALPHA_JUST: c_int = 5;

const LINE_FULL: print_area_t = 0;
const LINE_LEFT: print_area_t = 1;
const LINE_RIGHT: print_area_t = 2;
const LINE_NOLF: print_area_t = 3;
const LINE_ASIS: print_area_t = 4;

const PMODE_DEFAULT: print_modes_t = 0;
const PMODE_GRAPHICS: print_modes_t = 1;
const PMODE_SMALLGRAPHICS: print_modes_t = 2;

const PRINTER_HP: print_modes_t = 0;
const PRINTER_MARTEL: print_modes_t = 1;

const PRN_ALL: u16 = 0;
const PRN_STK: u16 = 1;
const PRN_REGS: u16 = 2;
const PRN_GLOBALr: u16 = 3;
const PRN_LOCALr: u16 = 4;
const PRN_NAMEDr: u16 = 5;
const PRN_Xr: u16 = 6;
const PRN_XYr: u16 = 7;
const PRN_TMP: u16 = 8;

const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtTime: u32 = 3;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const dtShortInteger: u32 = 8;

const amNone: u32 = 5;
const amRadian: u32 = 0;
const amAngleMask: u32 = 15;
const amPolar: u32 = 16;

const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const ERROR_MATRIX_MISMATCH: u8 = 21;
const ERROR_NO_SUMMATION_DATA: u8 = 28;
const ERROR_PRINTING_DISABLED: u8 = 63;

const NOPARAM: u16 = 9876;
const ONELINE: bool_t = true;
const PROG: bool_t = false;
const LIST: bool_t = true;
const CMP_NAME: i32 = 3;

const DEC_ROUND_DOWN: c_int = 5;
const PRINT_GRA_LN: c_int = 1;

// STD_* byte sequences (fonts.h, verified via C probe).
const STD_MEASURED_ANGLE = "\xa2\x21";
const STD_DOT = "\x80\xb7";
fn PRODUCT_SIGN() [*c]const u8 {
    return if (getSystemFlag(FLAG_MULTx)) STD_CROSS else STD_DOT;
}
const STD_CROSS = "\x80\xd7";
const STD_DEGREE = "\x80\xb0";
const STD_SUP_MINUS = "\xa1\x6b";
const STD_SUP_0 = "\xa1\x60";
const STD_SUP_9 = "\xa1\x69";
const STD_SUP_pir = "\xac\x66";
const STD_SUP_pi = "\xac\x65";
const STD_BLACK_RIGHTSMALLTRIANGLE = "\xa5\xb8";
const STD_LEFT_SINGLE_QUOTE = "\xa0\x18";
const STD_RIGHT_SINGLE_QUOTE = "\xa0\x19";
const STD_RIGHT_ARROW = "\xa1\x92";

// ---------------------------------------------------------------------------
// Globals (extern var) and print.c file globals
// ---------------------------------------------------------------------------
extern var printerState: printerState_t;
extern var lastFunc: i16;
extern var printerColumn: u16;
extern var printerIconEnabled: bool_t;
extern var tmpString: [*c]u8;
extern var errorMessage: [*c]u8;
extern var aimBuffer: [*c]u8;
extern var currentKeyCode: u8;
extern var calcMode: u8;
extern var programRunStop: u8;
extern var lastErrorCode: u8;
extern var temporaryInformation: u8;
extern var currentAngularMode: c_int;
extern var temporaryFlagPolar: bool_t;
extern var shortIntegerMask: u64;
extern var numberOfNamedVariables: u16;
extern var numberOfPrograms: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingRight: u8;
extern var displayFormat: u8;
extern var displayFormatDigits: u8;
extern var currentUserMenu: u16;
extern var dynamicMenuItem: i16;
extern var programListEnd: bool_t;
extern var lastProgramListEnd: bool_t;
extern var firstDisplayedLocalStepNumber: u16;
extern var currentLocalStepNumber: u16;
extern var firstDisplayedStep: [*c]u8;

extern var statisticalSumsPointer: [*c]real_t;
extern var beginOfProgramMemory: [*c]u8;
extern var currentStep: [*c]u8;
extern var allNamedVariables: [*c]namedVariableHeader_t;
extern var labelList: [*c]align(4) labelList_t;
extern var userMenus: [*c]userMenu_t;
extern var programmableMenu: programmableMenu_t;
extern var currentSubroutineLevelData: [*c]subroutineLevelHeader_t;
extern var tam: tamState_t;

extern var ctxtReal34: realContext_t;
extern var ctxtReal39: realContext_t;

// const34_0 is a pointer into the shared `constants` blob (constantPointers.h).
const const34_0 = abi.constants.q16200;

extern const standardFont: font_t;

// C ARRAY symbols: bind by address with @extern (not pointer-typed extern).
const indexOfItems = @extern([*]const item_t, .{ .name = "indexOfItems" });

// The indexOfItems name fields up to their NUL, for std.fmt {s}.
fn itemSoftName(idx: usize) []const u8 {
    return std.mem.sliceTo(&indexOfItems[idx].itemSoftmenuName, 0);
}
fn itemCatName(idx: usize) []const u8 {
    return std.mem.sliceTo(&indexOfItems[idx].itemCatalogName, 0);
}
const allReservedVariables = @extern([*c]const reservedVariableHeader_t, .{ .name = "allReservedVariables" });
const baseDigits = @extern([*c]const u8, .{ .name = "baseDigits" });
const shuffleReg = @extern([*c]const u8, .{ .name = "shuffleReg" });
const registerFlagLetters = @extern([*c]const u8, .{ .name = "registerFlagLetters" });
const printerFont8 = @extern(*const printerFont_t, .{ .name = "printerFont8" });
const martelFont24 = @extern(*const martelFont24_t, .{ .name = "martelFont24" });
const glyphNotFound = @extern(*glyph_t, .{ .name = "glyphNotFound" });

// tamState_t: only mode/indirect/value/value0 are read; full layout for ABI.
const tamState_t = abi.TamState;
// Function externs (linkable everywhere)
// ---------------------------------------------------------------------------

extern fn getSystemFlag(sf: c_int) bool_t;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn setSystemFlagChanged(sf: i32) void;
extern fn fnSetFlag(flag: u16) void;
extern fn fnClearFlag(flag: u16) void;

extern fn resetShiftState() void;
extern fn clearKeyBuffer() void;

extern var screenUpdatingMode: u8;
extern var screenHoldsDrawnPixels: bool_t;
const SCRUPD_MANUAL_STATUSBAR: u8 = 0x01;

extern fn fnTimerStart(nr: u8, param: u16, time: u32) void;

extern fn sendByteIR(byte: u8) void;
extern fn getLineDelay() u32;
extern fn setLineDelay(delay: u16) void;

extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) ?*align(4) anyopaque;
extern fn getRegisterTag(regist: calcRegister_t) u32;

extern fn linkToComplexMatrixRegister(regist: calcRegister_t, linkedMatrix: *complex34Matrix_t) void;

extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegParam(f: ?*bool_t, s: *u16, n: *u16, d: ?*u16) u8;
extern fn findNamedVariable(variableName: [*c]const u8) calcRegister_t;

extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn longIntegerToAllocatedString(lgInt: *const mpz_struct, str: [*c]u8, strLen: i32) void;

// isAtEndOfProgram is a static inline in manage.h: frontier_manage.checkOpCodeOfStep(step, ITM_END).
const ITM_END: u16 = 1458;
fn isAtEndOfProgram(step: [*c]const u8) bool_t {
    return frontier_manage.checkOpCodeOfStep(step, ITM_END);
}

// owned by other owners. Extern, NOT re-exported.

// real34 / decimal helpers. int32ToReal34 / real34ToString / real34IsZero are
// decQuad* macros in C; bind the underlying decQuad symbols and wrap.
extern fn real34CompareLessThan(number1: *const real34_t, number2: *const real34_t) bool_t;
extern fn real34CompareLessEqual(number1: *const real34_t, number2: *const real34_t) bool_t;
extern fn decQuadFromInt32(dq: *real34_t, v: i32) *real34_t;
extern fn decQuadToString(dq: *const real34_t, str: [*c]u8) [*c]u8;
extern fn decQuadIsZero(dq: *const real34_t) u32;
fn int32ToReal34(source: i32, destination: *real34_t) void {
    _ = decQuadFromInt32(destination, source);
}
fn real34ToString(source: *const real34_t, destination: [*c]u8) [*c]u8 {
    return decQuadToString(source, destination);
}
fn real34IsZero(source: *const real34_t) u32 {
    return decQuadIsZero(source);
}

extern fn realRectangularToPolar(z: *const cplx_t, magnitude: *real_t, theta: *real_t, realContext: *realContext_t) void;
const cplx_t = abi.Complex;
const testsuite_build: bool = frontier_build_options.is_testsuite_build;

// decQuad / decimal128 (behind real34 macros)
extern fn decimal128ToNumber(src: *const real34_t, dst: *real_t) *real_t;
extern fn decimal128FromNumber(dst: *real34_t, src: *const real_t, ctx: *realContext_t) *real34_t;
extern fn decQuadReduce(r: *real34_t, op: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadToInt32(src: *const real34_t, ctx: *realContext_t, mode: c_int) i32;

// GMP (for _getUnicodeValue)
extern fn __gmpz_init(p: *mpz_struct) void;
extern fn __gmpz_clear(p: *mpz_struct) void;
extern fn __gmpz_get_ui(p: *const mpz_struct) c_ulong;
extern fn __gmpz_cmp_ui(p: *const mpz_struct, v: c_ulong) c_int;
extern fn __gmpz_set_si(p: *mpz_struct, v: c_long) void;

const complex34Copy = abi.complex34Copy;

// libc
extern fn strlen(s: [*c]const u8) usize;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
// The unit engine; reached only under option_unit_algebra.
extern fn unitDisplayMovePrefix(number: [*:0]u8, blob: *abi.units.UnitBlob) bool;
extern fn unitToAsciiString(blob: *const abi.units.UnitBlob, out: [*]u8) void;
extern fn memmove(dst: ?*anyopaque, src: ?*const anyopaque, n: usize) ?*anyopaque;
extern fn memset(dst: ?*anyopaque, c: c_int, n: usize) ?*anyopaque;

extern fn sprintf(buf: [*c]u8, fmt: [*:0]const u8, ...) c_int;
extern fn snprintf(buf: [*c]u8, size: usize, fmt: [*:0]const u8, ...) c_int;
extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn fflush(f: ?*anyopaque) c_int;

// ---------------------------------------------------------------------------
// real34 macro reproductions
// ---------------------------------------------------------------------------
const reg34 = abi.registerReal34Aligned;
fn regBytes(reg: calcRegister_t) [*c]u8 {
    return abi.registerBytes(reg);
}
const regImag34 = abi.registerImag34;
fn regString(reg: calcRegister_t) [*c]u8 {
    return regBytes(reg) + STR_LGINT_HEADER_SIZE;
}
const regShortInt = abi.registerShortIntegerAligned;
const regMatrixHeader = abi.registerMatrixHeaderAligned;
fn regReal34MatrixElems(reg: calcRegister_t) [*c]real34_t {
    return abi.registerReal34MatrixElements(reg);
}
fn varReal34(p: *const complex34_t) *const real34_t {
    return &p.real;
}
fn varImag34(p: *const complex34_t) *const real34_t {
    return &p.imag;
}
fn real34Copy(source: *const real34_t, destination: *real34_t) void {
    destination.* = source.*;
}
fn real34ToReal(source: *const real34_t, destination: *real_t) void {
    _ = decimal128ToNumber(source, destination);
}
fn realToReal34(source: *const real_t, destination: *real34_t) void {
    _ = decimal128FromNumber(destination, source, &ctxtReal34);
}
fn real34Reduce(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadReduce(res, operand, &ctxtReal34);
}
fn real34ToInt32(source: *const real34_t) i32 {
    return decQuadToInt32(source, &ctxtReal34, DEC_ROUND_DOWN);
}
fn getComplexRegisterAngularMode(reg: calcRegister_t) u16 {
    return @intCast(getRegisterTag(reg) & amAngleMask);
}
fn getComplexRegisterPolarMode(reg: calcRegister_t) u16 {
    return @intCast(getRegisterTag(reg) & amPolar);
}
fn getRegisterAngularMode(reg: calcRegister_t) u32 {
    return getRegisterTag(reg) & amAngleMask;
}
fn getRegisterShortIntegerBase(reg: calcRegister_t) u32 {
    return getRegisterTag(reg);
}
fn longIntegerInit(op: *mpz_struct) void {
    __gmpz_init(op);
}
fn longIntegerFree(op: *mpz_struct) void {
    __gmpz_clear(op);
}
fn longIntegerToUInt32(op: *const mpz_struct) u32 {
    return @truncate(__gmpz_get_ui(op));
}
fn longIntegerCompareUInt(op: *const mpz_struct, v: u32) i32 {
    return __gmpz_cmp_ui(op, v);
}
fn stringByteLength(s: [*c]const u8) i32 {
    return @intCast(strlen(s));
}
fn currentNumberOfLocalRegisters() u8 {
    return currentSubroutineLevelData[0].numberOfLocalRegisters;
}
inline fn cMax(comptime T: type, a: T, b: T) T {
    return if (a > b) a else b;
}
// The EXTRA_INFO_ON_CALC_ERROR console hints of print.c. They go to the popup
// body directly, as in the sibling print owners, and the errorMessage and
// tmpString formatting that builds them sits under the same test.
fn extraInfoHint(where: [*:0]const u8, hint1: ?[*:0]const u8, hint2: ?[*:0]const u8, hint3: ?[*:0]const u8) void {
    if (comptime extra_info) {
        frontier_error.moreInfoOnErrorImpl(where, hint1, hint2, hint3);
    }
}

// NUMBER_OF_DISPLAY_REAL_CONTEXT_DIGITS and SHOWMODE macros.
fn numberOfDisplayRealContextDigits() i32 {
    if (displayFormat == DF_ALL or getSystemFlag(FLAG_2TO10)) {
        return NUMBER_OF_DISPLAY_DIGITS + 1;
    }
    return @as(i32, displayFormatDigits) + 2;
}
const showMode = frontier_screen.showModeActive;

// ---------------------------------------------------------------------------
// DMCP buzzer and key helpers over the ROM function table (firmware only).
// ---------------------------------------------------------------------------
// beep(freq, len) macro (DMCP-only), defines.h.
//
// The macro has two forms, selected by OUT_VOL_MAX -- "sound output raises the
// volume to 11 and puts the user's setting back afterwards". defines.h defines
// OUT_VOL_MAX and then #undef's it on the very next line, unconditionally, so
// the !OUT_VOL_MAX form is the one every build actually compiles: sound at the
// user's own volume, and do nothing at all when FLAG_QUIET is set.
//
// This owner had the other behaviour, and a third one at that: it raised the
// volume to 11 without ever restoring it (the OUT_VOL_MAX form at least saves
// and puts back getBeepVolume()), and it ignored FLAG_QUIET. So a single beep
// left the calculator permanently loud, and beeped through the quiet flag.
pub fn beep(frequence: u32, length: u32) void {
    if (getSystemFlag(FLAG_QUIET)) {
        return;
    }
    rom.start_buzzer_freq(frequence * 1000);
    rom.sys_delay(length);
    rom.stop_buzzer();
}

// ===========================================================================
// IR_PRINTING-gated body. Everything from charMap() to _getUnicodeValue() is
// only present when ir_printing is true; otherwise print.c's `#else` stubs
// (reproduced near the bottom) provide the public symbols.
// ===========================================================================

// Alias table for instruction names (TO_QSPI const).
const ITM_XexY: u16 = 36;
const ITM_SQUARE: u16 = 58;
const ITM_CUBE: u16 = 59;
const ITM_YX: u16 = 60;
const ITM_SQUAREROOTX: u16 = 61;
const ITM_CUBEROOT: u16 = 62;
const ITM_XTHROOT: u16 = 63;
const ITM_2X: u16 = 64;
const ITM_EXP: u16 = 65;
const ITM_10x: u16 = 67;
const ITM_Xex: u16 = 127;
const ITM_ex: u16 = 981;
const ITM_M_RR: u16 = 1539;
const ITM_REexIM: u16 = 1570;
const ITM_EX1: u16 = 1575;
const ITM_Tex: u16 = 1625;
const ITM_Yex: u16 = 1650;
const ITM_Zex: u16 = 1651;
const ITM_M1X: u16 = 1679;
const ITM_SHUFFLE: u16 = 1694;
const ITM_RS: u16 = 1725;
const ITM_SQRT1PX2: u16 = 1794;
const ITM_EE_EXP_TH: u16 = 1816;
const LAST_ITEM: u16 = 3616;

const STD_SQUARE_ROOT = "\xa2\x1a";
const STD_SUP_3 = "\xa1\x63";
const STD_SUP_x = "\xa4\x99";
const STD_SUP_2 = "\xa1\x62";

fn alias(comptime item: u16, comptime name: []const u8) nameAlias_t {
    var row = nameAlias_t{ .item = item, .name = @splat(0) };
    @memcpy(row.name[0..name.len], name);
    return row;
}

const NamesAlias = [_]nameAlias_t{
    alias(ITM_XexY, "x<>y"),
    alias(ITM_SQUARE, "x^2"),
    alias(ITM_CUBE, "x^3"),
    alias(ITM_YX, "y^x"),
    alias(ITM_SQUAREROOTX, STD_SQUARE_ROOT ++ "x"),
    alias(ITM_CUBEROOT, STD_SUP_3 ++ STD_SQUARE_ROOT ++ "x"),
    alias(ITM_XTHROOT, STD_SUP_x ++ STD_SQUARE_ROOT ++ "y"),
    alias(ITM_2X, "2^x"),
    alias(ITM_EXP, "e^x"),
    alias(ITM_10x, "10^x"),
    alias(ITM_Xex, "x<>"),
    alias(ITM_ex, "<>"),
    alias(ITM_M_RR, "M.R<>R"),
    alias(ITM_REexIM, "Re<>Im"),
    alias(ITM_EX1, "e^x-1"),
    alias(ITM_Tex, "t<>"),
    alias(ITM_Yex, "y<>"),
    alias(ITM_Zex, "z<>"),
    alias(ITM_M1X, "(-1)^x"),
    alias(ITM_SHUFFLE, "<>"),
    alias(ITM_RS, "RUN"),
    alias(ITM_SQRT1PX2, STD_SQUARE_ROOT ++ "(1+x^2)"),
    alias(ITM_EE_EXP_TH, "e^ix"),
    alias(LAST_ITEM, ""),
};

// HP-82240 Roman-8 to Unicode table (TO_QSPI const uint16_t[256]). The
// simulator's print-out window reads it to put each printed character in its
// text copy.
const hp82240CharMap = [256]u16{
    0x0000, 0x0000, 0x0000, 0x0000, 0x2404, 0x0000, 0x0000, 0x0000,
    0x0000, 0x0000, 0x240A, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000,
    0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000,
    0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000,
    0x0020, 0x0021, 0x0022, 0x0023, 0x0024, 0x0025, 0x0026, 0x0027,
    0x0028, 0x0029, 0x002A, 0x002B, 0x002C, 0x002D, 0x002E, 0x002F,
    0x0030, 0x0031, 0x0032, 0x0033, 0x0034, 0x0035, 0x0036, 0x0037,
    0x0038, 0x0039, 0x003A, 0x003B, 0x003C, 0x003D, 0x003E, 0x003F,
    0x0040, 0x0041, 0x0042, 0x0043, 0x0044, 0x0045, 0x0046, 0x0047,
    0x0048, 0x0049, 0x004A, 0x004B, 0x004C, 0x004D, 0x004E, 0x004F,
    0x0050, 0x0051, 0x0052, 0x0053, 0x0054, 0x0055, 0x0056, 0x0057,
    0x0058, 0x0059, 0x005A, 0x005B, 0x005C, 0x005D, 0x005E, 0x005F,
    0x2019, 0x0061, 0x0062, 0x0063, 0x0064, 0x0065, 0x0066, 0x0067,
    0x0068, 0x0069, 0x006A, 0x006B, 0x006C, 0x006D, 0x006E, 0x006F,
    0x0070, 0x0071, 0x0072, 0x0073, 0x0074, 0x0075, 0x0076, 0x0077,
    0x0078, 0x0079, 0x007A, 0x007B, 0x007C, 0x007D, 0x007E, 0x0000,
    0x00A0, 0x00F7, 0x00D7, 0x221A, 0x222B, 0x2211, 0x25B8, 0x03C0,
    0x2202, 0x2264, 0x2265, 0x2260, 0x03B1, 0x2192, 0x2190, 0x03BC,
    0x240A, 0x00B0, 0x00AB, 0x00BB, 0x22A2, 0x2081, 0x2082, 0x2162,
    0x2163, 0x24A4, 0x24A5, 0x0000, 0x248A, 0x248B, 0x248C, 0x248F,
    0x2221, 0x00C0, 0x00C2, 0x00C8, 0x00CA, 0x00CB, 0x00CE, 0x00CF,
    0x00B4, 0x0060, 0x005E, 0x00A8, 0x02DC, 0x00D9, 0x00FB, 0x20A4,
    0x00AF, 0x00DD, 0x00FD, 0x00B0, 0x00C7, 0x00E7, 0x00D1, 0x00F1,
    0x00A1, 0x00BF, 0x00A4, 0x00A3, 0x00A5, 0x00A7, 0x0192, 0x00A2,
    0x00E2, 0x00EA, 0x00F4, 0x00FB, 0x00E1, 0x00E9, 0x00F3, 0x00FA,
    0x00E0, 0x00E8, 0x00F2, 0x00F9, 0x00E4, 0x00EB, 0x00F6, 0x00FC,
    0x00C5, 0x00EE, 0x00D8, 0x00C6, 0x00E5, 0x00ED, 0x00F8, 0x00E6,
    0x00C4, 0x00EC, 0x00D6, 0x00DC, 0x00C9, 0x00EF, 0x00DF, 0x00D4,
    0x00C1, 0x00C3, 0x00E3, 0x00D0, 0x00F0, 0x00CD, 0x00CC, 0x00D3,
    0x00D2, 0x00D5, 0x00F5, 0x0160, 0x0161, 0x00DA, 0x0178, 0x00FF,
    0x00DE, 0x00FE, 0x00B7, 0x00B5, 0x00B6, 0x00BE, 0x00AD, 0x00BC,
    0x00BD, 0x00AA, 0x00BA, 0x00AB, 0x25AE, 0x00BB, 0x00B1, 0x0000,
};

// ---------------------------------------------------------------------------
// IR helpers (file static & public). All compiled only when ir_printing.
// ---------------------------------------------------------------------------
fn charMap(charCode: u16) u8 {
    return printer_char_map.charMap(&hp82240CharMap, lastFunc == ITM_PRINTERALPHA, charCode);
}

// Thin wrappers: hand the font's flexible glyph array to the pure binary search
// in printer_glyph_search (std+abi, tested).
fn findPrinterGlyph(font: *const printerFont_t, charCode: u16) i16 {
    const glyphs: [*]const glyphPrinter_t = &font.glyphs;
    return printer_glyph_search.findPrinterGlyph(glyphs, font.numberOfGlyphs, charCode);
}

fn findMartelGlyph(font: *const martelFont24_t, charCode: u16) u16 {
    const glyphs: [*]const glyphMartelPrinter_t = &font.glyphs;
    return printer_glyph_search.findMartelGlyph(glyphs, font.numberOfGlyphs, charCode);
}

var printExitPressed: bool = false; // EXIT taken at a line advance

fn _exitKeyPressed() bool_t {
    if (printExitPressed) {
        printExitPressed = false;
        return true;
    }
    const key: c_int = frontier_addons.C47PopKeyNoBuffer(@intFromBool(!(DISPLAY_WAIT_FOR_RELEASE != 0))) + 1;
    if (key == 36 or key == 33) { // R/S or EXIT
        _ = rom.key_pop();
        clearKeyBuffer();
        return true;
    } else {
        rom.key_pop_all();
        clearKeyBuffer();
        return false;
    }
}

fn setPrinterSBI(status: bool_t) void {
    printerIconEnabled = status;
    setSystemFlagChanged(SETTING_PRINTERICON);
    frontier_status_bar.refreshStatusBar();
}
const SETTING_PRINTERICON: i32 = 134; // defines.h:935 0x86 (was 130; status bar reads 134)

fn prepareNewLine() void {
    if (comptime dmcp_build) {
        var i: c_int = 0;
        clearSystemFlag(FLAG_PRTACT);
        rom.printer_advance_buf(PRINT_GRA_LN);
        while (rom.printer_busy_for(PRINT_GRA_LN) != 0 and i < 50) {
            rom.sys_timer_start(0, 100);
            rom.sys_sleep();
            rom.sys_timer_disable(0);
            i += 1;
        }
        setSystemFlag(@intCast(FLAG_PRTACT));
    }
}

fn printIR(c: u8) void {
    const mode = printerState.print_mode;
    if (c == '\n' and (mode == PMODE_GRAPHICS or mode == PMODE_SMALLGRAPHICS)) {
        sendByteIR(0x04);
    } else {
        sendByteIR(c);
    }
    if (frontier_timer.fnTimerGetStatus(TO_CL_DROP) == TMR_RUNNING) {
        fnTimerStart(TO_CL_DROP, TO_CL_DROP, JM_CLRDROP_TIMER);
    }
}

fn printAdvance(nlMode: u8) void {
    printerColumn = 0;
    printIR(if (nlMode != 0) 0x04 else '\n');
    if (printerState.print_blank_line != 0) {
        printIR(if (nlMode != 0) 0x04 else '\n');
    }
    prepareNewLine();
    if (_exitKeyPressed()) { // once per paper line
        printExitPressed = true;
    }
}

fn advanceIfTrace() void {
    if (printerColumn != 0 and getSystemFlag(FLAG_TRACE)) {
        printAdvance(0);
    }
}

fn printTabImpl(col: u16) void {
    if (printerColumn > col) {
        printAdvance(0);
    }
    if (printerColumn < col) {
        var i: u16 = (col - printerColumn) % 7;
        if (i == 0 and printerColumn == 0 and col > 6) {
            i = 7;
        }
        printerColumn += i;
        if (i != 0) {
            sendByteIR(27);
            sendByteIR(@intCast(i));
            while (i != 0) {
                i -= 1;
                sendByteIR(0);
            }
        }
        var j: u16 = (col - printerColumn) / 7;
        while (j != 0) {
            j -= 1;
            sendByteIR(' ');
        }
        printerColumn = col;
    }
}

fn printGraphic(glen_in: u8, graphic_in: [*c]const u8) void {
    var glen = glen_in;
    var graphic = graphic_in;
    if (glen > 0) {
        sendByteIR(27);
        sendByteIR(glen);
        while (glen != 0) {
            glen -= 1;
            sendByteIR(graphic[0]);
            graphic += 1;
        }
    }
}

fn printGraphic8(glen_in: u8, graphic_in: [*c]const u8) void {
    var glen = glen_in;
    var graphic = graphic_in;
    const len: u8 = glen +% (if ((printerColumn == 0) or (printerColumn >= 160)) @as(u8, 1) else @as(u8, 2));
    if (glen > 0) {
        sendByteIR(27);
        sendByteIR(len);
        if (printerColumn != 0) {
            sendByteIR(0);
        }
        while (glen != 0) {
            glen -= 1;
            sendByteIR(graphic[0]);
            graphic += 1;
        }
        if (printerColumn < 160) {
            sendByteIR(0);
        }
        printerColumn += len;
    }
}

fn printGraphic24(glen_in: u8, graphic_in: [*c]const u8) void {
    var glen = glen_in;
    var graphic = graphic_in;
    if (glen > 0) {
        printerColumn += glen;
        sendByteIR(27);
        sendByteIR(0);
        sendByteIR(42);
        sendByteIR(33);
        sendByteIR(glen / 3);
        sendByteIR(0);
        while (glen != 0) {
            glen -= 1;
            sendByteIR(graphic[0]);
            graphic += 1;
        }
    }
}

fn printGlyph8(charCode: u16, font: *const printerFont_t) void {
    const glyphId = findPrinterGlyph(font, charCode);
    const glyphs: [*]const glyphPrinter_t = &font.glyphs;
    const glyph = &glyphs[@intCast(glyphId)];
    printGraphic8(5, &glyph.data);
}

fn printMartelGlyph(charCode: u16) void {
    const glyphId = findMartelGlyph(martelFont24, charCode);
    if (glyphId == 255) {
        printGlyph8(charCode, printerFont8);
    } else {
        const glyphs: [*]const glyphMartelPrinter_t = &martelFont24.glyphs;
        const glyph = &glyphs[glyphId];
        printGraphic24(48, &glyph.data);
        printerColumn += 8;
    }
}

fn printGlyph24(charCode: u16, font: *const font_t) void {
    var graphic: [42]u8 = undefined;
    _ = memset(&graphic, 0, 42);
    const glyphId = frontier_fonts.findGlyph(font, charCode);

    var glyph: *const glyph_t = undefined;
    if (glyphId >= 0) {
        glyph = &font.glyphsPtr()[@intCast(glyphId)];
    } else if (glyphId == -1) {
        frontier_fonts.generateNotFoundGlyph(-1, charCode);
        glyph = glyphNotFound;
    } else if (glyphId == -2) {
        frontier_fonts.generateNotFoundGlyph(-2, charCode);
        glyph = glyphNotFound;
    } else {
        glyph = undefined; // C NULL deref would crash; preserved structurally
    }
    var data: [*c]u8 = glyph.data;

    var byte: u8 = 0;
    var row: u32 = @as(u32, glyph.rowsGlyph) + @as(u32, glyph.rowsBelowGlyph);
    while (row > glyph.rowsBelowGlyph) : (row -= 1) {
        var bit: i32 = 7;
        const row_scaled: u32 = row;
        var col: u32 = 0;
        while (col < glyph.colsGlyph) : (col += 1) {
            if (bit == 7) {
                byte = data[0];
                data += 1;
            }
            const graphic_byte: u32 = col * 3 + (24 - row_scaled) / 8;
            if (byte & 0x80 != 0) {
                graphic[graphic_byte] = graphic[graphic_byte] | (@as(u8, 1) << @intCast((row_scaled - 1) % 8));
            } else {
                graphic[graphic_byte] = graphic[graphic_byte] & ~(@as(u8, 1) << @intCast((row_scaled - 1) % 8));
            }
            byte <<= 1;
            bit -= 1;
            if (bit == -1) {
                bit = 7;
            }
        }
    }
    printGraphic24(42, &graphic);
    printerColumn += 14;
}

fn wrap(width_in: c_int) void {
    var width = width_in;
    if (@as(c_int, printerColumn) + width > PAPER_WIDTH) {
        printAdvance(0);
        if (width == 7) {
            width = 6;
        }
    }
    printerColumn += @intCast(width);
}

fn printLineImpl(buff_in: [*c]const u8, with_lf: c_int) void {
    const mode = printerState.print_mode;
    var graphic: [@intCast(PAPER_WIDTH)]u8 = undefined;
    const glen: u8 = 0;
    var w: u8 = 0;
    var buff = buff_in;

    setPrinterSBI(true);
    printExitPressed = false; // an abort raised by the previous line has been reported by then; this line starts clean

    var c: u8 = buff[0];
    buff += 1;
    while (c != 0) : ({
        c = buff[0];
        buff += 1;
    }) {
        if (printExitPressed) { // EXIT at the last advance: stop before the next glyph
            break;
        }
        w = 0;
        if (mode == PMODE_DEFAULT) {
            if (c == 0o6 and buff[0] == 6) {
                continue;
            }
            if (c & 0x80 != 0) {
                const charCode: u16 = (@as(u16, c) << 8) | buff[0];
                buff += 1;
                c = charMap(charCode);
                if (c == 0) {
                    if (printerState.printer_model == PRINTER_HP) {
                        printGlyph8(charCode, printerFont8);
                    } else if (printerState.printer_model == PRINTER_MARTEL) {
                        printMartelGlyph(charCode);
                    }
                } else {
                    w = if (printerColumn == 0 or printerColumn == 160) 6 else 7;
                    wrap(w);
                    sendByteIR(c);
                }
            } else {
                w = if (printerColumn == 0 or printerColumn == 160) 6 else 7;
                printGraphic(glen, &graphic);
                wrap(w);
                sendByteIR(c);
            }
        }
    }
    printGraphic(glen, &graphic);
    if (with_lf != 0) {
        printAdvance(0);
    }

    setPrinterSBI(false);
}

fn printJustifiedImpl(buff: [*c]const u8) void {
    // One width model for every print mode: upstream's per-mode pixel measurement,
    // the line that read print_mode, is commented out.
    // C computes this in int and narrows on the assignment: an empty name
    // gives -1, which lands as 65535 and the clamp below turns into a no-op.
    var len: u16 = @truncate(@as(u32, @bitCast(frontier_char_string.stringGlyphLength(buff) * 7 - 1)));
    const paperWidth: u16 = @intCast(PAPER_WIDTH);

    const room: i32 = @as(i32, paperWidth) - @as(i32, printerColumn);
    if (@as(i32, len) >= room) {
        len = @truncate(@as(u32, @bitCast(room)));
    }
    if (len > 0) {
        // C subtracts in int and narrows on the call: when the clamp above set
        // len from a negative room, the difference comes back as printerColumn
        // and printTab does nothing.
        printTabImpl(paperWidth -% len);
    }
    printLineImpl(buff, 1);
}

fn printJustifiedLeft(buff: [*c]const u8) void {
    // One width model for every print mode: upstream's per-mode pixel measurement,
    // the line that read print_mode, is commented out.
    // C computes this in int and narrows on the assignment: an empty name
    // gives -1, which lands as 65535 and the clamp below turns into a no-op.
    var len: u16 = @truncate(@as(u32, @bitCast(frontier_char_string.stringGlyphLength(buff) * 7 - 1)));
    const paperWidth: u16 = (@as(u16, @intCast(PAPER_WIDTH)) / 2) - 7;

    const room: i32 = @as(i32, paperWidth) - @as(i32, printerColumn);
    if (@as(i32, len) >= room) {
        len = @truncate(@as(u32, @bitCast(room)));
    }
    if (len > 0) {
        // C subtracts in int and narrows on the call: when the clamp above set
        // len from a negative room, the difference comes back as printerColumn
        // and printTab does nothing.
        printTabImpl(paperWidth -% len);
    }
    printLineImpl(buff, 0);
}

fn _realStringToPrint(realString: [*c]u8, max_len: i16) void {
    const len: u16 = @intCast(strlen(realString));
    var k: u16 = 0;
    if (frontier_char_string.stringGlyphLength(realString) > max_len) {
        var i: u16 = 0;
        while (i < len) : (i += 1) {
            if ((realString[i] == 'e') or (realString[i] == 'E')) {
                const expLen: u16 = len - i;
                const from = realString + i;
                var pos: u16 = 1;
                var j: i32 = 0;
                while (j < @as(i32, max_len) - @as(i32, @intCast(expLen)) - 1) : (j += 1) {
                    pos = @intCast(frontier_char_string.stringNextGlyph(realString, @intCast(pos)));
                }
                const to = realString + pos;
                _ = memmove(to, from, expLen + 1);
                break;
            } else if (realString[i] & 0x80 != 0) {
                i += 1;
            }
            k += 1;
            if (k >= max_len) {
                realString[i + 1] = 0;
                break;
            }
        }
    }
}

// The printer's own digit count, and the two guard digits the polar magnitude and argument take.
const PRINTER_REAL_DIGITS: i16 = 16;
const PRINTER_POLAR_COMPUTE_DIGITS: i32 = PRINTER_REAL_DIGITS + 2;

fn _real34ToPrintString(real34: *const real34_t, amMode: u16, realString: [*c]u8, maxWidth: i16) void {
    const grpGroupingLeftOld = grpGroupingLeft;
    const grpGroupingRightOld = grpGroupingRight;

    grpGroupingLeft = 0;
    grpGroupingRight = 0;
    frontier_display.real34ToDisplayString(real34, amMode, realString, &standardFont, maxWidth, PRINTER_REAL_DIGITS, @intFromBool(true), @intFromBool(false), 1);
    grpGroupingRight = grpGroupingRightOld;
    grpGroupingLeft = grpGroupingLeftOld;
    const len: u16 = @intCast(strlen(realString));

    var j: u16 = 0;
    var i: u16 = 0;
    while (i < len) : (i += 1) {
        switch (realString[i]) {
            0x80 => {
                if (realString[i + 1] == STD_CROSS[1]) {
                    realString[j] = 'E';
                    j += 1;
                    i += 3;
                    if (realString[i + 1] == '+') {
                        i += 1;
                    }
                } else if (realString[i + 1] == STD_DEGREE[1]) {
                    realString[j] = 0x80;
                    j += 1;
                    realString[j] = 0xB0;
                    j += 1;
                    i += 1;
                } else {
                    i += 1;
                }
            },
            0xa0 => {
                if (realString[i + 1] <= 0x0f) {
                    i += 1;
                } else {
                    realString[j] = realString[i];
                    j += 1;
                    realString[j] = realString[i + 1];
                    j += 1;
                    i += 1;
                }
            },
            0xa1 => {
                if (realString[i + 1] == STD_SUP_MINUS[1]) {
                    realString[j] = '-';
                    j += 1;
                    i += 1;
                } else if ((realString[i + 1] >= STD_SUP_0[1]) and (realString[i + 1] <= STD_SUP_9[1])) {
                    realString[j] = realString[i + 1] -% 0x30;
                    j += 1;
                    i += 1;
                } else {
                    i += 1;
                }
            },
            0xac => {
                if ((realString[i + 1] == STD_SUP_pir[1]) and (printerState.printer_model == PRINTER_HP)) {
                    realString[j] = STD_SUP_pi[0];
                    j += 1;
                    realString[j] = STD_SUP_pi[1];
                    j += 1;
                    i += 1;
                } else {
                    realString[j] = realString[i];
                    j += 1;
                    realString[j] = realString[i + 1];
                    j += 1;
                    i += 1;
                }
            },
            0x81, 0x82, 0x83, 0x9d, 0x9e, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa9, 0xab => {
                realString[j] = realString[i];
                j += 1;
                realString[j] = realString[i + 1];
                j += 1;
                i += 1;
            },
            else => {
                realString[j] = realString[i];
                j += 1;
            },
        }
    }
    realString[j] = 0;
}

/// Formats a real for printing with as many digits as fit in max_len characters,
/// rounded. maxWidth is the width given to _real34ToPrintString, in pixels.
fn _real34ToPrintFit(real34: *const real34_t, amMode: u16, realString: [*c]u8, max_len: i16, maxWidth_in: i16) void {
    const savedDisplayFormat = displayFormat;
    const savedDisplayFormatDigits = displayFormatDigits;
    defer {
        displayFormat = savedDisplayFormat;
        displayFormatDigits = savedDisplayFormatDigits;
    }
    var maxWidth = maxWidth_in;

    _real34ToPrintString(real34, amMode, realString, maxWidth);
    while (frontier_char_string.stringGlyphLength(realString) > max_len and (if (displayFormat == DF_ALL) maxWidth > 36 else (displayFormat == DF_FIX or displayFormatDigits > 0))) {
        if (displayFormat == DF_ALL) {
            maxWidth -= 4; // half a digit
        } else if (displayFormatDigits > 0) {
            displayFormatDigits -= 1;
        } else { // the integer part in FIX is longer than max_len
            displayFormat = DF_SCI;
            displayFormatDigits = @intCast(max_len);
        }
        _real34ToPrintString(real34, amMode, realString, maxWidth);
    }
}

/// Fits a complex in a string for printing. Returns the start of its second part: the
/// sign, the imaginary part and its unit, or the angle.
fn _complex34ToPrintString(registReal34: *const real34_t, registImag34: *const real34_t, tagAngle_in: u16, tagPolar: u16, realString: [*c]u8) [*c]u8 {
    const max_len: i16 = 17;
    var z: cplx_t = undefined;
    var real34: real34_t = undefined;
    var imag34: real34_t = undefined;
    var tagAngle = tagAngle_in;
    var polarAt39 = frontier_display.polarDisplayAt39();

    polarFormat: while (true) {
        if (tagPolar != 0) {
            temporaryFlagPolar = true;
            real34ToReal(registReal34, &z.Real);
            real34ToReal(registImag34, &z.Imag);

            var c: realContext_t = ctxtReal39;
            c.digits = if (polarAt39) 39 else PRINTER_POLAR_COMPUTE_DIGITS;
            frontier_display.polarTieStart(@intCast(c.digits));
            realRectangularToPolar(&z, z.mag(), z.arg(), &c); // the argument in radian
            tagAngle = if (tagAngle == amNone) @intCast(currentAngularMode) else tagAngle;
            frontier_conversion_angles.convertAngleFromTo(z.arg(), amRadian, tagAngle, &c);

            if (c.digits == 39) {
                frontier_display.polarRound(z.mag());
                frontier_display.polarRound(z.arg());
            }
            realToReal34(z.mag(), &real34);
            realToReal34(z.arg(), &imag34);
        } else {
            real34Copy(registReal34, &real34);
            real34Copy(registImag34, &imag34);
        }

        // Real part
        _real34ToPrintFit(&real34, @intCast(amNone), realString, max_len, max_len * 9);
        _realStringToPrint(realString, max_len); // Adjust the real part length (same as a standard real)

        // Separator
        const part2 = realString + strlen(realString);
        const unitFirst = getSystemFlag(FLAG_CPXMULT);
        const unit: [*:0]const u8 = if (getSystemFlag(FLAG_CPXj)) "j" else "i";
        if (tagPolar != 0) {
            _ = strcat(realString, STD_MEASURED_ANGLE);
        } else {
            _ = strcat(realString, "+");
            if (unitFirst) {
                _ = strcat(realString, unit);
                _ = strcat(realString, PRODUCT_SIGN());
            }
            tagAngle = @intCast(amNone);
        }

        // Imaginary part
        const imaginaryPart = realString + strlen(realString);
        const imaginaryLength = max_len + @as(i16, @intFromBool(tagPolar != 0));
        _real34ToPrintFit(&imag34, tagAngle, imaginaryPart, imaginaryLength, max_len * 9);
        if (tagPolar != 0 and frontier_display.polarTieEnd()) {
            polarAt39 = true;
            continue :polarFormat;
        }
        _realStringToPrint(imaginaryPart, imaginaryLength); // Adjust the imaginary part length
        if (tagPolar == 0) {
            if (imaginaryPart[0] == '-') { // the minus sign replaces the + sign
                part2[0] = '-';
                _ = memmove(imaginaryPart, imaginaryPart + 1, strlen(imaginaryPart));
            }
            if (!unitFirst) {
                _ = strcat(realString, unit);
            }
        }
        return part2;
    }
}

// The testSuite reads the printer's number formatting through these two; the
// product build has no caller for them and does not carry them.
fn printerReal34ToStringForTest(real34: *const real34_t, realString: [*c]u8, max_len: i16) callconv(.c) void {
    _real34ToPrintFit(real34, @intCast(amNone), realString, max_len, max_len * 9);
    _realStringToPrint(realString, max_len);
}

fn printerComplex34ToStringForTest(real34: *const real34_t, imag34: *const real34_t, tagAngle: u16, tagPolar: u16, realString: [*c]u8) callconv(.c) void {
    _ = _complex34ToPrintString(real34, imag34, tagAngle, tagPolar, realString);
}

comptime {
    if (testsuite_build) {
        @export(&printerReal34ToStringForTest, .{ .name = "printerReal34ToStringForTest" });
        @export(&printerComplex34ToStringForTest, .{ .name = "printerComplex34ToStringForTest" });
    }
}

// A unit value in tmpString for the printer. Under PFX the number's SI letter goes onto
// the unit, as on the stack: 25.0_mm. The unit takes its plain-letter form, because the
// printer has no raised digits.
fn unitValueToPrintString(regist: calcRegister_t, max_len: i16) void {
    var shown = abi.registerUnitBlob(regist).*;
    const savedFormat = displayFormat;
    if (displayFormat == DF_UN and getSystemFlag(FLAG_2TO10)) {
        displayFormat = DF_ENG;
    }
    _real34ToPrintFit(reg34(regist), @intCast(amNone), tmpString, max_len, max_len * 9);
    if (displayFormat == DF_UN and !unitDisplayMovePrefix(tmpString, &shown)) {
        displayFormat = DF_ENG;
        _real34ToPrintFit(reg34(regist), @intCast(amNone), tmpString, max_len, max_len * 9);
    }
    displayFormat = savedFormat;
    _realStringToPrint(tmpString, max_len);
    _ = strcat(tmpString, "_");
    unitToAsciiString(&shown, tmpString + strlen(tmpString));
}

fn printRegImpl(regist: u16, label: [*c]const u8, eq: bool_t, where: print_area_t, prSigma: bool) void {
    var max_len: i16 = if ((where == LINE_FULL) or (where == LINE_NOLF)) 17 else 11;
    if (prSigma) {
        max_len -= 1;
    }

    if (label != null) {
        printLineImpl(label, 0);
        if (eq) {
            printLineImpl("=", 0);
        }
    }

    switch (getRegisterDataType(@bitCast(regist))) {
        dtString => {
            _ = strcpy(tmpString, regString(@bitCast(regist)));
            if (where == LINE_FULL) {
                frontier_char_string.addChrBothSides(34, tmpString);
            }
        },
        dtReal34 => {
            _real34ToPrintFit(reg34(@bitCast(regist)), @intCast(getRegisterAngularMode(@bitCast(regist))), tmpString, max_len, max_len * 9);
            _realStringToPrint(tmpString, max_len);
        },
        dtComplex34 => {
            const tagAngle = getComplexRegisterAngularMode(@bitCast(regist));
            const tagPolar = getComplexRegisterPolarMode(@bitCast(regist));
            const real34 = reg34(@bitCast(regist));
            const imag34 = regImag34(@bitCast(regist));
            _printComplexTmpString(_complex34ToPrintString(real34, imag34, tagAngle, tagPolar, tmpString), label, where);
            return;
        },
        dtReal34Matrix => {
            const matrixHeader = regMatrixHeader(@bitCast(regist));
            var real34 = regReal34MatrixElems(@bitCast(regist));
            var reduced: real34_t = undefined;
            const rows: u16 = matrixHeader.matrixRows;
            const columns: u16 = matrixHeader.matrixColumns;
            abi.fmtBufZ(tmpString[0..2560], "[ {d}x{d} Matrix ]", .{ @as(u32, rows), @as(u32, columns) });
            printJustifiedImpl(tmpString);
            var i: u16 = 1;
            while (i <= rows) : (i += 1) {
                var jj: u16 = 1;
                while (jj <= columns) : (jj += 1) {
                    abi.fmtBufZ(tmpString[0..2560], "{d}:{d}=", .{ @as(u32, i), @as(u32, jj) });
                    printLineImpl(tmpString, 0);
                    real34Reduce(real34, &reduced);
                    real34 += 1;
                    _real34ToPrintFit(&reduced, @intCast(amNone), tmpString, max_len, max_len * 9);
                    _realStringToPrint(tmpString, max_len);
                    printJustifiedImpl(tmpString);
                }
            }
            return;
        },
        dtComplex34Matrix => {
            var cpxMatrix: complex34Matrix_t = undefined;
            const matrix = &cpxMatrix;
            const tagAngle = getComplexRegisterAngularMode(@bitCast(regist));
            const tagPolar = getComplexRegisterPolarMode(@bitCast(regist));
            linkToComplexMatrixRegister(@bitCast(regist), matrix);
            const rows: u16 = matrix.header.matrixRows;
            const cols: u16 = matrix.header.matrixColumns;
            abi.fmtBufZ(tmpString[0..2560], "[ {d}x{d} Cpx Matrix ]", .{ @as(u32, rows), @as(u32, cols) });
            printJustifiedImpl(tmpString);
            var i: u16 = 0;
            while (i < rows) : (i += 1) {
                var jj: u16 = 0;
                while (jj < cols) : (jj += 1) {
                    abi.fmtBufZ(tmpString[0..2560], "{d}:{d}=", .{ @as(u32, i + 1), @as(u32, jj + 1) });
                    printLineImpl(tmpString, 0);
                    const elem: [*c]const complex34_t = matrix.matrixElements.? + (i * cols + jj);
                    const real34 = varReal34(elem);
                    const imag34 = varImag34(elem);
                    _printComplexTmpString(_complex34ToPrintString(real34, imag34, tagAngle, tagPolar, tmpString), "", LINE_FULL);
                }
            }
            return;
        },
        dtShortInteger => {
            var shortInt: u64 = regShortInt(@bitCast(regist)).* & shortIntegerMask;
            const base: i16 = @intCast(getRegisterShortIntegerBase(@bitCast(regist)));
            var n: i16 = @as(i16, @intCast(ERROR_MESSAGE_LENGTH)) - 100;
            abi.fmtCStr(errorMessage + @as(usize, @intCast(n)), "#{d:0>2}", .{@as(u32, @intCast(@as(c_int, base)))});
            n -= 1;
            if (shortInt == 0) {
                errorMessage[@intCast(n)] = '0';
                n -= 1;
            } else {
                while (shortInt != 0) {
                    errorMessage[@intCast(n)] = baseDigits[@intCast(shortInt % @as(u64, @intCast(base)))];
                    n -= 1;
                    shortInt /= @intCast(base);
                }
            }
            n += 1;
            _ = strcpy(tmpString, errorMessage + @as(usize, @intCast(n)));
        },
        else => |dataType| if (option_unit_algebra and dataType == abi.units.dtUnitReal34) {
            unitValueToPrintString(@bitCast(regist), max_len);
        } else {
            frontier_screen_snap.copyRegisterToClipboardString(@bitCast(regist), tmpString, @intFromBool(true));
        },
    }

    _printTmpString(label, where);
}

// Pad the value already built in tmpString and send it to the paper.
pub fn _printTmpString(label: [*c]const u8, where: print_area_t) void {
    if (label == null and (where == LINE_FULL or where == LINE_NOLF)) { // Padding for PRX
        var glen: u16 = @intCast(frontier_char_string.stringGlyphLength(tmpString));
        if ((where == LINE_NOLF) and (glen < 17)) {
            const padding: u16 = 17 - glen;
            printTabImpl(padding * 7 - 1);
        }
        if (glen > 17) {
            glen = glen % 24;
            const padding: u16 = if (glen <= 17) 17 - glen else 24 - (glen - 17);
            var i: u16 = 0;
            while (i < padding) : (i += 1) {
                _ = strcat(tmpString, " "); // pad string to ensure "***" will be right aligned
            }
        }
        if (where == LINE_FULL) {
            _ = strcpy(tmpString + strlen(tmpString), "    ***"); // End line with "    ***" as on the HP-41 and 42
        }
    }

    switch (where) {
        LINE_FULL, LINE_RIGHT => printJustifiedImpl(tmpString),
        LINE_LEFT => printJustifiedLeft(tmpString),
        LINE_NOLF, LINE_ASIS => printLineImpl(tmpString, 0),
        else => printJustifiedImpl(tmpString),
    }
}

/// The number of glyphs after the last digit of a number text: the i or j of an
/// imaginary part, the unit of an angle, a closing radix mark.
fn _glyphsAfterLastDigit(text: [*:0]const u8) i32 {
    var after: i32 = 0;
    var c: usize = 0;
    while (text[c] != 0) : (c += if (text[c] & 0x80 != 0) 2 else 1) {
        after = if (std.ascii.isDigit(text[c])) 0 else after + 1;
    }
    return after;
}

fn printerCharColumn() i32 {
    return @divTrunc(@as(i32, printerColumn) + 1, 7);
}

/// Prints the complex built in tmpString, on two lines where it is longer than the paper
/// line: the real part or the magnitude, then .. and part2. The last digits of the two
/// lines print in one column.
fn _printComplexTmpString(part2: [*c]u8, label: [*c]const u8, where: print_area_t) void {
    const glen = frontier_char_string.stringGlyphLength(tmpString);

    if (where == LINE_RIGHT and printerColumn > 0 and printerCharColumn() + glen >= LINE_LENGTH_HP) { // no room for the value and a space after the left half of the line
        printAdvance(0);
    }
    if (printerCharColumn() + glen <= LINE_LENGTH_HP) {
        _printTmpString(label, where);
        return;
    }

    const rightJustified = where == LINE_FULL or where == LINE_RIGHT;
    const separator = part2[0];
    const secondLength = frontier_char_string.stringGlyphLength(part2);
    const secondEnd = _glyphsAfterLastDigit(part2);
    part2[0] = 0;
    const firstLength = frontier_char_string.stringGlyphLength(tmpString);
    const firstEnd = _glyphsAfterLastDigit(tmpString);
    const endMark = rightJustified and label == null and where == LINE_FULL;
    const endMarkFits = secondLength + 9 <= LINE_LENGTH_HP and firstLength + 7 + secondEnd - firstEnd <= LINE_LENGTH_HP; // 9 for the .. and the end mark
    var shift: i32 = undefined; // the glyphs the first line is short of the column that puts its last digit over the last digit of the second

    if (rightJustified) {
        shift = @as(i32, if (endMark and endMarkFits) 7 else 0) + secondEnd - firstEnd;
        const len = (firstLength + @max(shift, 0)) * 7 - 1;
        if (len < PAPER_WIDTH - @as(i32, printerColumn)) {
            printTabImpl(@intCast(PAPER_WIDTH - len));
        }
        shift = @min(shift, 0);
    } else {
        shift = 2 + secondLength - secondEnd - (printerCharColumn() + firstLength - firstEnd);
        while (shift > 0) : (shift -= 1) {
            printLineImpl(" ", 0);
        }
    }
    printLineImpl(tmpString, 1);
    part2[0] = separator;

    printLineImpl("..", 0);
    if (!rightJustified) {
        while (shift < 0) : (shift += 1) {
            printLineImpl(" ", 0);
        }
        printLineImpl(part2, @intFromBool(where == LINE_LEFT));
        return;
    }
    while (shift < 0) : (shift += 1) {
        _ = strcat(part2, " ");
    }
    if (endMark and endMarkFits) {
        _ = strcat(part2, "    ***");
    }
    printJustifiedImpl(part2);
    if (endMark and !endMarkFits) {
        printJustifiedImpl("***");
    }
}

fn printAlphaImpl(Alpha: [*c]const u8, arg: printArgument_t) void {
    if (!getSystemFlag(FLAG_PRTACT)) return; // RETURN_IF_PRINT_OFF
    advanceIfTrace();
    if (arg == PRINT_ALPHA_JUST) {
        printJustifiedImpl(Alpha);
    } else {
        printLineImpl(Alpha, @intFromBool(arg == PRINT_ALPHA));
    }
}

fn print_lfImpl() void {
    if (!getSystemFlag(FLAG_PRTACT)) return; // RETURN_IF_PRINT_OFF
    advanceIfTrace();
    printAdvance(0);
}

fn cmdPrintImpl(arg: u16, op: printArgument_t) void {
    var buff: [4]u8 = undefined;

    if (!getSystemFlag(FLAG_PRTACT)) {
        if (getSystemFlag(@bitCast(FLAG_PRTEN)) or ((programRunStop != PGM_RUNNING) and (programRunStop != PGM_SINGLE_STEP))) {
            frontier_error.displayCalcErrorMessage(ERROR_PRINTING_DISABLED, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "Printing is disabled", .{});
                extraInfoHint("In function cmdPrint:", errorMessage, null, null);
            }
        }
        return;
    }

    switch (op) {
        PRINT_BYTE => {
            printIR(@intCast(arg & 0xff));
            if (arg == '\n' or arg == 0x04) {
                prepareNewLine();
            }
        },
        PRINT_CHAR => {
            var line: usize = 0;
            if (arg & 0xff00 != 0) {
                buff[line] = @intCast((arg | 0x8000) >> 8);
                line += 1;
            }
            buff[line] = @intCast(arg & 0xff);
            line += 1;
            buff[line] = 0;
            printLineImpl(&buff, 0);
        },
        PRINT_TAB => {
            printTabImpl(arg);
        },
        else => {},
    }
}

fn setPrintMode(mode: u8) void {
    sendByteIR(27);
    sendByteIR(0);
    sendByteIR(33);
    sendByteIR(mode);
}

fn reverse(b_in: u8) u8 {
    var b = b_in;
    b = ((b & 0xF0) >> 4) | ((b & 0x0F) << 4);
    b = ((b & 0xCC) >> 2) | ((b & 0x33) << 2);
    b = ((b & 0xAA) >> 1) | ((b & 0x55) << 1);
    return b;
}

fn printLcd() void {
    var data: u8 = undefined;

    sendByteIR('\n');
    var x: i32 = 16;
    while (x >= 0) : (x -= 1) {
        printerColumn = 0;
        printTabImpl(30);
        sendByteIR(27);
        sendByteIR(0);
        sendByteIR(42);
        sendByteIR(33);
        sendByteIR(242);
        sendByteIR(0);
        sendByteIR(if (x == 16) 0x1f else 0xff);
        sendByteIR(0xff);
        sendByteIR(if (x == 0) 0xf1 else 0xff);
        var y: i32 = SCREEN_HEIGHT - 1;
        while (y >= 0) : (y -= 1) {
            const line_addr = rom.lcd_line_addr(y);
            var i: i16 = 2;
            while (i >= 0) : (i -= 1) {
                const offset: i32 = 3 * x + i;
                if ((offset > 0) and (offset < 50)) {
                    data = ((((~line_addr[@intCast(offset)]) << 4) & 0xf0) | (((~line_addr[@intCast(offset - 1)]) >> 4) & 0x0f));
                } else if (offset == 0) {
                    data = (((~line_addr[@intCast(offset)]) << 4) & 0xf0) | 0x08;
                } else {
                    data = 0x10 | (((~line_addr[@intCast(offset - 1)]) >> 4) & 0x0f);
                }
                sendByteIR(data);
            }
        }
        sendByteIR(if (x == 16) 0x1f else 0xff);
        sendByteIR(0xff);
        sendByteIR(if (x == 0) 0xf1 else 0xff);
        sendByteIR('\n');
        if (_exitKeyPressed()) {
            break;
        }
    }
    setPrintMode(0x00);
    print_lfImpl();
}

/// True when the screen pixel at (x, y) is dark. x counts from the left of the screen, y
/// from the top. Row 0 of lcd_line_addr() is the top row of the screen, bit 0 of byte 0
/// its right pixel, and a dark pixel is a cleared bit.
fn _lcdPixelDark(x: i32, y: i32) bool {
    const pixel: u32 = @intCast(SCREEN_WIDTH - 1 - x);
    return rom.lcd_line_addr(y)[pixel / 8] & (@as(u8, 1) << @intCast(pixel % 8)) == 0;
}

/// Prints the LCD screen on HP 82240 printers in two strips, every screen pixel printed
/// and none merged: the screen is turned a quarter turn clockwise, as printLcd() prints it
/// on Martel printers. The first strip is the screen rows down to the bottom of the
/// register Y line, the second the rows from the register X line to the bottom of the
/// screen, after one blank line. In a strip, every 4 screen rows are printed on 5 dot
/// columns, dot d showing screen row d * 4 / 5 of the strip, and every screen column on
/// one dot row, so a square on the screen is a square on the paper: 165 dot columns for
/// the first strip and 135 for the second. A frame of one dot surrounds each strip outside
/// the screen pixels, on every side except the side where the screen is cut between the two
/// strips: a strip is 402 dot rows, in 51 lines of 8 dot rows, and the first strip with its
/// frame is the 166 dot columns of the paper. The second strip is at the right edge of the
/// paper, so the two strips cut apart and laid side by side, the second at the left, join
/// at the cut with no margin and no frame line between them.
fn _printLcd82240Strips() void {
    const paper = 166;
    const last_dot_row = SCREEN_WIDTH + 1; // dot row 0 and this one are the frame, dot row x + 1 is screen column x

    sendByteIR('\n');
    for ([_]bool{ true, false }) |upper| {
        const first_row: i32 = if (upper) 0 else Y_POSITION_OF_REGISTER_X_LINE;
        const row_count: i32 = if (upper) Y_POSITION_OF_REGISTER_X_LINE else SCREEN_HEIGHT - Y_POSITION_OF_REGISTER_X_LINE;
        const width = @divTrunc(row_count * 5, 4); // dot columns of the screen rows of the strip
        const left = if (upper) 0 else paper - width - 1; // paper column of the strip's left frame or screen dot
        const frame = if (upper) left + width else left; // paper column of the frame on the uncut side
        if (!upper) print_lfImpl(); // a blank line between the strips

        var line: i32 = 0;
        while (line * 8 <= last_dot_row) : (line += 1) {
            var columnDots: [paper]u8 = @splat(0); // bit r: dot row line * 8 + r of each dot column of the paper
            for (0..8) |row| {
                const dotRow = line * 8 + @as(i32, @intCast(row));
                if (dotRow > last_dot_row) break;
                const bit = @as(u8, 1) << @intCast(row);
                columnDots[@intCast(frame)] |= bit;
                var d: i32 = 0;
                while (d < width) : (d += 1) {
                    if (dotRow == 0 or dotRow == last_dot_row or _lcdPixelDark(dotRow - 1, first_row + @divTrunc(d * 4, 5))) {
                        const column = left + @intFromBool(!upper) + width - 1 - d;
                        columnDots[@intCast(column)] |= bit;
                    }
                }
            }

            sendByteIR(27); // Graphics: ESC n, then n dot columns, bit 0 at the top
            sendByteIR(paper);
            for (columnDots) |dots| sendByteIR(dots);
            sendByteIR('\n');
            printerColumn = 0;
            prepareNewLine();
            if (_exitKeyPressed()) {
                print_lfImpl();
                return;
            }
        }
    }
    print_lfImpl();
}

fn _printRegRange(firstRegisterNo: u16, lastRegisterNo: u16) bool_t {
    currentKeyCode = 255;
    if (firstRegisterNo <= lastRegisterNo) {
        var regist: u16 = firstRegisterNo;
        while (regist <= lastRegisterNo) : (regist += 1) {
            print_register.fnP_Regs(regist);
            if (_exitKeyPressed()) {
                return true;
            }
        }
    } else {
        var regist: u16 = firstRegisterNo;
        while (regist >= lastRegisterNo) : (regist -= 1) {
            print_register.fnP_Regs(regist);
            if (_exitKeyPressed()) {
                return true;
            }
            if (regist == 0) break;
        }
    }
    currentKeyCode = 255;
    return false;
}

fn _getRegisterLabel(registerNo: u16, label: [*c]u8) void {
    label[0] = 0;
    if (REGISTER_X <= registerNo and registerNo <= REGISTER_W) {
        label[0] = frontier_screen_snap.letteredRegisterName(@bitCast(registerNo));
        label[1] = 0;
    } else if (registerNo < REGISTER_X) {
        abi.fmtCStr(label, "R{d:0>2}", .{@as(u32, @intCast(@as(c_int, registerNo)))});
    } else if (FIRST_LOCAL_REGISTER <= registerNo and registerNo <= LAST_LOCAL_REGISTER) {
        abi.fmtCStr(label, "R.{d:0>2}", .{@as(u32, @intCast(@as(c_int, registerNo) - FIRST_LOCAL_REGISTER))});
    } else if (FIRST_NAMED_VARIABLE <= registerNo and registerNo <= LAST_NAMED_VARIABLE) {
        abi.fmtCStr(label, "{s}", .{@as([*:0]const u8, @as([*c]u8, &allNamedVariables[registerNo - FIRST_NAMED_VARIABLE].variableName) + 1)});
    } else if (FIRST_NAMED_RESERVED_VARIABLE <= registerNo and registerNo <= LAST_RESERVED_VARIABLE) {
        abi.fmtCStr(label, "{s}", .{@as([*:0]const u8, @as([*c]const u8, &allReservedVariables[registerNo - FIRST_RESERVED_VARIABLE].reservedVariableName) + 1)});
    }
}

fn _getUnicodeValue(regist: calcRegister_t) u16 {
    var value: i32 = 0;

    if (getRegisterDataType(regist) == dtReal34) {
        var maxValue34: real34_t = undefined;
        int32ToReal34(0x8000, &maxValue34);
        if (real34CompareLessThan(reg34(regist), const34_0()) or real34CompareLessEqual(&maxValue34, reg34(regist))) {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                _ = real34ToString(reg34(regist), errorMessage);
                abi.fmtBufZ(tmpString[0..2560], "x {d} = {s}:", .{ @as(i32, regist), std.mem.span(@as([*:0]const u8, errorMessage)) });
                extraInfoHint("In function _getPositionFromRegister:", tmpString, "this value is negative or too big!", null);
            }
            return @bitCast(@as(i16, -1));
        }
        value = real34ToInt32(reg34(regist));
    } else if (getRegisterDataType(regist) == dtLongInteger) {
        var lgInt: longInteger_t = undefined;
        frontier_register_value_conversions.convertLongIntegerRegisterToLongInteger(regist, &lgInt[0]);
        if (longIntegerCompareUInt(&lgInt[0], 0) < 0 or longIntegerCompareUInt(&lgInt[0], 0x8000) >= 0) {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                longIntegerToAllocatedString(&lgInt[0], errorMessage, @intCast(ERROR_MESSAGE_LENGTH));
                abi.fmtBufZ(tmpString[0..2560], "register {d} = {s}:", .{ @as(i32, regist), std.mem.span(@as([*:0]const u8, errorMessage)) });
                extraInfoHint("In function _getPositionFromRegister:", tmpString, "this value is negative or too big!", null);
            }
            longIntegerFree(&lgInt[0]);
            return @bitCast(@as(i16, -1));
        }
        value = @bitCast(longIntegerToUInt32(&lgInt[0]));
        longIntegerFree(&lgInt[0]);
    } else if (getRegisterDataType(regist) == dtShortInteger) {
        var lgInt: longInteger_t = undefined;
        // convertShortIntegerRegisterToLongInteger initialises lgInt; do not double-init (leak).
        frontier_register_value_conversions.convertShortIntegerRegisterToLongInteger(regist, &lgInt[0]);
        value = @bitCast(longIntegerToUInt32(&lgInt[0]));
        longIntegerFree(&lgInt[0]);
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "register {d} is {s}:", .{ @as(i32, regist), std.mem.span(frontier_debug.getRegisterDataTypeName(regist, true, false)) });
            extraInfoHint("In function _getPositionFromRegister:", errorMessage, "not suited for addressing!", null);
        }
        return @bitCast(@as(i16, -1));
    }
    return @intCast(@as(u32, @bitCast(value)) & 0xffff);
}

// ---------------------------------------------------------------------------
// Public (pub export) printing functions, gated on ir_printing.
// On the dead branch print.c's `#else` stubs are reproduced.
// ---------------------------------------------------------------------------
pub export fn printTab(col: u16) callconv(.c) void {
    if (comptime ir_printing) printTabImpl(col);
}
pub export fn printLine(buff: [*c]const u8, with_lf: c_int) callconv(.c) void {
    if (comptime ir_printing) printLineImpl(buff, with_lf);
}
pub export fn printJustified(buff: [*c]const u8) callconv(.c) void {
    if (comptime ir_printing) printJustifiedImpl(buff);
}
pub export fn printReg(regist: u16, label: [*c]const u8, eq: bool_t, where: print_area_t, prSigma: bool) callconv(.c) void {
    if (comptime ir_printing) printRegImpl(regist, label, eq, where, prSigma);
}
pub export fn printAlpha(Alpha: [*c]const u8, arg: printArgument_t) callconv(.c) void {
    if (comptime ir_printing) printAlphaImpl(Alpha, arg);
}
pub export fn print_lf() callconv(.c) void {
    if (comptime ir_printing) print_lfImpl();
}
pub export fn cmdPrint(arg: u16, op: printArgument_t) callconv(.c) void {
    if (comptime ir_printing) cmdPrintImpl(arg, op);
}

pub export fn printTraceErrorFunction(func: i16, errorString: [*c]u8) callconv(.c) void {
    if (comptime !ir_printing) return;
    if ((calcMode != CM_NORMAL) or ((tam.mode != 0) and ((func == ITM_BACKSPACE) or (func == ITM_EXIT1)))) {
        return;
    }
    if (getSystemFlag(FLAG_TRACE) and getSystemFlag(FLAG_PRTACT)) {
        nameAlias(@bitCast(func), tmpString);
        _ = strcat(tmpString, " ");
        _ = strcat(tmpString, errorString);
        printJustifiedImpl(tmpString);
        frontier_tam.leaveTamModeIfEnabled();
        if (comptime !dmcp_build and monitor_irprint) {
            _ = printf("**[DL]** Trace: %s\n", tmpString);
            _ = fflush(null);
        }
    }
}

pub export fn printTraceError(errorString: [*c]u8) callconv(.c) void {
    if (comptime !ir_printing) return;
    if (getSystemFlag(FLAG_TRACE) and getSystemFlag(FLAG_PRTACT)) {
        printLineImpl(errorString, 1);
        if (comptime !dmcp_build and monitor_irprint) {
            _ = printf("**[DL]** Trace: %s\n", errorString);
            _ = fflush(null);
        }
    }
}

pub export fn printTraceX(where: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    if ((getSystemFlag(FLAG_TRACE) or getSystemFlag(@bitCast(FLAG_NORM))) and getSystemFlag(FLAG_PRTACT)) {
        if (getSystemFlag(FLAG_TRACE) and getSystemFlag(@bitCast(FLAG_NORM)) and (where == LINE_FULL)) {
            _ = _printRegRange(@bitCast(if (getSystemFlag(FLAG_SSIZE8)) REGISTER_D else REGISTER_T), @bitCast(REGISTER_X));
            print_lfImpl();
        } else {
            printRegImpl(@bitCast(REGISTER_X), null, false, @intCast(where), false);
        }
        if (comptime !dmcp_build and monitor_irprint) {
            _ = printf("**[DL]** Trace: %s\n", tmpString);
            _ = fflush(null);
        }
    }
}

pub export fn printTraceMatElement(where: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    if (getSystemFlag(FLAG_TRACE) and getSystemFlag(FLAG_PRTACT)) {
        const i: i16 = frontier_matrix_editor.getIRegisterAsInt(true);
        const j: i16 = frontier_matrix_editor.getJRegisterAsInt(true);
        if (getRegisterDataType(matrixIndexReg()) == dtReal34Matrix) {
            var mat: real34Matrix_t = undefined;
            const matrix = &mat;
            frontier_register_value_conversions.convertReal34MatrixRegisterToReal34Matrix(matrixIndexReg(), &mat);
            _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, amNone);
            real34Copy(&matrix.matrixElements.?[@as(usize, @intCast(i)) * matrix.header.matrixColumns + @as(usize, @intCast(j))], reg34(TEMP_REGISTER_1));
        } else {
            var mat: complex34Matrix_t = undefined;
            const matrix = &mat;
            frontier_register_value_conversions.convertComplex34MatrixRegisterToComplex34Matrix(matrixIndexReg(), &mat);
            _ = reallocateRegister(TEMP_REGISTER_1, dtComplex34, 0, amNone);
            complex34Copy(&matrix.matrixElements.?[@as(usize, @intCast(i)) * matrix.header.matrixColumns + @as(usize, @intCast(j))], abi.registerComplex34(TEMP_REGISTER_1));
        }
        printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, @intCast(where), false);
        if (comptime !dmcp_build and monitor_irprint) {
            _ = printf("**[DL]** printTraceMatElement where %d Trace: %s\n", @as(c_int, @intCast(where)), tmpString);
            _ = fflush(null);
        }
    }
}
extern var matrixIndex: u16;
fn matrixIndexReg() calcRegister_t {
    return @bitCast(matrixIndex);
}

pub export fn printTraceString(string: [*c]u8, where: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    const lenInBytes: i16 = @intCast(stringByteLength(string) + 1);
    if ((getSystemFlag(FLAG_TRACE) or getSystemFlag(@bitCast(FLAG_NORM))) and getSystemFlag(FLAG_PRTACT)) {
        _ = reallocateRegister(TEMP_REGISTER_1, dtString, toBlocks(@intCast(lenInBytes)), amNone);
        _ = frontier_char_string.xcopy(regString(TEMP_REGISTER_1), string, @intCast(lenInBytes));
        printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, @intCast(where), false);
        if (comptime !dmcp_build and monitor_irprint) {
            _ = printf("**[DL]** printTraceString Trace: %s\n", tmpString);
            _ = fflush(null);
        }
    }
}
fn toBlocks(n: u32) u16 {
    return abi.block_math.toBlocks(u16, n);
}

pub export fn printTraceTI() callconv(.c) void {
    if (comptime !ir_printing) return;
    if (calcMode != CM_NORMAL) {
        return;
    }
    if (getSystemFlag(FLAG_TRACE) and getSystemFlag(FLAG_PRTACT)) {
        if ((programRunStop != PGM_RUNNING) and (programRunStop != PGM_SINGLE_STEP)) {
            tmpString[0] = 0;
            switch (temporaryInformation) {
                TI_FALSE => abi.fmtBufZ(tmpString[0..2560], "false", .{}),
                TI_TRUE => abi.fmtBufZ(tmpString[0..2560], "true", .{}),
                else => {},
            }
            if (tmpString[0] != 0) {
                printLineImpl(tmpString, 1);
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
            }
        }
    }
}

pub export fn printInputPrompt(func: u16, regist: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    if ((getSystemFlag(FLAG_TRACE) or getSystemFlag(@bitCast(FLAG_NORM))) and getSystemFlag(FLAG_PRTACT)) {
        if (getSystemFlag(@bitCast(FLAG_PRTEN)) or ((programRunStop != PGM_RUNNING) and (programRunStop != PGM_SINGLE_STEP) and (programRunStop != PGM_WAITING))) {
            if (func == ITM_PROMPT) {
                printRegImpl(regist, null, false, LINE_ASIS, false);
                print_lfImpl();
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
            } else {
                var label: [16]u8 = undefined;
                _getRegisterLabel(regist, &label);
                var len: usize = strlen(&label);
                label[len] = '?';
                len += 1;
                label[len] = 0;
                printRegImpl(regist, &label, false, LINE_ASIS, false);
                print_lfImpl();
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
                tmpString[0] = 0;
            }
        }
    }
}

pub export fn printViewAview(func: u16, regist: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    if (getSystemFlag(FLAG_PRTACT)) {
        if (getSystemFlag(@bitCast(FLAG_PRTEN)) or ((programRunStop != PGM_RUNNING) and (programRunStop != PGM_SINGLE_STEP))) {
            if (func == ITM_VIEW) {
                var label: [16]u8 = undefined;
                _getRegisterLabel(regist, &label);
                printRegImpl(regist, &label, true, LINE_ASIS, false);
                print_lfImpl();
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s=%s\n", &label, tmpString);
                    _ = fflush(null);
                }
            } else {
                printRegImpl(regist, null, false, LINE_ASIS, false);
                print_lfImpl();
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
            }
        }
    } else {
        if (getSystemFlag(@bitCast(FLAG_PRTEN)) and (programRunStop == PGM_RUNNING)) {
            frontier_lbl_gto_xeq.fnStopProgram(NOPARAM);
        }
    }
}

pub export fn printTrace(func: i16, param_in: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    var traceBuffer: [32]u8 = undefined;
    var param = param_in;

    printerState.trace_done = true;
    if (((calcMode != CM_NORMAL) and (calcMode != CM_MIM)) or ((tam.mode != 0) and ((func == ITM_BACKSPACE) or (func == ITM_EXIT1)))) {
        return;
    }

    if ((getSystemFlag(FLAG_TRACE) or getSystemFlag(@bitCast(FLAG_NORM))) and getSystemFlag(FLAG_PRTACT)) {
        if ((programRunStop != PGM_RUNNING) and (programRunStop != PGM_SINGLE_STEP)) {
            if (func < 0) {
                if (func == -@as(i16, @intCast(MNU_DYNAMIC))) {
                    printJustifiedImpl(&userMenus[currentUserMenu].menuName);
                    if (comptime !dmcp_build and monitor_irprint) {
                        _ = printf("**[DL]** Trace: %s\n", &userMenus[currentUserMenu].menuName);
                        _ = fflush(null);
                    }
                } else {
                    printJustifiedImpl(&indexOfItems[@intCast(-func)].itemSoftmenuName);
                    if (comptime !dmcp_build and monitor_irprint) {
                        _ = printf("**[DL]** Trace: %s\n", &indexOfItems[@intCast(-func)].itemSoftmenuName);
                        _ = fflush(null);
                    }
                }
            } else if ((func != ITM_PRINTERADV) and (func != ITM_PRINTERX)) {
                var buffer: [16]u8 = undefined;
                _ = frontier_char_string.xcopy(&buffer, tmpString, 16);
                nameAlias(@bitCast(func), tmpString);
                if ((indexOfItems[@intCast(func)].func != addItemToBufferFn) and (indexOfItems[@intCast(func)].param != NOPARAM) and ((indexOfItems[@intCast(func)].status & PTP_STATUS) != PTP_NONE)) {
                    traceBuffer[0] = 0;
                    if (tam.indirect) {
                        _ = strcat(tmpString, " " ++ STD_RIGHT_ARROW);
                        param = @bitCast(tam.value0);
                    }
                    if ((tam.mode == TM_VALUE) and !tam.indirect) {
                        const tamMax: u16 = indexOfItems[@intCast(func)].tamMinMax & TAM_MAX_MASK;
                        if (tamMax <= 9) {
                            abi.fmtBufZ(&traceBuffer, " {d}", .{@as(u32, @intCast(param))});
                        } else if (tamMax <= 99) {
                            abi.fmtBufZ(&traceBuffer, " {d:0>2}", .{@as(u32, @intCast(param))});
                        } else if (tamMax <= 999) {
                            abi.fmtBufZ(&traceBuffer, " {d:0>3}", .{@as(u32, @intCast(param))});
                        } else {
                            abi.fmtBufZ(&traceBuffer, " {d:0>4}", .{@as(u32, @intCast(param))});
                        }
                    } else if ((func == ITM_OPEN_MENU) and !tam.indirect) {
                        if (param == MNU_DYNAMIC) {
                            abi.fmtBufZ(&traceBuffer, " " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{std.mem.sliceTo(&buffer, 0)});
                        } else {
                            abi.fmtBufZ(&traceBuffer, " " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{itemCatName(@intCast(tam.value))});
                        }
                    } else if (tam.mode == TM_SHUFFLE) {
                        abi.fmtBufZ(&traceBuffer, " {c}{c}{c}{c}", .{ shuffleReg[param & 0x03], shuffleReg[(param & 0x0c) >> 2], shuffleReg[(param & 0x30) >> 4], shuffleReg[(param & 0xc0) >> 6] });
                    } else if ((param >= FIRST_NAMED_VARIABLE) and (param <= LAST_NAMED_VARIABLE)) {
                        if (!tam.indirect) {
                            _ = strcat(tmpString, " ");
                        }
                        _ = strcat(tmpString, STD_LEFT_SINGLE_QUOTE);
                        _ = strcat(tmpString, @as([*c]u8, &allNamedVariables[param - FIRST_NAMED_VARIABLE].variableName) + 1);
                        _ = strcat(tmpString, STD_RIGHT_SINGLE_QUOTE);
                    } else if ((param >= FIRST_NAMED_RESERVED_VARIABLE) and (param <= LAST_RESERVED_VARIABLE)) {
                        if (!tam.indirect) {
                            _ = strcat(tmpString, " ");
                        }
                        _ = strcat(tmpString, STD_LEFT_SINGLE_QUOTE);
                        _ = strcat(tmpString, @as([*c]const u8, &allReservedVariables[param - FIRST_RESERVED_VARIABLE].reservedVariableName) + 1);
                        _ = strcat(tmpString, STD_RIGHT_SINGLE_QUOTE);
                    } else if ((tam.mode == TM_LABEL or tam.mode == TM_LBLONLY or func == ITM_XEQ) and !tam.indirect) {
                        if (param < 99) {
                            abi.fmtBufZ(&traceBuffer, " {d:0>2}", .{@as(u32, @intCast(param))});
                        } else if (param <= LAST_UC_LOCAL_LABEL) {
                            abi.fmtBufZ(&traceBuffer, " {c}", .{@as(u8, @intCast(@as(c_int, 'A') + (@as(c_int, param) - 100)))});
                        } else if (param <= LAST_LOCAL_LABEL) {
                            abi.fmtBufZ(&traceBuffer, " {c}", .{@as(u8, @intCast(@as(c_int, 'a') + (@as(c_int, param) - FIRST_LC_LOCAL_LABEL)))});
                        } else if ((param >= FIRST_LABEL) and (param <= LAST_LABEL)) {
                            _ = strcat(tmpString, " " ++ STD_LEFT_SINGLE_QUOTE);
                            const strLength: u16 = @intCast(stringByteLength(tmpString));
                            const lp = labelList[@as(usize, param) - @as(usize, @intCast(FIRST_LABEL))].labelPointer;
                            const lblNameLen = frontier_manage.boundProgramNameLength(lp + 1, lp[0]);
                            _ = frontier_char_string.xcopy(tmpString + strLength, lp + 1, lblNameLen);
                            tmpString[strLength + lblNameLen] = 0;
                            _ = strcat(tmpString, STD_RIGHT_SINGLE_QUOTE);
                        }
                    } else if ((tam.mode == TM_FLAGR or tam.mode == TM_FLAGW) and !tam.indirect) {
                        if (param < FLAG_X) {
                            abi.fmtBufZ(&traceBuffer, " {d:0>2}", .{@as(u32, @intCast(param))});
                        } else if (FLAG_X <= param and param <= FLAG_K) {
                            abi.fmtBufZ(&traceBuffer, " {c}", .{registerFlagLetters[@as(usize, param) - @as(usize, @intCast(FLAG_X))]});
                        } else if (param <= LAST_LOCAL_FLAG) {
                            abi.fmtBufZ(&traceBuffer, " .{d:0>2}", .{@as(u32, @intCast(@as(c_int, param) - FIRST_LOCAL_FLAG))});
                        } else if (param < FLAG_M) {
                            abi.fmtBufZ(&traceBuffer, " {d:0>2}", .{@as(u32, @intCast(param))});
                        } else if (param <= FLAG_W) {
                            abi.fmtBufZ(&traceBuffer, " {c}", .{registerFlagLetters[@as(usize, @intCast(@as(c_int, param) - FLAG_M + (FLAG_K - FLAG_X + 1)))]});
                        } else if (param & 0x8000 != 0) {
                            param &= 0x3fff;
                            if (param < 64) {
                                abi.fmtBufZ(&traceBuffer, " " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{itemSoftName(@as(usize, @intCast(@as(c_int, param) + SFL_TDM24)))});
                            } else {
                                abi.fmtBufZ(&traceBuffer, " " ++ STD_LEFT_SINGLE_QUOTE ++ "{s}" ++ STD_RIGHT_SINGLE_QUOTE, .{itemSoftName(@as(usize, @intCast(@as(c_int, param) + SFL_MONIT - 64)))});
                            }
                        }
                    } else if ((tam.mode == TM_CMP) and (param == TEMP_REGISTER_1) and !tam.indirect) {
                        abi.fmtBufZ(&traceBuffer, "{s}", .{if (real34IsZero(reg34(TEMP_REGISTER_1)) != 0) @as([*:0]const u8, " 0.") else @as([*:0]const u8, " 1.")});
                    } else {
                        if (param < 99) {
                            if (!tam.indirect) {
                                _ = strcat(tmpString, " ");
                            }
                            abi.fmtBufZ(&traceBuffer, "{d:0>2}", .{@as(u32, @intCast(param))});
                        } else if (param <= REGISTER_K) {
                            if (!tam.indirect) {
                                _ = strcat(tmpString, " ");
                            }
                            abi.fmtBufZ(&traceBuffer, "{s}", .{itemSoftName(@as(usize, @intCast(ITM_REG_X + @as(c_int, param) - REGISTER_X)))});
                        } else if (param <= REGISTER_W) {
                            if (!tam.indirect) {
                                _ = strcat(tmpString, " ");
                            }
                            abi.fmtBufZ(&traceBuffer, "{s}", .{itemSoftName(@as(usize, @intCast(ITM_REG_M + @as(c_int, param) - REGISTER_M)))});
                        } else if ((param >= FIRST_LOCAL_REGISTER) and (param <= LAST_LOCAL_REGISTER)) {
                            if (!tam.indirect) {
                                _ = strcat(tmpString, " ");
                            }
                            abi.fmtBufZ(&traceBuffer, ".{d:0>2}", .{@as(u32, @intCast(@as(c_int, param) - @as(c_int, @intCast(FIRST_LOCAL_REGISTER))))});
                        }
                    }
                    _ = strcat(tmpString, &traceBuffer);
                } else if ((func == ITM_MENU) and (dynamicMenuItem >= 0)) {
                    _ = frontier_char_string.xcopy(tmpString, &programmableMenu.itemName[@intCast(dynamicMenuItem)], 16);
                }
                const width: u16 = @truncate(@as(u32, @bitCast(frontier_char_string.stringGlyphLength(tmpString) * 7 - 1)));
                if (@as(c_int, printerColumn) + width > PAPER_WIDTH) {
                    printAdvance(0);
                }
                printJustifiedImpl(tmpString);
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
            }
        } else if (getSystemFlag(FLAG_TRACE)) {
            frontier_decode.decodeOneStep_ALIAS(currentStep);
            if (func == ITM_LBL) {
                printAdvance(0);
                abi.fmtBufZ(&traceBuffer, " {d:0>2}", .{@as(u32, @intCast(currentLocalStepNumber))});
                _ = strcat(&traceBuffer, STD_BLACK_RIGHTSMALLTRIANGLE);
                _ = strcat(&traceBuffer, tmpString);
                printJustifiedImpl(&traceBuffer);
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", &traceBuffer);
                    _ = fflush(null);
                }
            } else if (func >= 0) {
                printJustifiedImpl(tmpString);
                if (comptime !dmcp_build and monitor_irprint) {
                    _ = printf("**[DL]** Trace: %s\n", tmpString);
                    _ = fflush(null);
                }
            }
        }
    }
}

const addItemToBufferFn: ItemFn = &frontier_bufferize.addItemToBuffer;

pub export fn nameAlias(op: u16, nameOp: [*c]u8) callconv(.c) void {
    if (comptime !ir_printing) return;
    var i: u16 = 0;
    while (NamesAlias[i].item != LAST_ITEM) {
        if (NamesAlias[i].item == op) {
            _ = strcpy(nameOp, &NamesAlias[i].name);
            return;
        }
        i += 1;
    }
    _ = strcpy(nameOp, &indexOfItems[op].itemCatalogName);
}

pub export fn printProgram(list: bool_t, lines: u16) callconv(.c) void {
    if (comptime !ir_printing) return;
    currentKeyCode = 255;
    var step: [*c]u8 = undefined;
    currentKeyCode = 255;
    if (!getSystemFlag(FLAG_PRTACT)) return; // RETURN_IF_PRINT_OFF
    advanceIfTrace();

    firstDisplayedLocalStepNumber = 0;
    if (!list) {
        frontier_next_step.defineFirstDisplayedStep();
        step = firstDisplayedStep;
    } else {
        step = currentStep;
    }
    programListEnd = false;
    lastProgramListEnd = false;

    print_lfImpl();

    var firstLine: u16 = undefined;
    var lastLine: u16 = undefined;

    if (!list) {
        if (getSystemFlag(FLAG_TRACE)) {
            printLineImpl(" ", 0);
        }
        frontier_date_time.getTimeString(tmpString);
        printLineImpl(tmpString, 0);
        printLineImpl(" ", 0);
        frontier_date_time.getDateString(tmpString);
        printLineImpl(tmpString, 1);
        print_lfImpl();

        if (firstDisplayedLocalStepNumber == 0) {
            if (getSystemFlag(FLAG_TRACE)) {
                printLineImpl(" ", 0);
            }
            abi.fmtBufZ(tmpString[0..2560], "00 {{ {d}-Byte Prgm }}", .{@as(u32, frontier_manage._getProgramSize())});
            printLineImpl(tmpString, 1);
            firstLine = 1;
        } else {
            firstLine = 0;
        }
        lastLine = 9999;
    } else {
        firstLine = currentLocalStepNumber;
        lastLine = firstLine + lines - 1;
    }

    const lineOffset: i32 = 0;
    const lineOffsetTam: i32 = 0;

    var isLabel: bool_t = undefined;
    var startOfLine: bool_t = true;

    var line: u16 = firstLine;
    while (line <= lastLine) : (line += 1) {
        const nextStep = frontier_next_step.findNextStep(step);
        isLabel = (step[0] == ITM_LBL);

        if (getSystemFlag(FLAG_TRACE)) {
            if (isLabel) {
                if ((line != 1) and !startOfLine) {
                    printAdvance(0);
                }
                printAdvance(0);
                abi.fmtBufZ(tmpString[0..2560], " {d:0>2}", .{@as(u32, @intCast(@as(c_int, @intCast(@as(i32, firstDisplayedLocalStepNumber) + @as(i32, line) - lineOffset + lineOffsetTam))))});
                _ = strcat(tmpString, STD_BLACK_RIGHTSMALLTRIANGLE);
                printLineImpl(tmpString, 0);
            } else if (!startOfLine) {
                if (@as(c_int, printerColumn) + 14 <= PAPER_WIDTH) {
                    printLineImpl("  ", 0);
                } else {
                    printAdvance(0);
                }
            }
        } else {
            abi.fmtBufZ(tmpString[0..2560], "{d:0>2}", .{@as(u32, @intCast(@as(c_int, @intCast(@as(i32, firstDisplayedLocalStepNumber) + @as(i32, line) - lineOffset + lineOffsetTam))))});
            _ = strcat(tmpString, if (isLabel) STD_BLACK_RIGHTSMALLTRIANGLE else " ");
            printLineImpl(tmpString, 0);
        }

        frontier_decode.decodeOneStep_ALIAS(step);

        if (getSystemFlag(FLAG_TRACE)) {
            if (@as(c_int, printerColumn) + frontier_char_string.stringGlyphLength(tmpString) * 7 > PAPER_WIDTH + 2) {
                printAdvance(0);
            }
            printLineImpl(tmpString, @intFromBool(isLabel));
            startOfLine = isLabel;
        } else {
            printLineImpl(tmpString, 1);
        }

        if (isAtEndOfProgram(step)) {
            programListEnd = true;
            if (nextStep[0] == 255 and nextStep[1] == 255) {
                lastProgramListEnd = true;
            }
            break;
        }
        if ((step[0] == 255) and (step[1] == 255)) {
            programListEnd = true;
            lastProgramListEnd = true;
            break;
        }
        step = nextStep;
        if (_exitKeyPressed()) {
            break;
        }
    }
    if (getSystemFlag(FLAG_TRACE)) {
        printAdvance(0);
    }
}

// ===========================================================================
// PRINTER FUNCTIONS.
//
// The command entry points fnP_PrinterOnOff / fnP_PrinterMode / fnSetPrinter /
// fnP_SetDelay / fnP_Advance / fnP_PrinterList / fnP_Byte / fnP_Char / fnP_Tab /
// fnP_LCD / fnP_User / fnP_Alpha / fnP_Sigma / fnP_All_Regs (and fnP_Regs /
// fnP_PrintAllItems) are owned by frontier.zig and the printer_control /
// print_register / print_all_regs / print_user / print_all_items owners, which
// already replicate those bodies. They are NOT exported here; this owner only
// provides the underlying printing engine and the helper functions those owners call.
// fnP_GetDelay was provided only by print.c, so it is kept here.
// ===========================================================================
pub export fn fnP_GetDelay(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (comptime ir_printing) {
        var delay: longInteger_t = undefined;
        liftStack();
        longIntegerInit(&delay[0]);
        // int32ToLongInteger takes an int32_t: getLineDelay's uint32_t is
        // reinterpreted, not range-checked, and only then widened to the long
        // mpz_set_si wants.
        __gmpz_set_si(&delay[0], @as(i32, @bitCast(getLineDelay())));
        frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&delay[0], REGISTER_X);
        longIntegerFree(&delay[0]);
    }
}
extern fn liftStack() void;

// fnP_Regs is owned elsewhere, so we do NOT define
// it here; it is externed above and used by _printRegRange.

const summationRegisterName = blk: {
    const SS = struct {
        fn row(comptime s: []const u8) summationRegisterName_t {
            var r = summationRegisterName_t{ .name = @splat(0) };
            @memcpy(r.name[0..s.len], s);
            return r;
        }
    };
    // STD_SIGMA, STD_SUP_2/3/4, STD_DOT byte sequences (fonts.h).
    const SIG = "\x83\xa3";
    const S2 = "\xa1\x62";
    const S3 = "\xa1\x63";
    const S4 = "\xa1\x64";
    const DOT = "\x80\xb7";
    break :blk [NUMBER_OF_STATISTICAL_SUMS]summationRegisterName_t{
        SS.row("n"),
        SS.row(SIG ++ "X"),
        SS.row(SIG ++ "Y"),
        SS.row(SIG ++ "X" ++ S2),
        SS.row(SIG ++ "X" ++ S2 ++ "Y"),
        SS.row(SIG ++ "Y" ++ S2),
        SS.row(SIG ++ "XY"),
        SS.row(SIG ++ "lnXlnY"),
        SS.row(SIG ++ "lnX"),
        SS.row(SIG ++ "ln" ++ S2 ++ "X"),
        SS.row(SIG ++ "Y" ++ DOT ++ "lnX"),
        SS.row(SIG ++ "lnY"),
        SS.row(SIG ++ "ln" ++ S2 ++ "Y"),
        SS.row(SIG ++ "X" ++ DOT ++ "lnY"),
        SS.row(SIG ++ "X" ++ S2 ++ "lnY"),
        SS.row(SIG ++ "lnY/X"),
        SS.row(SIG ++ "X" ++ S2 ++ "/Y"),
        SS.row(SIG ++ "1/X"),
        SS.row(SIG ++ "1/X" ++ S2),
        SS.row(SIG ++ "X/Y"),
        SS.row(SIG ++ "1/Y"),
        SS.row(SIG ++ "1/Y" ++ S2),
        SS.row(SIG ++ "X" ++ S3),
        SS.row(SIG ++ "X" ++ S4),
        SS.row(SIG ++ "Xmin"),
        SS.row(SIG ++ "Xmax"),
        SS.row(SIG ++ "Ymin"),
        SS.row(SIG ++ "Ymax"),
    };
};

// summationRegisterName is a TO_QSPI const array defined by print.c; export it.
// hp82240CharMap sits inside print.c's OPTION_IR_PRINTING block, so it is
// exported only where IR printing is built.
comptime {
    @export(&summationRegisterName, .{ .name = "summationRegisterName", .linkage = .strong });
    if (ir_printing) @export(&hp82240CharMap, .{ .name = "hp82240CharMap", .linkage = .strong });
}

// fnP_PrintAllItems is owned elsewhere; extern only.

// ===========================================================================
// z47_frontier_* C-helper functions. Always-on, both
// branches. On the IR-dead branch they provide `#else`-equivalent stubs.
// ===========================================================================
pub fn z47_frontier_print_reg_range(first_register_no: u16, last_register_no: u16) bool_t {
    if (comptime ir_printing) {
        return _printRegRange(first_register_no, last_register_no);
    }
    return false;
}

pub fn z47_frontier_print_exit_pressed() bool_t {
    if (comptime ir_printing) {
        return _exitKeyPressed();
    }
    return false;
}

pub fn z47_frontier_current_number_of_local_registers() u16 {
    return currentNumberOfLocalRegisters();
}

pub fn z47_frontier_sigma_name(index: u16) [*c]const u8 {
    return &summationRegisterName[index].name;
}

pub fn z47_frontier_print_sigma_line(index: u16) void {
    if (comptime ir_printing) {
        frontier_register_value_conversions.convertRealToResultRegister(statisticalSumsPointer + index, TEMP_REGISTER_1, amNone);
        printRegImpl(@bitCast(TEMP_REGISTER_1), &summationRegisterName[index].name, true, LINE_FULL, true);
    }
}

pub fn z47_frontier_print_alpha_register(register_no: u16) void {
    if (comptime ir_printing) {
        if (getRegisterDataType(@bitCast(register_no)) == dtString) {
            printAlphaImpl(regString(@bitCast(register_no)), PRINT_ALPHA);
        }
    }
}

pub fn z47_frontier_print_set_printer_sbi(status: bool_t) void {
    if (comptime ir_printing) {
        setPrinterSBI(status);
    }
}

/// The printer half of fnP_LCD: send the screen as graphics, which the Martel and the
/// HP 82240 each take in their own byte sequence.
pub fn z47_frontier_print_lcd_to_printer() void {
    if (comptime ir_printing) {
        if (printerState.printer_model != PRINTER_MARTEL and printerState.printer_model != PRINTER_HP) {
            return;
        }
        setPrinterSBI(true);
        resetShiftState(); // so no f or g is left in the top left of the printed screen
        if (!screenHoldsDrawnPixels) { // a screen CLLCD, PIXEL, POINT or AGRAPH painted is printed as it is, as fnSNAP keeps it
            frontier_screen.refreshScreen(80);
        }
        if (printerState.printer_model == PRINTER_MARTEL) {
            printLcd();
        } else {
            _printLcd82240Strips();
        }
        screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
        setPrinterSBI(false);
    }
}

pub fn z47_frontier_print_get_unicode_value(regist: calcRegister_t) u16 {
    if (comptime ir_printing) {
        return _getUnicodeValue(regist);
    }
    return 0;
}

/// The `dtReal34Matrix` arm of fnP_All_Regs(PRN_XYr): one
/// convertReal34MatrixRegisterToReal34Matrix feeds the dimension tests and every
/// element read, so the whole keypress costs the single matrix copy the register
/// conversion allocates. That single copy is also what keeps the element reads
/// safe: when realMatrixInit cannot allocate it leaves the copy 0 x 0 with no
/// elements, both dimension tests fail, and the size mismatch is reported
/// instead of the elements being indexed.
pub fn z47_frontier_print_xy_real_matrix() void {
    if (comptime !ir_printing) return;

    var x: real34Matrix_t = undefined;
    frontier_register_value_conversions.convertReal34MatrixRegisterToReal34Matrix(REGISTER_X, &x);

    if (x.header.matrixColumns == 2) {
        var i: u32 = 0;
        while (i < x.header.matrixRows) : (i += 1) {
            _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, @intCast(REAL34_SIZE_IN_BYTES), amNone);
            real34Copy(&x.matrixElements.?[i * 2], reg34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_LEFT, false);
            real34Copy(&x.matrixElements.?[i * 2 + 1], reg34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_RIGHT, false);
        }
    } else if (x.header.matrixRows == 2) {
        var i: u32 = 0;
        while (i < x.header.matrixColumns) : (i += 1) {
            _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, @intCast(REAL34_SIZE_IN_BYTES), amNone);
            real34Copy(&x.matrixElements.?[i], reg34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_LEFT, false);
            real34Copy(&x.matrixElements.?[i + x.header.matrixColumns], reg34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_RIGHT, false);
        }
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_MATRIX_MISMATCH, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..ERROR_MESSAGE_LENGTH], "cannot print xy when matrix size is {d} x {d}", .{
                @as(c_int, x.header.matrixRows),
                @as(c_int, x.header.matrixColumns),
            });
            moreInfoOnError("In function fnP_All_Regs(PRN_XYr):", errorMessage, null, null);
        }
    }
}

/// The `dtComplex34Matrix` arm of fnP_All_Regs(PRN_XYr). Same single-conversion
/// shape as the real arm.
pub fn z47_frontier_print_xy_complex_matrix() void {
    if (comptime !ir_printing) return;

    var xc: complex34Matrix_t = undefined;
    frontier_register_value_conversions.convertComplex34MatrixRegisterToComplex34Matrix(REGISTER_X, &xc);

    if (xc.header.matrixColumns == 2) {
        var i: u32 = 0;
        while (i < xc.header.matrixRows) : (i += 1) {
            _ = reallocateRegister(TEMP_REGISTER_1, dtComplex34, 0, amNone);
            complex34Copy(&xc.matrixElements.?[i * 2], abi.registerComplex34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_LEFT, false);
            complex34Copy(&xc.matrixElements.?[i * 2 + 1], abi.registerComplex34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_RIGHT, false);
        }
    } else if (xc.header.matrixRows == 2) {
        var i: u32 = 0;
        while (i < xc.header.matrixColumns) : (i += 1) {
            _ = reallocateRegister(TEMP_REGISTER_1, dtComplex34, 0, amNone);
            complex34Copy(&xc.matrixElements.?[i], abi.registerComplex34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_LEFT, false);
            complex34Copy(&xc.matrixElements.?[i + xc.header.matrixColumns], abi.registerComplex34(TEMP_REGISTER_1));
            printRegImpl(@bitCast(TEMP_REGISTER_1), null, false, LINE_RIGHT, false);
        }
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_MATRIX_MISMATCH, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..ERROR_MESSAGE_LENGTH], "cannot print xy when matrix size is {d} x {d}", .{
                @as(c_int, xc.header.matrixRows),
                @as(c_int, xc.header.matrixColumns),
            });
            moreInfoOnError("In function fnP_All_Regs(PRN_XYr):", errorMessage, null, null);
        }
    }
}

pub fn z47_frontier_named_variable_label(index: u16, buffer: [*c]u8, buffer_size: u16) bool_t {
    if (index >= numberOfNamedVariables or buffer == null or buffer_size == 0) {
        return false;
    }
    var length: u16 = allNamedVariables[index].variableName[0];
    if (length >= buffer_size) {
        length = buffer_size - 1;
    }
    _ = frontier_char_string.xcopy(buffer, @as([*c]u8, &allNamedVariables[index].variableName) + 1, length);
    buffer[length] = 0;
    return true;
}

pub fn z47_frontier_user_variable_should_skip(label: [*c]const u8) bool_t {
    if (label == null) {
        return true;
    }
    return frontier_sort.compareString(label, "STATS", CMP_NAME) == 0 or
        frontier_sort.compareString(label, "HISTO", CMP_NAME) == 0 or
        frontier_sort.compareString(label, "Mat_A", CMP_NAME) == 0 or
        frontier_sort.compareString(label, "Mat_B", CMP_NAME) == 0 or
        frontier_sort.compareString(label, "Mat_X", CMP_NAME) == 0;
}

pub fn z47_frontier_find_named_variable_register(label: [*c]const u8) calcRegister_t {
    return findNamedVariable(label);
}

pub fn z47_frontier_program_begin() [*c]u8 {
    return beginOfProgramMemory;
}

pub fn z47_frontier_programs_end(step: [*c]u8) bool_t {
    return frontier_manage.isAtEndOfPrograms(step);
}

pub fn z47_frontier_program_next_step(step: [*c]u8) [*c]u8 {
    return frontier_next_step.findNextStep(step);
}

pub fn z47_frontier_program_global_label(step: [*c]u8, label: [*c]u8, label_size: u16) bool_t {
    if (step == null or label == null or label_size == 0) {
        return false;
    }
    if (!frontier_manage.checkOpCodeOfStep(step, ITM_LBL)) {
        return false;
    }
    if (step[1] <= LAST_LOCAL_LABEL) {
        return false;
    }
    // Clamp to the program-memory end (upstream boundProgramNameLength) so a
    // corrupt step cannot read past program memory, then to the caller buffer.
    var length: u16 = frontier_manage.boundProgramNameLength(step + 3, step[2]);
    if (length >= label_size) {
        length = label_size - 1;
    }
    _ = frontier_char_string.xcopy(label, step + 3, length);
    label[length] = 0;
    return true;
}

pub fn z47_frontier_program_step_is_end(step: [*c]u8) bool_t {
    return isAtEndOfProgram(step);
}

pub fn z47_frontier_program_label_prefix() [*c]const u8 {
    return "LBL " ++ STD_LEFT_SINGLE_QUOTE;
}

pub fn z47_frontier_program_label_suffix() [*c]const u8 {
    return STD_RIGHT_SINGLE_QUOTE;
}

pub fn z47_frontier_print_program_counter(program_number: u16, total_programs: u16) void {
    if (comptime ir_printing) {
        abi.fmtBufZ(tmpString[0..2560], "Prgm #{d}/{d}", .{ @as(u32, program_number), @as(u32, total_programs) });
        printJustifiedImpl(tmpString);
    }
}

pub fn z47_frontier_format_register_label(register_no: u16, label: [*c]u8, label_size: u16) void {
    if (label == null or label_size == 0) {
        return;
    }
    label[0] = 0;
    if (REGISTER_X <= register_no and register_no <= REGISTER_W) {
        label[0] = frontier_screen_snap.letteredRegisterName(@bitCast(register_no));
        label[1] = 0;
    } else if (register_no < REGISTER_X) {
        abi.fmtCStr(label, "R{d:0>2}", .{@as(c_uint, register_no)});
    } else if (FIRST_LOCAL_REGISTER <= register_no and register_no <= LAST_LOCAL_REGISTER) {
        abi.fmtCStr(label, "R.{d:0>2}", .{@as(c_uint, register_no) - FIRST_LOCAL_REGISTER});
    } else if (FIRST_NAMED_VARIABLE <= register_no and register_no <= LAST_NAMED_VARIABLE) {
        abi.fmtCStr(label, "{s}", .{@as([*:0]const u8, @as([*c]u8, &allNamedVariables[register_no - FIRST_NAMED_VARIABLE].variableName) + 1)});
    } else if (FIRST_NAMED_RESERVED_VARIABLE <= register_no and register_no <= LAST_RESERVED_VARIABLE) {
        abi.fmtCStr(label, "{s}", .{@as([*:0]const u8, @as([*c]const u8, &allReservedVariables[register_no - FIRST_RESERVED_VARIABLE].reservedVariableName) + 1)});
    }
}

pub fn z47_frontier_item_catalog_name(item: u16) [*c]const u8 {
    return &indexOfItems[item].itemCatalogName;
}

pub fn z47_frontier_item_softmenu_name(item: u16) [*c]const u8 {
    return &indexOfItems[item].itemSoftmenuName;
}

pub fn z47_frontier_last_item() u16 {
    return LAST_ITEM;
}

pub fn z47_frontier_print_backup_aim_message_area() void {
    _ = frontier_char_string.xcopy(tmpString, aimBuffer, @intCast(ERROR_MESSAGE_LENGTH + AIM_BUFFER_LENGTH + NIM_BUFFER_LENGTH));
}

pub fn z47_frontier_print_restore_aim_message_area() void {
    _ = frontier_char_string.xcopy(aimBuffer, tmpString, @intCast(ERROR_MESSAGE_LENGTH + AIM_BUFFER_LENGTH + NIM_BUFFER_LENGTH));
}

// Reference otherwise-unused public symbols so they are emitted even when the
// optimizer cannot see a call (matches print.c keeping them link-live).
comptime {
    _ = &reverse;
    _ = &printLcd;
    _ = &setPrintMode;
    _ = &printGlyph24;
    _ = &fnP_GetDelay;
    _ = &printTraceErrorFunction;
    _ = &printTraceError;
    _ = &printTraceX;
    _ = &printTraceString;
    _ = &printTraceTI;
    _ = &printInputPrompt;
    _ = &printViewAview;
    _ = &printTrace;
}
