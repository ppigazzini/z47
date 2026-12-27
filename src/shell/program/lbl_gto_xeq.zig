// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/programming/lblGtoXeq.c: the program-execution engine.
// fnGoto/fnGotoDot/goToGlobalStep/goToPgmStep resolve labels and navigate the
// program counter; fnExecute/fnExecutePlusSkip/fnReturn maintain the subroutine
// call stack; fnRunProgram/fnStopProgram/runProgram/execProgram drive the run
// loop; executeOneStep is the per-step opcode dispatcher; _executeOp/_putLiteral
// decode parameters and literals. Exercised by src/testSuite/tests/programs.txt
// (part of the 9530-test suite), so `zig build test` verifies correctness.
//
// Faithful, line-by-line port of the C. executeOneStep's per-step TRACE line is
// gated on the ir_printing build option, as the C gates it on OPTION_IR_PRINTING;
// the PC_BUILD+DEBUG_EXECUTE console trace beside it is not built here. The
// EXTRA_INFO hints build their text into errorMessage and interpolate the same
// values the C sprintf does; the tmpString sprintf bug-paths are dropped (their
// control flow is a no-op). This file is hot (executeOneStep runs per program
// step) so it stays in main .text.

const std = @import("std");
const builtin = @import("builtin");
const frontier_build_options = @import("frontier_build_options");
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;
const ir_printing: bool = frontier_build_options.ir_printing;
const frontier_print = @import("../print/print.zig");
const frontier_decode = @import("decode.zig");

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const calcRegister_t = i16;
const bool_t = u8; // C bool_t is one byte (typeDefinitions.h: typedef bool bool_t); u32 here made every store through it write 3 bytes past the global
const angularMode_t = c_int;
const localFlags_t = u32;

const abi = @import("abi"); // shared ABI bindings
const ks_register_remap = @import("ks_register_remap.zig"); // std-only KS-code register remap
const program_step_opcode = @import("program_step_opcode.zig"); // std-only program-step opcode/bound
const frontier_addons = @import("../extensions/addons.zig");
const frontier_char_string = @import("../display/text/char_string.zig");
const frontier_conversion_angles = @import("../convert/conversion_angles.zig");
const frontier_date_time = @import("../convert/date_time.zig");
const frontier_debug = @import("../debug.zig");
const frontier_error = @import("../error.zig");
const frontier_items = @import("../display/items/items.zig");
const frontier_manage = @import("manage.zig");
const frontier_structured = @import("structured.zig");
const frontier_next_step = @import("next_step.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const frontier_screen = @import("../display/screen.zig");
const frontier_softmenus = @import("../display/softmenus/softmenus.zig");
const frontier_status_bar = @import("../display/statusbar/status_bar.zig");
const frontier_store = @import("../store.zig");
const frontier_string_funcs = @import("../display/text/string_funcs.zig");
const frontier_tam = @import("../input/tam.zig");
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;

// GMP mpz_struct. Limb width == pointer width on every z47 target (NOT c_ulong:
// Win64 is LLP64). Matches the registerValueConversions owner.
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
extern fn __gmpz_init(p: *mpz_struct) void;
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;
extern fn unitAttachTyped(typed: [*:0]const u8) void; // reached only under option_unit_algebra
extern fn __gmpz_clear(p: *mpz_struct) void;
extern fn __gmpz_set_str(p: *mpz_struct, str: [*c]const u8, base: c_int) c_int;
const mpz_init = __gmpz_init;
const mpz_clear = __gmpz_clear;
const mpz_set_str = __gmpz_set_str;

const subroutineLevelHeader_t = abi.SubroutineLevelHeader;

const subroutineLevels_t = abi.SubroutineLevels;

const register_header_t = abi.RegisterHeader;

const labelList_t = abi.LabelList;

const programList_t = abi.ProgramList;

const item_t = abi.Item;

const softmenu_t = abi.Softmenu;

const softmenuStack_t = abi.SoftmenuStack;

// tam: only the first field (mode) is accessed.
const tamState_t = abi.TamState;
// Constants / enum values
// ---------------------------------------------------------------------------
const C47_NULL: u16 = 65535;

const LAST_LOCAL_LABEL: u16 = 123;
const LAST_UC_LOCAL_LABEL: u16 = 111;
const FIRST_LC_LOCAL_LABEL: u16 = 112;
const REGISTER_X_IN_KS_CODE: u16 = 100;
const FIRST_LABEL: u16 = 2200;
const LAST_LABEL: u16 = 6999;

const LAST_LOCAL_FLAG: u8 = 143;
const FLAG_M: u8 = 211;
const FLAG_W: u8 = 224;

const FIRST_STAT_REGISTER_IN_KS_CODE: i16 = 211;
const LAST_SPARE_REGISTERS_IN_KS_CODE: u8 = 224;
const NUMBER_OF_LOCAL_REGISTERS: i16 = 99;
const FIRST_LOCAL_REGISTER_IN_KS_CODE: i16 = 112;
const LAST_LOCAL_REGISTER_IN_KS_CODE: i16 = 210;
const FIRST_LOCAL_REGISTER: i16 = 7000;

const SYSTEM_FLAG_NUMBER: u8 = 250;
const VALUE_0: u8 = 251;
const VALUE_1: u8 = 252;
const CNST_BEYOND_250: u8 = 250;
const STRING_LABEL_VARIABLE: u8 = 253;
const LOCAL_LABEL_VARIABLE: u8 = 249;
const INDIRECT_REGISTER: u8 = 254;
const INDIRECT_VARIABLE: u8 = 255;
const ITM_LBL: u8 = 1;
const MNU_TAMLOCALLABEL: i16 = 2952;
const FAILED_INDIRECTION: i16 = 9999;

const TAM_MAX_BITS: u4 = 14;
const TAM_MAX_MASK: u16 = 0x3fff;

const INVALID_VARIABLE: calcRegister_t = 2199;
const INVALID_MENU: i16 = 3616; // items.h: LAST_ITEM
const TEMP_REGISTER_1: calcRegister_t = 135;
const NOPARAM: u16 = 9876;
const REGISTER_X: calcRegister_t = 100;
const REGISTER_T: calcRegister_t = 103;

const PARAM_DECLARE_LABEL: u16 = 1;
const PARAM_LABEL: u16 = 2;
const PARAM_REGISTER: u16 = 3;
const PARAM_FLAG: u16 = 4;
const PARAM_NUMBER_8: u16 = 5;
const PARAM_NUMBER_16: u16 = 6;
const PARAM_COMPARE: u16 = 7;
const PARAM_SKIP_BACK: u16 = 9;
const PARAM_NUMBER_8_16: u16 = 10;
const PARAM_SHUFFLE: u16 = 11;
const PARAM_MENU: u16 = 12;

const PTP_STATUS: u16 = 0x1e00;
const PTP_NONE: u16 = 0 << 9;
const PTP_DECLARE_LABEL: u16 = 1 << 9;
const PTP_KEYG_KEYX: u16 = 8 << 9;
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
// STRING_LABEL_VARIABLE in _putLiteral reuses the KS-code enum value 253.

const ITM_GTO: u16 = 2;
const ITM_XEQ: u16 = 3;
const ITM_RTN: u16 = 4;
const ITM_STOP: u16 = 70;
const ITM_BACK: u16 = 1412;
const ITM_CASE: u16 = 1418;
const ITM_SNAP: u16 = 1405;
const ITM_END: u16 = 1458;
const ITM_LBLQ: u16 = 1503;
const ITM_RTNP1: u16 = 1579;
const ITM_RTNSTP: u16 = 2799;
const ITM_SKIP: u16 = 1603;

// The STRUCT tokens executeOneStep places the step pointer for itself.
const ITM_IF: u16 = 2920;
const ITM_ELSE: u16 = 2921;
const ITM_ENDIF: u16 = 2922;
const ITM_DO: u16 = 2924;
const ITM_WHILE: u16 = 2925;
const ITM_ENDDO: u16 = 2926;
const ITM_NEXT: u16 = 2928;
const ITM_REPEAT: u16 = 2935;
const ITM_UNTIL: u16 = 2936;
const ITM_FORTOP: u16 = 2938;
const ITM_SOLVE: u16 = 1608;
const ITM_CSOLVE: u16 = 2733;
const ITM_42STRING: u16 = 2775;
const ITM_42APPEND: u16 = 2776;
const ITM_FINISH: u16 = 1912;

const SFL_TDM24: u16 = 463;
const SFL_MONIT: u16 = 2251;

const TI_FALSE: u8 = 12;
const TI_TRUE: u8 = 13;
const TI_NO_INFO: u8 = 0;
const TI_VIEW_REGISTER: u8 = 15;
const TI_SOLVER_FAILED: u8 = 52;
const TI_FINISH: u8 = 157;

const ERROR_MESSAGE_LENGTH: usize = 512;

const amRadian: angularMode_t = 0;
const amGrad: angularMode_t = 1;
const amDegree: angularMode_t = 2;
const amDMS: angularMode_t = 3;
const amMultPi: angularMode_t = 4;
const amNone: angularMode_t = 5;

const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtShortInteger: u32 = 8;

const REAL34_SIZE_IN_BYTES: u32 = 16;
const SHORT_INTEGER_SIZE_IN_BLOCKS: u16 = 2;

const ERROR_NONE: u8 = 0;
const ERROR_LABEL_NOT_FOUND: u8 = 6;
const ERROR_RAM_FULL: u8 = 11;
const ERROR_INVALID_INTEGER_INPUT: u8 = 9;
const ERROR_UNDEF_SOURCE_VAR: u8 = 36;
const ERROR_UNDEFINED_OPCODE: u8 = 3;
const ERROR_NON_PROGRAMMABLE_COMMAND: u8 = 50;
const ERROR_UNDEF_MENU: u8 = 59;
const ERROR_SOLVER_ABORT: u8 = 60;
const ERROR_NESTING_TOO_DEEP: u8 = 66;
const ERROR_NO_STRING_IN_ALPHA_REGISTER: u8 = 64;

const PGM_STOPPED: u8 = 0;
const PGM_RUNNING: u8 = 1;
const PGM_WAITING: u8 = 2;

const CM_PEM: u8 = 3;

const SCRUPD_AUTO: u8 = 0x00;
const SCRUPD_MANUAL_STATUSBAR: u8 = 0x01;
const SCRUPD_SKIP_STATUSBAR_ONE_TIME: u8 = 0x10;
const SCRUPD_SKIP_STACK_ONE_TIME: u8 = 0x20;

const FLAG_ASLIFT: c_uint = 0xc023;
const FLAG_IGN1ER: u16 = 0x8024;
const FLAG_INTING: c_int = 0xc025;
const FLAG_SOLVING: c_int = 0xc026;

const SOLVER_STATUS_USES_FORMULA: u16 = 0x0100;
const SOLVER_STATUS_RPN_GRAPHER: u16 = 0x4000;

const MNU_PROG: i16 = 3109;
const MNU_PROGS: i16 = 3110;

const REGISTER_Z: calcRegister_t = 102;
const ERR_REGISTER_LINE: calcRegister_t = REGISTER_Z;
const NIM_REGISTER_LINE: calcRegister_t = REGISTER_X;

// DMCP key-poll constants (firmware only).
const DISPLAY_WAIT_FOR_RELEASE: bool_t = 1;
const TO_KB_ACTV: u8 = 10;
const PROGRAM_KB_ACTV: u32 = 60000;

// ---------------------------------------------------------------------------
// Globals (extern var/const)
// ---------------------------------------------------------------------------
extern var ram: [*c]u32;

extern var tam: tamState_t;
extern var calcMode: u8;
extern var dynamicMenuItem: i16;
extern var lastFunc: i16;
extern var numberOfLabels: u16;
extern var labelList: [*c]align(4) labelList_t;
extern var programList: [*c]align(4) programList_t;
const LAST_ITEM: u32 = 3616;
extern const indexOfItems: [LAST_ITEM + 1]item_t;
const SOFTMENU_STACK_SIZE: usize = 8;
// softmenu[] and softmenuStack[] are real C arrays: the linker symbol address is
// the array base, so declare them as array types (NOT pointers — a [*c] extern
// var would load a pointer FROM the symbol). softmenu's length is irrelevant for
// indexing; use the indexOfItems trick with a generous sentinel-free array.
extern const softmenu: [LAST_ITEM]softmenu_t;
extern var softmenuStack: [SOFTMENU_STACK_SIZE]softmenuStack_t;

extern var currentProgramNumber: u16;
extern var currentLocalStepNumber: u16;
extern var currentStep: [*c]u8;
extern var alphaRegister: u16;
extern var beginOfCurrentProgram: [*c]u8;
extern var firstDisplayedStep: [*c]u8;
extern var firstDisplayedLocalStepNumber: u16;

extern var programRunStop: u8;
extern var lastErrorCode: u8;
extern var thereIsSomethingToUndo: bool_t;
extern var engineNestingDepth: u16;
extern var previousErrorCode: u8;
extern var graphAccActive: bool;
extern var graphToRemainOnScreen: bool_t;
const CM_NORMAL: u8 = 0;
const CM_GRAPH: u8 = 15;
extern fn resetVbatSampleSchedule() callconv(.c) void;
extern fn getUptimeMs() u32;
extern var temporaryInformation: u8;
extern var screenUpdatingMode: u8;
extern var hourGlassIconEnabled: bool_t;
extern var pemCursorIsZerothStep: bool_t;
extern var entryStatus: u8;
extern var currentInputVariable: u16;
extern var currentSolverStatus: u16;

extern var allSubroutineLevels: subroutineLevels_t;
extern var currentSubroutineLevelData: ?*align(4) subroutineLevelHeader_t;
extern var currentLocalFlags: ?*localFlags_t;
extern var currentLocalRegisters: ?[*]register_header_t;

extern var tmpStringLabelOrVariableName: [*c]u8;
extern var beginOfProgramMemory: [*c]u8;
extern var firstFreeProgramByte: [*c]u8;
extern var errorMessage: [*c]u8;

extern var ctxtReal34: anyopaque;

// ---------------------------------------------------------------------------
// Function externs
// ---------------------------------------------------------------------------
const c_moreInfoOnError = @extern(*const fn (m1: [*:0]const u8, m2: [*c]const u8, m3: [*c]const u8, m4: [*c]const u8) callconv(.c) void, .{ .name = "moreInfoOnError" });

extern fn liftStack() void;
extern fn setSystemFlag(sf: c_uint) void;
extern fn clearSystemFlag(sf: c_uint) void;
extern fn getSystemFlag(sf: c_int) bool;
extern fn fnDropY(unusedButMandatoryParameter: u16) void;

extern fn indirectAddressing(regist: calcRegister_t, parameterType: u16, minValue: i16, maxValue: i16, tryAllocate: bool_t) i16;
extern fn isFunctionAllowingNewVariable(op: u16) bool_t;

extern fn findNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern fn findOrAllocateNamedVariable(variableName: [*c]const u8) calcRegister_t;
extern fn allocateNamedVariableOnMiss(variableName: [*c]const u8) calcRegister_t;

extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) *align(4) anyopaque;
extern fn setRegisterTag(regist: calcRegister_t, tag: u32) void;

extern fn strlen(s: [*c]const u8) usize;

// decQuad helpers (the real34 macros / literal helpers).
extern fn decQuadFromInt32(r: *real34_t, v: i32) *real34_t;
extern fn decQuadZero(r: *real34_t) *real34_t;
extern fn decQuadFromString(r: *real34_t, s: [*c]const u8, ctx: *anyopaque) *real34_t;

// C47 functions (always linkable, both host and firmware).
extern fn fnTimerStart(nr: u8, param: u16, time: u32) void;
extern fn setLastKeyCode(key: c_int) void;

// DMCP SDK functions. On firmware these live in the calculator ROM and are
// reached through its function table; dmcp_rom binds the host's own symbols of
// the same names, so every lane calls them alike.
const old_hw: bool = frontier_build_options.old_hw;
const rom = @import("dmcp_rom");

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros / static inlines)
// ---------------------------------------------------------------------------
fn real34SetOne(destination: *real34_t) void {
    _ = decQuadFromInt32(destination, 1);
}
fn real34SetZero(destination: *real34_t) void {
    _ = decQuadZero(destination);
}
fn stringToReal34(source: [*c]const u8, destination: *real34_t) void {
    _ = decQuadFromString(destination, source, &ctxtReal34);
}
fn setRegisterAngularMode(reg: calcRegister_t, am: angularMode_t) void {
    setRegisterTag(reg, @bitCast(am));
}
fn stringByteLength(str: [*c]const u8) i32 {
    return @intCast(strlen(str));
}
const reg34 = abi.registerReal34;
const regImag34 = abi.registerImag34;
fn regStringData(reg: calcRegister_t) [*]u8 {
    const bytes: [*]u8 = abi.registerBytes(reg);
    return bytes + 4; // sizeof(strLgIntHeader_t)
}

fn toBlocks(n: u32) u16 {
    return @intCast((n + 3) >> 2);
}
fn toBytes(n: u16) u32 {
    return @as(u32, n) << 2;
}

// TO_PCMEMPTR / TO_C47MEMPTR (ram is uint32_t*; offset in u32 words).
fn toPcMemPtr(p: u16) ?*anyopaque {
    if (p == C47_NULL) return null;
    return &ram[p];
}
fn toC47MemPtr(p: ?*const anyopaque) u16 {
    const ptr = p orelse return C47_NULL;
    return @intCast((@intFromPtr(ptr) - @intFromPtr(ram)) / @sizeOf(u32));
}

// current* accessors (defines.h macros over currentSubroutineLevelData).
fn cur() *align(4) subroutineLevelHeader_t {
    return currentSubroutineLevelData.?;
}

// A subroutine level's pool run holds its header, then its local flags, then its
// local registers, each straight after the one before; the run is 4-aligned and
// so is every offset in it.
fn localFlagsAfterHeader(level: *align(4) subroutineLevelHeader_t) *localFlags_t {
    const bytes: [*]align(4) u8 = std.mem.asBytes(level);
    return std.mem.bytesAsValue(localFlags_t, bytes[@sizeOf(subroutineLevelHeader_t)..][0..@sizeOf(localFlags_t)]);
}
fn localRegistersAfterFlags(flags: *localFlags_t) [*]register_header_t {
    const bytes: [*]align(4) u8 = std.mem.asBytes(flags);
    const first: *[1]register_header_t = std.mem.bytesAsValue(register_header_t, bytes[@sizeOf(localFlags_t)..][0..@sizeOf(register_header_t)]);
    return first;
}
/// The subroutine level stored at a pool block index, or null for C47_NULL.
fn levelAt(p: u16) ?*align(4) subroutineLevelHeader_t {
    if (p == C47_NULL) return null;
    const words = ram[p..][0..@divCeil(@sizeOf(subroutineLevelHeader_t), 4)];
    return std.mem.bytesAsValue(subroutineLevelHeader_t, std.mem.sliceAsBytes(words)[0..@sizeOf(subroutineLevelHeader_t)]);
}

// allocC47Blocks / freeC47Blocks / reduceC47Blocks / allocateLocalRegisters.
extern fn freeC47Blocks(pc_mem_ptr: ?*anyopaque, size_in_blocks: usize) void;
extern fn isMemoryBlockAvailable(size_in_blocks: usize, num_blocks: u16, extra_fraction: f32) bool;
// XEQ and LocR in a program leave one free region of this size, for the
// registers that the next steps change.
const RAM_RESERVE_IN_BLOCKS: usize = 128;
extern fn reduceC47Blocks(pc_mem_ptr: ?*anyopaque, old_size_in_blocks: usize, new_size_in_blocks: usize) void;
extern fn allocateLocalRegisters(number_of_registers_to_allocate: u16) void;

// regKStoC (static inline in defines.h).
fn regKStoC(regKS: u8) i16 {
    return ks_register_remap.regKStoC(regKS, .{
        .first_stat = FIRST_STAT_REGISTER_IN_KS_CODE,
        .last_spare = LAST_SPARE_REGISTERS_IN_KS_CODE,
        .first_local_ks = FIRST_LOCAL_REGISTER_IN_KS_CODE,
        .last_local_ks = LAST_LOCAL_REGISTER_IN_KS_CODE,
        .num_local = NUMBER_OF_LOCAL_REGISTERS,
        .first_local = FIRST_LOCAL_REGISTER,
    });
}

fn isAtEndOfProgram(step: [*c]const u8) bool_t {
    return @intFromBool(frontier_manage.checkOpCodeOfStep(step, ITM_END));
}

fn absI32(x: i32) i32 {
    return if (x < 0) -x else x;
}

// ===========================================================================
// fnGoto
// ===========================================================================
pub export fn fnGoto(label: u16) callconv(.c) void {
    if (tam.mode != 0 or calcMode != CM_PEM) {
        if (dynamicMenuItem >= 0) {
            goToGlobalStep(label);
            return;
        }

        // Local Label 00 to 99 and A to l
        if (label <= LAST_LOCAL_LABEL) {
            // Search forwward for the the local label in the current program
            var labelFound: bool = false;
            var firstLabel: u16 = 0;
            var nextLabel: u16 = 0;
            var lbl: u16 = 0;

            while (lbl < numberOfLabels) : (lbl += 1) {
                if (labelList[lbl].program > @as(i16, @bitCast(currentProgramNumber))) { // After the current program
                    break;
                }
                if (labelList[lbl].program == @as(i16, @bitCast(currentProgramNumber))) { // Within the current progrm
                    if (labelList[lbl].step < 0 and labelList[lbl].labelPointer[0] == label and (labelList[lbl].labelPointer - 1)[0] == ITM_LBL) { // Is a local label and is the searched label
                        if (!labelFound) { // First label occurence in the current program
                            firstLabel = lbl;
                            labelFound = true;
                        }
                        // C holds this in a uint16_t, so the step difference is
                        // reduced mod 65536 before the comparison and both sides
                        // of the test are 16-bit. Widening either one picks a
                        // different duplicate label past step 65535.
                        const labelLocalStepNumber: u16 = @truncate(@as(u32, @bitCast((-labelList[lbl].step) - programList[currentProgramNumber - 1].step + 1)));
                        if (labelLocalStepNumber > currentLocalStepNumber) {
                            nextLabel = lbl; // First label occurence after the current program step
                            break;
                        }
                    }
                }
            }
            // Goto local label found, if any
            if (labelFound) { // If a local label found in the program
                lbl = if (nextLabel != 0) nextLabel else firstLabel; // Will goto the first found label label after current program step or the first found label in teh program
                if (programRunStop == PGM_RUNNING) {
                    // Same narrowing as the search above: the assignment to a
                    // uint16_t truncates in C.
                    currentLocalStepNumber = @truncate(@as(u32, @bitCast((-labelList[lbl].step) - programList[currentProgramNumber - 1].step + 1)));
                    currentStep = labelList[lbl].labelPointer - 1;
                } else {
                    goToGlobalStep(@intCast(-labelList[lbl].step));
                }
                return;
            }

            frontier_error.displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                if (label < REGISTER_X_IN_KS_CODE) {
                    abi.fmtBufZ(errorMessage[0..512], "there is no local label {d:0>2} in current program", .{label});
                } else {
                    // 100..111 name the labels A..L, 112..123 the labels a..l.
                    const letter: u8 = if (label <= LAST_UC_LOCAL_LABEL)
                        'A' + @as(u8, @intCast(label - REGISTER_X_IN_KS_CODE))
                    else
                        'a' + @as(u8, @intCast(label - FIRST_LC_LOCAL_LABEL));
                    abi.fmtBufZ(errorMessage[0..512], "there is no local label {c} in current program", .{letter});
                }
                c_moreInfoOnError("In function fnGoto:", errorMessage, null, null);
            }
        } else if (label >= FIRST_LABEL and label <= LAST_LABEL) { // Global or local named label
            if ((label - FIRST_LABEL) < numberOfLabels) {
                goToGlobalStep(absI32(@as(i16, @truncate(labelList[label - FIRST_LABEL].step))));
                return;
            } else {
                frontier_error.displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
                if (comptime extra_info) {
                    abi.fmtBufZ(errorMessage[0..512], "label ID {d} out of range", .{label - FIRST_LABEL});
                    c_moreInfoOnError("In function fnGoto:", errorMessage, null, null);
                }
            }
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "invalid parameter {d}", .{label});
                c_moreInfoOnError("In function fnGoto:", errorMessage, null, null);
            }
        }
    } else {
        frontier_manage.insertStepInProgram(@intCast(ITM_GTO));
    }
}

// ===========================================================================
// goToGlobalStep
// ===========================================================================
pub export fn goToGlobalStep(step_arg: i32) callconv(.c) void {
    var step = step_arg;

    if (dynamicMenuItem >= 0) {
        var dupNum: i16 = 0;
        const localLabel: bool = (softmenu[@intCast(softmenuStack[1].softmenuId)].menuItem == -MNU_TAMLOCALLABEL);
        const labelName: [*c]u8 = frontier_softmenus.dynmenuGetLabelWithDup(dynamicMenuItem, &dupNum);

        if (labelName[0] == 0) {
            return;
        }
        if ((softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem != -MNU_PROG) and (softmenu[@intCast(softmenuStack[0].softmenuId)].menuItem != -MNU_PROGS)) { // Don't apply the dupNum logic in configurable menus
            dupNum = 0;
        }
        const lbl: calcRegister_t = frontier_manage.findNamedLabelWithDuplicate(labelName, dupNum, if (localLabel) frontier_manage.LOCAL_LABELS else frontier_manage.GLOBAL_LABELS);
        if (lbl == INVALID_VARIABLE) {
            return;
        }
        step = absI32(labelList[@as(u16, @intCast(lbl)) - FIRST_LABEL].step);
    }

    // defineCurrentProgramFromGlobalStepNumber takes an int16_t and
    // currentLocalStepNumber is a uint16_t: C narrows both silently, so both
    // narrowings here keep the low bits instead of trapping.
    frontier_manage.defineCurrentProgramFromGlobalStepNumber(@truncate(step));
    currentLocalStepNumber = @truncate(@as(u32, @bitCast(step - programList[currentProgramNumber - 1].step + 1)));

    var stepPointer: [*c]u8 = beginOfCurrentProgram;
    step = 1;
    while (true) {
        if (step == currentLocalStepNumber) {
            currentStep = stepPointer;
            break;
        }

        stepPointer = frontier_next_step.findNextStep(stepPointer);
        step += 1;
    }

    if (currentLocalStepNumber >= 3) {
        firstDisplayedLocalStepNumber = currentLocalStepNumber - 3;
        const numberOfSteps: u16 = frontier_manage.getNumberOfSteps();
        if (@as(i32, firstDisplayedLocalStepNumber) + 6 > numberOfSteps) { // C adds in int
            var i: i32 = 3 + @as(i32, currentLocalStepNumber) - @as(i32, numberOfSteps);
            while (i > 0) : (i -= 1) {
                if (firstDisplayedLocalStepNumber > 0) {
                    firstDisplayedLocalStepNumber -= 1;
                }
            }
        }
        frontier_next_step.defineFirstDisplayedStep();
    } else {
        firstDisplayedLocalStepNumber = 0;
        firstDisplayedStep = beginOfCurrentProgram;
    }
}

// ===========================================================================
// goToPgmStep
// ===========================================================================
pub export fn goToPgmStep(program: u16, step: u16) callconv(.c) void {
    const globalStepNumber: i32 = programList[program - 1].step;
    goToGlobalStep(globalStepNumber + step - 1);
}

// ===========================================================================
// fnGotoDot
// ===========================================================================
pub export fn fnGotoDot(globalStepNumber: u16) callconv(.c) void {
    goToGlobalStep(@as(i16, @bitCast(globalStepNumber)));
}

// ===========================================================================
// fnExecute
// ===========================================================================
pub export fn fnExecute(label: u16) callconv(.c) void {
    if (programRunStop == PGM_RUNNING) {
        const oldCurrentSubroutineLevelData = currentSubroutineLevelData;
        allSubroutineLevels.numberOfSubroutineLevels += 1;
        currentSubroutineLevelData = if (isMemoryBlockAvailable(RAM_RESERVE_IN_BLOCKS, 1, 0.0)) abi.allocC47BlocksFor(subroutineLevelHeader_t, 3) else null;
        if (currentSubroutineLevelData != null) {
            oldCurrentSubroutineLevelData.?.ptrToNextLevel = toC47MemPtr(currentSubroutineLevelData);
            cur().returnProgramNumber = @bitCast(currentProgramNumber);
            cur().returnLocalStep = currentLocalStepNumber;
            cur().numberOfLocalRegisters = 0; // No local register
            cur().numberOfLocalFlags = 0; // No local flags
            cur().subroutineLevel = allSubroutineLevels.numberOfSubroutineLevels - 1;
            cur().ptrToNextLevel = C47_NULL;
            cur().ptrToPreviousLevel = toC47MemPtr(oldCurrentSubroutineLevelData);
            currentLocalFlags = null;
            currentLocalRegisters = null;

            fnGoto(label);
            dynamicMenuItem = -1;
            if (lastErrorCode != ERROR_NONE) {
                fnReturn(0);
                frontier_next_step.fnBack(1);
            }
        } else {
            // OUT OF MEMORY
            // May occur if nested too deeply: we don't have tail recursion optimization
            currentSubroutineLevelData = oldCurrentSubroutineLevelData;
            allSubroutineLevels.numberOfSubroutineLevels -= 1;
            frontier_error.displayCalcErrorMessage(ERROR_RAM_FULL, ERR_REGISTER_LINE);
        }
    } else {
        fnGoto(label);
        dynamicMenuItem = -1;
        if (lastErrorCode == ERROR_NONE) {
            if (tam.mode != 0) {
                frontier_tam.leaveTamModeIfEnabled();
                frontier_screen.refreshScreen(2);
            }
            runProgram(0, INVALID_VARIABLE);
        }
    }
}

pub export fn fnExecutePlusSkip(label: u16) callconv(.c) void {
    fnExecute(label);
    if ((programRunStop == PGM_RUNNING) and (lastErrorCode == ERROR_NONE)) {
        cur().returnLocalStep += 1;
    }
}

// ===========================================================================
// fnReturn
// ===========================================================================
pub export fn fnReturn(skip: u16) callconv(.c) void {
    var oldCurrentSubroutineLevelData = currentSubroutineLevelData;
    var sizeToBeFreedInBlocks: u16 = undefined;

    // Cancel INPUT
    if (currentInputVariable != INVALID_VARIABLE) {
        currentInputVariable = INVALID_VARIABLE;
        screenUpdatingMode = SCRUPD_AUTO; // &= ~SCRUPD_MANUAL_STATUSBAR;
        frontier_screen.refreshScreen(3);
        rom.lcd_refresh();
    }

    // A subroutine is running
    if (cur().subroutineLevel > 0) {
        if (programRunStop == PGM_RUNNING) {
            currentProgramNumber = @bitCast(cur().returnProgramNumber);
            currentLocalStepNumber = cur().returnLocalStep + 1;
            frontier_next_step.defineCurrentStep();
        } else {
            const returnGlobalStepNumber: u16 = @truncate(@as(u32, @bitCast(@as(i32, cur().returnLocalStep) + programList[@as(u16, @bitCast(cur().returnProgramNumber)) - 1].step))); // the next step
            goToGlobalStep(returnGlobalStepNumber);
        }

        if (skip > 0 and isAtEndOfProgram(currentStep) == 0 and !frontier_manage.isAtEndOfPrograms(currentStep)) {
            currentLocalStepNumber += 1;
            currentStep = frontier_next_step.findNextStep(currentStep);
        }
        if (cur().numberOfLocalRegisters > 0) {
            allocateLocalRegisters(0);
            oldCurrentSubroutineLevelData = currentSubroutineLevelData;
        }
        sizeToBeFreedInBlocks = toBlocks(@as(u32, @sizeOf(subroutineLevelHeader_t)) + @as(u32, @sizeOf(localFlags_t)) * @intFromBool(cur().numberOfLocalFlags > 0));
        currentSubroutineLevelData = levelAt(cur().ptrToPreviousLevel);
        freeC47Blocks(oldCurrentSubroutineLevelData, sizeToBeFreedInBlocks);
        cur().ptrToNextLevel = C47_NULL;
        allSubroutineLevels.numberOfSubroutineLevels -= 1;

        currentLocalFlags = if (cur().numberOfLocalFlags == 0) null else localFlagsAfterHeader(cur());
        currentLocalRegisters = if (cur().numberOfLocalRegisters == 0 or cur().numberOfLocalFlags == 0) null else localRegistersAfterFlags(currentLocalFlags.?);
    }

    // Not in a subroutine
    else {
        dynamicMenuItem = -1; // to ensure return is correctly executed when picked from a dynamc menu
        if ((lastFunc == ITM_RTNSTP) and (programRunStop == PGM_RUNNING)) { // 42 RTN rest on the instruction after the RTN when executed in a program
            // Rest one step past this RTN
            var rtnGlobalStep: i32 = 1;
            var stepScan: [*c]u8 = beginOfProgramMemory;
            while (stepScan != null and @intFromPtr(stepScan) < @intFromPtr(currentStep)) : (stepScan = frontier_next_step.findNextStep(stepScan)) {
                rtnGlobalStep += 1;
            }
            goToGlobalStep(rtnGlobalStep + 1); // rest on the instruction after the RTN (next routine in the same main program)
        } else {
            goToPgmStep(currentProgramNumber, 1);
            pemCursorIsZerothStep = 1;
        }
        cleanLocalFlagsAndRegisters();
    }
}

// ===========================================================================
// fn42Return
// ===========================================================================
pub export fn fn42Return(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const previousLastFunc = lastFunc;
    lastFunc = ITM_RTNSTP;
    fnReturn(0);
    lastFunc = previousLastFunc;
}

// ===========================================================================
// cleanLocalFlagsAndRegisters
// ===========================================================================
pub export fn cleanLocalFlagsAndRegisters() callconv(.c) void {
    if (cur().numberOfLocalRegisters > 0) {
        allocateLocalRegisters(0);
    }
    if (cur().numberOfLocalFlags > 0) {
        reduceC47Blocks(
            cur(),
            toBlocks(@as(u32, @sizeOf(subroutineLevelHeader_t)) + @as(u32, @sizeOf(localFlags_t))),
            toBlocks(@as(u32, @sizeOf(subroutineLevelHeader_t))),
        );
        cur().numberOfLocalFlags = 0;
    }
    currentLocalFlags = null;
    currentLocalRegisters = null;
}

// ===========================================================================
// fnRunProgram / fnStopProgram
// ===========================================================================
pub export fn fnRunProgram(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (currentInputVariable != INVALID_VARIABLE) {
        if (currentInputVariable & 0x8000 != 0) {
            fnDropY(NOPARAM);
        }
        frontier_store.fnStore(currentInputVariable & 0x3fff);
        currentInputVariable = INVALID_VARIABLE;
    }
    dynamicMenuItem = -1;
    runProgram(0, INVALID_VARIABLE);
}

pub export fn fnStopProgram(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    programRunStop = PGM_WAITING;
    screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
    //  refreshStatusBar();
}

pub export fn fnFinish(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (programRunStop != PGM_RUNNING) { // FINISH keyed in by hand has no string argument, so it does nothing, as REM does
        return;
    }
    const msg = tmpStringLabelOrVariableName;
    var len: usize = 0;
    while (msg[len] != 0) { // copy up to the errorMessage byte limit, stopping on a glyph boundary
        const step: usize = if (msg[len] & 0x80 != 0) 2 else 1;
        if (len + step >= ERROR_MESSAGE_LENGTH) {
            break;
        }
        len += step;
    }
    @memcpy(errorMessage[0..len], msg[0..len]);
    errorMessage[len] = 0;
    if (len > 0) { // an empty string shows no message; the termination below still runs
        temporaryInformation = TI_FINISH;
    }
    const theProgram = currentProgramNumber; // the FINISH op's own program, read before the unwind moves the pointer
    frontier_structured.forClearLoops(); // every open FOR gives up its row and its two local registers
    while (cur().subroutineLevel > 0) { // every subroutine that has not returned is unwound, the same as an error does
        fnReturn(0);
    }
    cleanLocalFlagsAndRegisters(); // the level the run started in gives up its locals
    programRunStop = PGM_STOPPED; // terminated, not paused: the ! icon is cleared and R/S does not resume it
    goToPgmStep(theProgram, 1); // the step pointer sits at the top of that program
}

fn _executeWithIndirectRegister(paramAddress: [*c]u8, op: u16) void {
    const opParam: u8 = paramAddress[0];
    const tryAllocate: bool_t = isFunctionAllowingNewVariable(op);
    if (opParam <= LAST_SPARE_REGISTERS_IN_KS_CODE) { // Local register from .00 to .98
        const realParam: i16 = indirectAddressing(regKStoC(opParam), frontier_items.indirectionType(op), @intCast(indexOfItems[op].tamMinMax >> TAM_MAX_BITS), @intCast(indexOfItems[op].tamMinMax & TAM_MAX_MASK), tryAllocate);
        if (realParam != FAILED_INDIRECTION) {
            frontier_items.reallyRunFunction(@bitCast(op), @bitCast(realParam));
        }
    } else {
        // sprintf(tmpString, ...): bug-path, dropped.
    }
}

fn _executeWithIndirectVariable(stringAddress: [*c]u8, op: u16) void {
    const tryAllocate: bool_t = isFunctionAllowingNewVariable(op);
    frontier_decode.getStringLabelOrVariableName(stringAddress);
    const regist: calcRegister_t = findNamedVariable(tmpStringLabelOrVariableName);
    if (regist != INVALID_VARIABLE) {
        const realParam: i16 = indirectAddressing(regist, frontier_items.indirectionType(op), @intCast(indexOfItems[op].tamMinMax >> TAM_MAX_BITS), @intCast(indexOfItems[op].tamMinMax & TAM_MAX_MASK), tryAllocate);
        if (realParam != FAILED_INDIRECTION) {
            frontier_items.reallyRunFunction(@bitCast(op), @bitCast(realParam));
        }
    } else {
        frontier_error.displayCalcErrorMessage(ERROR_UNDEF_SOURCE_VAR, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "string '{s}' is not a named variable", .{std.mem.span(tmpStringLabelOrVariableName)});
            c_moreInfoOnError("In function _executeWithIndirectVariable:", errorMessage, null, null);
        }
    }
}

fn _executeOp(paramAddress_arg: [*c]u8, op: u16, paramMode: u16) void {
    var paramAddress = paramAddress_arg;
    const opParam: u8 = paramAddress[0];
    paramAddress += 1;
    const tryAllocate: bool_t = isFunctionAllowingNewVariable(op);

    switch (paramMode) {
        PARAM_DECLARE_LABEL => {
            // nothing to do
        },

        PARAM_LABEL => {
            if (opParam <= LAST_LOCAL_LABEL) { // Local label from 00 to 99 or from A to l
                frontier_items.reallyRunFunction(@bitCast(op), opParam);
            } else if ((opParam == STRING_LABEL_VARIABLE) or (opParam == LOCAL_LABEL_VARIABLE)) {
                frontier_decode.getStringLabelOrVariableName(paramAddress);
                const label: calcRegister_t = frontier_manage.findNamedLabel(tmpStringLabelOrVariableName, opParam);
                if (label != INVALID_VARIABLE or op == ITM_LBLQ) {
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(label));
                } else {
                    frontier_error.displayCalcErrorMessage(ERROR_LABEL_NOT_FOUND, ERR_REGISTER_LINE);
                    if (comptime extra_info) {
                        abi.fmtBufZ(errorMessage[0..512], "string '{s}' is not a named label", .{std.mem.span(tmpStringLabelOrVariableName)});
                        c_moreInfoOnError("In function _executeOp:", errorMessage, null, null);
                    }
                }
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // sprintf(tmpString, ...): bug-path, dropped.
            }
        },

        PARAM_FLAG => {
            if (opParam <= LAST_LOCAL_FLAG) { // Global flag 00..99, Lettered X..K, or Local .00..31
                frontier_items.reallyRunFunction(@bitCast(op), opParam);
            } else if (FLAG_M <= opParam and opParam < FLAG_W) { // Lettered flag from M to W
                frontier_items.reallyRunFunction(@bitCast(op), opParam);
            } else if (opParam == SYSTEM_FLAG_NUMBER) {
                if (paramAddress[0] < 64) { // first 64 system flags
                    frontier_items.reallyRunFunction(@bitCast(op), indexOfItems[@as(usize, paramAddress[0]) + SFL_TDM24].param);
                } else { // other system flags
                    frontier_items.reallyRunFunction(@bitCast(op), indexOfItems[@as(usize, paramAddress[0] & 0x3f) + SFL_MONIT].param);
                }
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // bug-path, dropped.
            }
        },

        PARAM_NUMBER_8 => {
            if (opParam <= (indexOfItems[op].tamMinMax & TAM_MAX_MASK)) { // Value from 0 to 99
                frontier_items.reallyRunFunction(@bitCast(op), opParam);
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // bug-path, dropped.
            }
        },

        PARAM_NUMBER_8_16 => {
            if (opParam <= 249) { // Value from 0 to 249
                frontier_items.reallyRunFunction(@bitCast(op), opParam);
            } else if (opParam == CNST_BEYOND_250) { // Value from 250 to 499
                frontier_items.reallyRunFunction(@bitCast(op), 250 + @as(u16, paramAddress[0]));
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // bug-path, dropped.
            }
        },

        PARAM_NUMBER_16 => {
            if (frontier_items.isFunctionOldParam16(op) != 0) { // original Param16 without indirection (little endian parameter)
                frontier_items.reallyRunFunction(@bitCast(op), @as(u16, opParam) +% 256 *% @as(u16, paramAddress[0]));
            } else { // new Param16 with indirection (big endian parameter)
                if (opParam == INDIRECT_REGISTER) {
                    _executeWithIndirectRegister(paramAddress, op);
                } else if (opParam == INDIRECT_VARIABLE) {
                    _executeWithIndirectVariable(paramAddress, op);
                } else {
                    frontier_items.reallyRunFunction(@bitCast(op), (@as(u16, opParam) *% 256) +% @as(u16, paramAddress[0]));
                }
            }
        },

        PARAM_REGISTER, PARAM_COMPARE => {
            if (opParam <= LAST_SPARE_REGISTERS_IN_KS_CODE) { // Global 00..99, Lettered X..K, or Local .00..98
                if (frontier_store.regInRange(@bitCast(regKStoC(opParam)))) {
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(regKStoC(opParam)));
                }
            } else if (opParam == STRING_LABEL_VARIABLE) {
                frontier_decode.getStringLabelOrVariableName(paramAddress);
                var regist: calcRegister_t = findNamedVariable(tmpStringLabelOrVariableName);
                if (tryAllocate != 0) {
                    // Reuses the regist from findNamedVariable above; on a failed allocation regist stays INVALID_VARIABLE and is passed on.
                    if (regist == INVALID_VARIABLE) {
                        regist = allocateNamedVariableOnMiss(tmpStringLabelOrVariableName);
                    }
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(regist));
                } else if (regist != INVALID_VARIABLE) {
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(regist));
                } else {
                    frontier_error.displayCalcErrorMessage(ERROR_UNDEF_SOURCE_VAR, ERR_REGISTER_LINE);
                    if (comptime extra_info) {
                        abi.fmtBufZ(errorMessage[0..512], "string '{s}' is not a named variable", .{std.mem.span(tmpStringLabelOrVariableName)});
                        c_moreInfoOnError("In function _executeOp:", errorMessage, null, null);
                    }
                }
            } else if (paramMode == PARAM_COMPARE and opParam == VALUE_0) {
                _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, @bitCast(amNone));
                real34SetZero(reg34(TEMP_REGISTER_1));
                frontier_items.reallyRunFunction(@bitCast(op), TEMP_REGISTER_1);
            } else if (paramMode == PARAM_COMPARE and opParam == VALUE_1) {
                _ = reallocateRegister(TEMP_REGISTER_1, dtReal34, 0, @bitCast(amNone));
                real34SetOne(reg34(TEMP_REGISTER_1));
                frontier_items.reallyRunFunction(@bitCast(op), TEMP_REGISTER_1);
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // bug-path, dropped.
            }
        },

        PARAM_MENU => {
            if (opParam == STRING_LABEL_VARIABLE) {
                frontier_decode.getStringLabelOrVariableName(paramAddress);
                const menu_id: i16 = frontier_softmenus.findMenu(tmpStringLabelOrVariableName);
                if (tryAllocate != 0) {
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(findOrAllocateNamedVariable(tmpStringLabelOrVariableName)));
                } else if (menu_id != INVALID_MENU) {
                    frontier_items.reallyRunFunction(@bitCast(op), @bitCast(menu_id));
                } else {
                    frontier_error.displayCalcErrorMessage(ERROR_UNDEF_MENU, ERR_REGISTER_LINE);
                    if (comptime extra_info) {
                        abi.fmtBufZ(errorMessage[0..512], "string '{s}' is not a menu name", .{std.mem.span(tmpStringLabelOrVariableName)});
                        c_moreInfoOnError("In function _executeOp:", errorMessage, null, null);
                    }
                }
            } else if (opParam == INDIRECT_REGISTER) {
                _executeWithIndirectRegister(paramAddress, op);
            } else if (opParam == INDIRECT_VARIABLE) {
                _executeWithIndirectVariable(paramAddress, op);
            } else {
                // bug-path, dropped.
            }
        },

        PARAM_SKIP_BACK, PARAM_SHUFFLE => {
            frontier_items.reallyRunFunction(@bitCast(op), opParam);
        },

        else => {
            // sprintf(tmpString, "paramMode %u is not valid"): bug-path, dropped.
        },
    }
}

// The refused literal's hint: the program and step it sits on, ahead of the
// sentence already in the first half of errorMessage.
fn putLiteralStepHint() void {
    abi.fmtBufZ(errorMessage[ERROR_MESSAGE_LENGTH / 2 .. ERROR_MESSAGE_LENGTH], "program {d}, step {d}:", .{ currentProgramNumber, currentLocalStepNumber });
    c_moreInfoOnError("In function _putLiteral:", errorMessage + ERROR_MESSAGE_LENGTH / 2, errorMessage, null);
}

fn _putLiteral(literalAddress_arg: [*c]u8) void {
    var literalAddress = literalAddress_arg;
    const kind: u8 = literalAddress[0];
    literalAddress += 1;
    switch (kind) {
        BINARY_SHORT_INTEGER => {
            const base: u8 = literalAddress[0];
            literalAddress += 1;

            if (abi.config_bounds.isShortIntegerBase(base)) {
                liftStack();
                setSystemFlag(FLAG_ASLIFT);
                _ = reallocateRegister(REGISTER_X, dtShortInteger, 0, base);
                _ = frontier_char_string.xcopy(getRegisterDataPointer(REGISTER_X), literalAddress, toBytes(SHORT_INTEGER_SIZE_IN_BLOCKS));
            } else {
                frontier_error.displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, ERR_REGISTER_LINE);
                if (comptime extra_info) {
                    abi.fmtBufZ(errorMessage[0 .. ERROR_MESSAGE_LENGTH / 2], "base {d}, the base of the integer must be from 2 to 16!", .{base});
                    putLiteralStepHint();
                }
            }
        },

        BINARY_REAL34 => {
            var realLiteral: real34_t = undefined;
            _ = frontier_char_string.xcopy(&realLiteral, literalAddress, REAL34_SIZE_IN_BYTES);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            frontier_register_value_conversions.convertReal34ToReal34Register(&realLiteral, REGISTER_X);
        },

        BINARY_COMPLEX34 => {
            var complexLiteral: complex34_t = undefined;
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtComplex34, 0, @bitCast(amNone));
            _ = frontier_char_string.xcopy(&complexLiteral.real, literalAddress, REAL34_SIZE_IN_BYTES);
            _ = frontier_char_string.xcopy(&complexLiteral.imag, literalAddress + REAL34_SIZE_IN_BYTES, REAL34_SIZE_IN_BYTES);
            complex34Copy(&complexLiteral, regComplex34(REGISTER_X));
        },

        STRING_SHORT_INTEGER => {
            const base: u8 = literalAddress[0];
            var val: mpz_struct = undefined;
            mpz_init(&val);

            frontier_decode.getStringLabelOrVariableName(literalAddress + 1);
            // The digits have no value in a base outside 2 to 16, so the literal is refused, as closeNIM refuses it: another base would give another number.
            if (abi.config_bounds.isShortIntegerBase(base) and stringToLongInteger(tmpStringLabelOrVariableName, base, &val) == 0) { // every digit is valid in the base
                liftStack();
                setSystemFlag(FLAG_ASLIFT);
                frontier_register_value_conversions.convertLongIntegerToShortIntegerRegister(&val, literalAddress[0], REGISTER_X);
            } else {
                frontier_error.displayCalcErrorMessage(ERROR_INVALID_INTEGER_INPUT, ERR_REGISTER_LINE);
                if (comptime extra_info) {
                    abi.fmtBufZ(errorMessage[0 .. ERROR_MESSAGE_LENGTH / 2], "string {s} contain a digit not allowed in base {d}!", .{ std.mem.span(tmpStringLabelOrVariableName), base });
                    putLiteralStepHint();
                }
            }

            mpz_clear(&val);
        },

        STRING_LONG_INTEGER => {
            var val: mpz_struct = undefined;
            mpz_init(&val);

            frontier_decode.getStringLabelOrVariableName(literalAddress);
            _ = stringToLongInteger(tmpStringLabelOrVariableName, 10, &val);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&val, REGISTER_X);

            mpz_clear(&val);
        },

        STRING_REAL34 => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
        },

        STRING_UNIT_REAL34 => {
            // The number before the underscore lands in X as a plain real, and the unit
            // typed after it is attached as UENTRY does; L is not touched. A build
            // without the algebra lands the number alone, as with a unit value from a
            // state file.
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            const underscore = strchr(tmpStringLabelOrVariableName, '_');
            if (underscore != null) {
                underscore[0] = 0;
            }
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            if (option_unit_algebra and underscore != null) {
                unitAttachTyped(underscore + 1);
            }
        },

        STRING_ANGLE_RADIAN, STRING_ANGLE_GRAD, STRING_ANGLE_DEGREE, STRING_ANGLE_MULTPI => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            const tmpAngle: angularMode_t = switch ((literalAddress - 1)[0]) {
                STRING_ANGLE_RADIAN => amRadian,
                STRING_ANGLE_GRAD => amGrad,
                STRING_ANGLE_DEGREE => amDegree,
                STRING_ANGLE_MULTPI => amMultPi,
                else => amNone,
            };
            setRegisterAngularMode(REGISTER_X, tmpAngle);
        },

        STRING_COMPLEX34 => {
            var imag: [*c]u8 = tmpStringLabelOrVariableName;
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            while (imag[0] != 'i' and imag[0] != 0) {
                imag += 1;
            }
            if (imag[0] == 'i') {
                if (@intFromPtr(imag) > @intFromPtr(tmpStringLabelOrVariableName) and (imag - 1)[0] == '-') {
                    imag[0] = '-';
                    (imag - 1)[0] = 0;
                } else if (@intFromPtr(imag) > @intFromPtr(tmpStringLabelOrVariableName) and (imag - 1)[0] == '+') {
                    imag[0] = 0;
                    (imag - 1)[0] = 0;
                    imag += 1;
                } else {
                    imag[0] = 0;
                }
            }
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtComplex34, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            stringToReal34(imag, regImag34(REGISTER_X));
        },

        STRING_LABEL_VARIABLE => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtString, toBlocks(@as(u32, @intCast(stringByteLength(tmpStringLabelOrVariableName) + 1))), @bitCast(amNone));
            _ = frontier_char_string.xcopy(regStringData(REGISTER_X), tmpStringLabelOrVariableName, @intCast(stringByteLength(tmpStringLabelOrVariableName) + 1));
        },

        STRING_DATE => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtDate, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            frontier_date_time.julianDayToInternalDate(reg34(REGISTER_X), reg34(REGISTER_X));
        },

        STRING_TIME => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amNone));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            frontier_date_time.hmmssInRegisterToSeconds(REGISTER_X);
        },

        STRING_ANGLE_DMS => {
            frontier_decode.getStringLabelOrVariableName(literalAddress);
            liftStack();
            setSystemFlag(FLAG_ASLIFT);
            _ = reallocateRegister(REGISTER_X, dtReal34, 0, @bitCast(amDMS));
            stringToReal34(tmpStringLabelOrVariableName, reg34(REGISTER_X));
            frontier_conversion_angles.real34FromDmsToDeg(reg34(REGISTER_X), reg34(REGISTER_X));
        },

        else => {
            // !DMCP_BUILD printf bug message: omitted (host-only diagnostic, no
            // control-flow effect).
        },
    }
}

fn real34Copy(src: *const real34_t, dst: *real34_t) void {
    dst.* = src.*;
}
const complex34Copy = abi.complex34Copy;
const regComplex34 = abi.registerComplex34;
fn stringToLongInteger(source: [*c]const u8, radix: i32, destination: *mpz_struct) i32 {
    return mpz_set_str(destination, source, radix);
}

// ===========================================================================
// executeOneStep
// ===========================================================================
pub export fn executeOneStep(step_arg: [*c]u8) callconv(.c) i16 {
    var step = step_arg;
    const stepBegin = step_arg;
    var op: u16 = undefined;

    op = step[0];
    step += 1;
    if (op & 0x80 != 0) {
        op &= 0x7f;
        op <<= 8;
        op |= step[0];
        step += 1;
    }

    // Stop before the trace below and the switch, both of which index indexOfItems[op].
    if (op >= LAST_ITEM and op != 0x7fff) { // 0x7fff is .END., handled by its own case
        frontier_error.displayCalcErrorMessage(ERROR_UNDEFINED_OPCODE, ERR_REGISTER_LINE);
        return 0;
    }

    // TRACE mode prints the step it is about to run. The PC_BUILD+DEBUG_EXECUTE
    // console trace beside it in the C is not built here.
    if (comptime ir_printing) frontier_print.printTrace(@bitCast(op), NOPARAM);

    switch (op) {
        ITM_GTO, ITM_XEQ, ITM_BACK, ITM_CASE, ITM_SKIP => {
            const previousErrorCodeMeM: u8 = previousErrorCode;
            _executeOp(step, op, (indexOfItems[op].status & PTP_STATUS) >> 9);
            previousErrorCode = previousErrorCodeMeM;
            return -1;
        },

        ITM_RTN, ITM_END, ITM_RTNP1, ITM_RTNSTP => {
            frontier_items.runFunction(@bitCast(op));
            return 0;
        },

        ITM_IF, //  2920
        ITM_ELSE, //  2921
        ITM_ENDIF, //  2922
        ITM_DO, //  2924
        ITM_WHILE, //  2925
        ITM_ENDDO, //  2926
        ITM_REPEAT, //  2935
        ITM_UNTIL, //  2936
        => {
            _executeOp(step, op, PARAM_SKIP_BACK); // each carries the number of its structure, an operand type with no indirect form
            return -1;
        },

        ITM_NEXT => { //  2928
            _executeOp(step, op, PARAM_REGISTER); // NEXT places the step pointer itself, back to its FOR on a further pass and past itself on the last one
            return -1;
        },

        ITM_FORTOP => { //  2938
            _executeOp(step, op, PARAM_REGISTER); // FORTOP places the step pointer itself, into the body or past its NEXT when the start is already past the end
            return -1;
        },

        0x7fff => { // .END.
            screenUpdatingMode = SCRUPD_AUTO;
            fnReturn(0);
            return 0;
        },

        ITM_SOLVE, ITM_CSOLVE => {
            currentSolverStatus &= ~SOLVER_STATUS_USES_FORMULA;
            _executeOp(step, op, PARAM_REGISTER);
            if (temporaryInformation == TI_SOLVER_FAILED) {
                if (lastErrorCode == ERROR_SOLVER_ABORT or lastErrorCode == ERROR_NESTING_TOO_DEEP) {
                    // Keep the error so the loop halts on the SOLVE step, as INT
                    // does; this is an abort, not a root that was not found.
                    return 0;
                }
                lastErrorCode = ERROR_NONE;
                // A STRUCT token next takes the step: an IF or WHILE reports the missing
                // condition, and the other four must not be skipped.
                return if (frontier_structured.structNoLegacySkip(stepBegin) != 0) 1 else 2;
            } else {
                return 1;
            }
        },

        else => {
            switch (indexOfItems[op].status & PTP_STATUS) {
                PTP_NONE => {
                    frontier_items.runFunction(@bitCast(op));
                },

                PTP_DECLARE_LABEL => {
                    return 1;
                },

                PTP_DISABLED => {
                    frontier_error.displayCalcErrorMessage(ERROR_NON_PROGRAMMABLE_COMMAND, ERR_REGISTER_LINE);
                    if (comptime extra_info) {
                        // Four arguments: moreInfoOnError prints one line each,
                        // so the operator sees the offending item's name.
                        c_moreInfoOnError("In function executeOneStep:", "non-programmable function", &indexOfItems[op].itemCatalogName, "appeared in the program!");
                    }
                    return 0;
                },

                PTP_LITERAL => {
                    _putLiteral(step);
                    return 1;
                },

                PTP_REM => {
                    if (op == ITM_42STRING) {
                        const marker = step[0];
                        step += 1;
                        if (marker == STRING_LABEL_VARIABLE) {
                            frontier_decode.getStringLabelOrVariableName(step);
                            frontier_string_funcs.fn42Alpha(NOPARAM);
                        }
                    } else if (op == ITM_42APPEND) {
                        const marker = step[0];
                        step += 1;
                        if (marker == STRING_LABEL_VARIABLE) {
                            if (getRegisterDataType(@bitCast(alphaRegister)) != dtString) {
                                frontier_error.displayCalcErrorMessage(ERROR_NO_STRING_IN_ALPHA_REGISTER, ERR_REGISTER_LINE);
                                if (comptime extra_info) {
                                    abi.fmtBufZ(errorMessage[0..512], "cannot use 42append on {s}", .{std.mem.span(frontier_debug.getRegisterDataTypeName(@bitCast(alphaRegister), true, false))});
                                    c_moreInfoOnError("In function executeOneStep:", errorMessage, null, null);
                                }
                                return 0;
                            }
                            frontier_decode.getStringLabelOrVariableName(step);
                            frontier_string_funcs.fn42Append(NOPARAM);
                        }
                    } else if (op == ITM_FINISH) {
                        const marker = step[0];
                        step += 1;
                        if (marker == STRING_LABEL_VARIABLE) {
                            frontier_decode.getStringLabelOrVariableName(step);
                            fnFinish(NOPARAM);
                            return -1; // fnFinish has stopped the run and set the step pointer; the engine must not advance it
                        }
                    } else {
                        // REM: just ignore it
                    }
                    return 1;
                },

                PTP_KEYG_KEYX => {
                    _executeOp(step, op, PARAM_NUMBER_8);
                },

                else => {
                    _executeOp(step, op, (indexOfItems[op].status & PTP_STATUS) >> 9);
                },
            }
            // IR_PRINTING trace block omitted.
            if (temporaryInformation != TI_TRUE and temporaryInformation != TI_FALSE) { // not a test, so the legacy rule below does not apply
                return 1;
            }
            const fusedOp = frontier_structured.structFusedOp(stepBegin);
            if (fusedOp == 0) {
                // The legacy rule: a false test skips the step after it. A STRUCT token
                // is never skipped, since a skipped ENDDO or ELSE breaks the structure
                // with no message. There is no IF or WHILE after this step, so only the
                // other four have to be asked about.
                return if (temporaryInformation == TI_FALSE and frontier_structured.structStepIsJumpTarget(frontier_next_step.findNextStep(stepBegin)) == 0) 2 else 1;
            }
            // A test with IF or WHILE directly after it runs as one action: that step
            // executes on this pass, from here. Nothing runs between the two steps, so
            // the answer passes straight to it. An IF or WHILE reached any other way has
            // no answer and stops with the error.
            currentStep = frontier_next_step.findNextStep(stepBegin);
            currentLocalStepNumber +%= 1;
            _executeOp(currentStep + 2, fusedOp, PARAM_SKIP_BACK); // both are two-byte op codes, so the number is the third byte
            return -1;
        },
    }
}

// ===========================================================================
// runProgram
// ===========================================================================
// static uint32_t keyPollUptimeSlot inside runProgram (C): the ~128 ms uptime slot last probed.
var keyPollUptimeSlot: u32 = 0;

pub export fn runProgram(singleStep: bool_t, menuLabel: u16) callconv(.c) void {
    const nestedEngine: bool_t = @intFromBool(programRunStop == PGM_RUNNING);
    const startingSubLevel: u16 = if (nestedEngine != 0 and menuLabel == INVALID_VARIABLE) cur().subroutineLevel else 0;
    lastErrorCode = ERROR_NONE;
    hourGlassIconEnabled = 1;
    programRunStop = PGM_RUNNING;
    // a top level run start is a fresh load step, so the first dispatches sample undelayed; solver and
    // grapher evaluations re-enter per evaluation and keep the schedule
    if (nestedEngine == 0 and singleStep == 0 and !getSystemFlag(FLAG_INTING) and !getSystemFlag(FLAG_SOLVING) and !graphAccActive) {
        resetVbatSampleSchedule();
    }

    if (!getSystemFlag(FLAG_INTING) and !getSystemFlag(FLAG_SOLVING) and !graphAccActive) {
        screenUpdatingMode = SCRUPD_AUTO;
        screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
        // After the screenUpdatingMode writes, not before: showHideHourGlass paints the
        // P, and a set SCRUPD_MANUAL_STATUSBAR makes it return without painting.
        frontier_status_bar.showHideHourGlass();
        if (nestedEngine == 0 and singleStep == 0) {
            rom.lcd_refresh(); // a run that draws nothing pushes only the status bar until it stops, so the rows the R/S or XEQ release marked go out
        }
    }

    if (menuLabel != INVALID_VARIABLE) {
        frontier_next_step.fnBack(1);
        if (menuLabel & 0x8000 != 0) {
            fnExecute(menuLabel & 0x7fff);
        } else {
            fnGoto(menuLabel & 0x7fff);
        }
    }

    while (true) {
        var stepsToBeAdvanced: i16 = undefined;
        const subLevel: u16 = cur().subroutineLevel;
        var opCode: u16 = currentStep[0];
        currentInputVariable = INVALID_VARIABLE; // INPUT is already executed
        if (opCode & 0x80 != 0) {
            opCode = (@as(u16, opCode & 0x7F) << 8) | currentStep[1];
        }
        if (temporaryInformation == TI_TRUE or temporaryInformation == TI_FALSE or temporaryInformation == TI_SOLVER_FAILED or (opCode != ITM_RTN and opCode != ITM_RTNSTP and opCode != ITM_STOP and opCode != ITM_END and opCode != ITM_SNAP and opCode != 0x7fff)) {
            temporaryInformation = TI_NO_INFO;
        }
        stepsToBeAdvanced = executeOneStep(currentStep);
        if (lastErrorCode != ERROR_NONE and getSystemFlag(FLAG_IGN1ER)) { // to catch an opcode parameter error detected before reallyRunFunction is called
            lastErrorCode = ERROR_NONE;
            clearSystemFlag(FLAG_IGN1ER);
        }
        if (lastErrorCode == ERROR_NONE) {
            switch (stepsToBeAdvanced) {
                -1 => { // Already the pointer is set
                },

                0 => { // End of the routine
                    if (subLevel == startingSubLevel) {
                        break;
                    }
                },

                else => { // Find the next step
                    if (programRunStop != PGM_STOPPED) {
                        frontier_next_step.fnSkip(@as(u16, @bitCast(stepsToBeAdvanced)) -% 1);
                    }
                },
            }
        } else {
            break;
        }
        // probe the key buffer when the ~128 ms uptime slot changes: the ~1500-cycle probe is skipped in
        // fast loops for a ~94-cycle uptime read, heavy steps keep per-step R/S response, and long
        // operations self-poll via exitKeyWaiting(); the full 32-bit slot compare costs the same as a
        // one-bit flip test and has no alias period: a one-bit test goes blind on any step near an even
        // multiple of 256 ms and then never probes at all
        if (nestedEngine == 0) { // only the outermost engine polls the keyboard; nested engines skip the poll and the uptime read
            const uptimeSlot: u32 = getUptimeMs() >> 7;
            if (uptimeSlot != keyPollUptimeSlot) {
                keyPollUptimeSlot = uptimeSlot;
                const key: c_int = frontier_addons.C47PopKeyNoBuffer(DISPLAY_WAIT_FOR_RELEASE) + 1;
                if (key == 36 or key == 33) { // JM R/S or EXIT
                    programRunStop = PGM_WAITING;
                    screenUpdatingMode = SCRUPD_AUTO;
                    if (getSystemFlag(FLAG_INTING) or getSystemFlag(FLAG_SOLVING)) {
                        frontier_error.displayCalcErrorMessage(ERROR_SOLVER_ABORT, ERR_REGISTER_LINE);
                    }
                    frontier_screen.refreshScreen(1);
                    rom.lcd_refresh();
                    fnTimerStart(TO_KB_ACTV, TO_KB_ACTV, PROGRAM_KB_ACTV);
                    rom.wait_for_key_release(0);
                    _ = rom.key_pop();
                    break;
                } else if (key > 0) {
                    setLastKeyCode(key);
                }
            }
        }
        if (programRunStop != PGM_RUNNING) {
            break;
        }
        if (singleStep != 0) {
            break;
        }
        screenUpdatingMode = SCRUPD_AUTO;
        screenUpdatingMode |= SCRUPD_SKIP_STATUSBAR_ONE_TIME;
    }

    // stopProgram:
    if (programRunStop == PGM_RUNNING and nestedEngine == 0) {
        programRunStop = PGM_STOPPED;
    }
    if (lastErrorCode != ERROR_NONE and nestedEngine == 0 and engineNestingDepth == 0) {
        thereIsSomethingToUndo = 0; // a top-level program stopped by an error leaves the stack at the error point; its launcher (XEQ, R/S) must not undo it to the pre-run state
    }
    if (lastErrorCode == ERROR_RAM_FULL and nestedEngine == 0 and engineNestingDepth == 0) {
        // The return levels are released, so that memory is available again. The program stays at the step of the error.
        const origLocalStepNumber = currentLocalStepNumber;
        const origProgramNumber = currentProgramNumber;
        const origStep = currentStep;
        while (cur().subroutineLevel > 0) {
            fnReturn(0);
        }
        cleanLocalFlagsAndRegisters();
        currentLocalStepNumber = origLocalStepNumber;
        currentProgramNumber = origProgramNumber;
        currentStep = origStep;
    }
    if (programRunStop != PGM_RUNNING) {
        entryStatus &= 0xfe;
    }
    if (nestedEngine == 0) {
        // Force a full statusbar repaint on every halt path and clear the one-time skip bit so the bar is current despite the cadence throttling in reallyRunFunction().
        // A program-set manual statusbar mode is left as is.
        frontier_status_bar.forceSBupdate();
        screenUpdatingMode &= ~SCRUPD_SKIP_STATUSBAR_ONE_TIME;
    }
    if (!getSystemFlag(FLAG_INTING) and !getSystemFlag(FLAG_SOLVING) and !graphAccActive) {
        frontier_status_bar.showHideHourGlass();
        if (temporaryInformation == TI_VIEW_REGISTER) {
            screenUpdatingMode |= SCRUPD_SKIP_STACK_ONE_TIME;
        }
        if (graphToRemainOnScreen != 0 and calcMode == CM_NORMAL) {
            calcMode = CM_GRAPH;
        }
        if (screenUpdatingMode == SCRUPD_AUTO and singleStep == 0) {
            frontier_screen.refreshScreen(4);
        }
    }
    return;
}

// ===========================================================================
// execProgram
// ===========================================================================
pub export fn execProgram(label: u16) callconv(.c) void {
    const origLocalStepNumber: u16 = currentLocalStepNumber;
    // the nested run repoints to the function's program; restore it too so the
    // caller (and the final return to the system) stays in the right program
    const origProgramNumber: u16 = currentProgramNumber;
    const origSubroutineLevel: u16 = cur().subroutineLevel;
    const origStep: [*c]u8 = currentStep;
    fnExecute(label);
    // RPN_GRAPHER belongs in this condition: a program plot runs its function
    // with neither FLAG_INTING nor FLAG_SOLVING set, so without it the nested
    // program is never stepped at all -- fnExecute only positions it. Every
    // sample then came back equal to its own input, which is why a program plot
    // rendered the identity and, with FL_SPCRES clear, overflowed.
    if (programRunStop == PGM_RUNNING and (getSystemFlag(FLAG_INTING) or getSystemFlag(FLAG_SOLVING) or (currentSolverStatus & SOLVER_STATUS_RPN_GRAPHER) != 0)) {
        runProgram(0, INVALID_VARIABLE);
        // fnExecute above pushed one subroutine level to run the body, which the body's own RTN pops. A level still
        // standing here means that RTN was never reached, which is what an error does, so it is popped here: left standing
        // it stops the calling program's own RTN from matching and that program then never ends.
        while (cur().subroutineLevel > origSubroutineLevel) {
            fnReturn(0);
        }
        currentLocalStepNumber = origLocalStepNumber;
        currentProgramNumber = origProgramNumber;
        currentStep = origStep;
    }
}

// ===========================================================================
// fnCheckLabel
// ===========================================================================
pub export fn fnCheckLabel(label_arg: u16) callconv(.c) void {
    var label = label_arg;
    if (dynamicMenuItem >= 0) {
        label = @bitCast(frontier_manage.findNamedLabel(frontier_softmenus.dynmenuGetLabel(dynamicMenuItem), frontier_manage.ALL_LABELS));
    }

    // Local Label 00 to 99 and A to l
    if (label <= LAST_LOCAL_LABEL) {
        // Search for local label
        var lbl: u16 = 0;
        while (lbl < numberOfLabels) : (lbl += 1) {
            if (labelList[lbl].program == @as(i16, @bitCast(currentProgramNumber)) and labelList[lbl].step < 0 and labelList[lbl].labelPointer[0] == label and (labelList[lbl].labelPointer - 1)[0] == ITM_LBL) {
                temporaryInformation = TI_TRUE;
                return;
            }
        }
        temporaryInformation = TI_FALSE;
    } else if (label >= FIRST_LABEL and label <= LAST_LABEL) { // Global named label
        if ((label - FIRST_LABEL) < numberOfLabels) {
            temporaryInformation = TI_TRUE;
            return;
        }
        temporaryInformation = TI_FALSE;
    } else {
        temporaryInformation = TI_FALSE;
    }
}

// ===========================================================================
// fnIsTopRoutine
// ===========================================================================
pub export fn fnIsTopRoutine(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    // A subroutine is running
    if (cur().subroutineLevel > 0) {
        temporaryInformation = TI_FALSE;
    }
    // Not in a subroutine
    else {
        temporaryInformation = TI_TRUE;
    }
}
