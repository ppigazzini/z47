// SPDX-License-Identifier: GPL-3.0-only
const consts = abi.constants;
//
// Zig owner for src/c47/programming/input.c: fnInput, fnVarMnu, fnPause, fnKey,
// fnKeyType, fnPutKey, fnEntryQ and the file-static _getKeyArg. This is a
// faithful, line-by-line port of the C.
//
// fnPause and fnKey run the same body on every build: lcd_refresh,
// wait_for_key_release, key_pop, key_empty, sys_current_ms, sys_delay, sys_sleep,
// sys_timer_start and sys_timer_disable are entries of the DMCP ROM function
// table on firmware and the HAL's functions on host, and the status-bit macros
// (CLR_ST/SET_ST/ST) work on the calc_state word each of them keeps.
// input.c is not reachable from the testSuite; verification is by build/link
// across every target plus the boundary gates.

const std = @import("std");
const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
const old_hw: bool = frontier_build_options.old_hw;
const extra_info: bool = frontier_build_options.extra_info_on_calc_error;
const ir_printing: bool = frontier_build_options.ir_printing;
const code_data_section = abi.codeDataSection(dmcp_build and old_hw);
const printInputPrompt = if (ir_printing) @extern(*const fn (func: u16, regist: u16) callconv(.c) void, .{ .name = "printInputPrompt" }) else {};
const ITM_INPUT: u16 = 43;
// CALCMODEL == USER_R47 (66); the C47 family is 46.
const is_r47: bool = frontier_build_options.calcmodel == 66;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
const bool_t = bool;
const calcRegister_t = i16;
const real34_t = abi.Real34;
const abi = @import("abi"); // shared ABI bindings
const frontier_debug = @import("../debug.zig");
const frontier_error = @import("../error.zig");
const frontier_manage = @import("../program/manage.zig");
const frontier_next_step = @import("../program/next_step.zig");
const frontier_recall = @import("../recall.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const frontier_screen = @import("screen.zig");
const frontier_softmenus = @import("softmenus/softmenus.zig");
const frontier_status_bar = @import("statusbar/status_bar.zig");
const frontier_tam = @import("../input/tam.zig");
const realContext_t = abi.RealContext;
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
const longInteger_t = [1]mpz_struct;

const labelList_t = abi.LabelList;

// ---------------------------------------------------------------------------
// Constants / enum values (verified via C probe)
// ---------------------------------------------------------------------------
const PGM_RUNNING: u8 = 1;
const PGM_WAITING: u8 = 2;
const PGM_PAUSED: u8 = 3;

const TI_TRUE: u8 = 13;
const TI_FALSE: u8 = 12;
const MNU_MVAR: i16 = 3088;

const TO_KB_ACTV: u8 = 10;
const PROGRAM_KB_ACTV: u32 = 60000;
const TO_KB_ACTV_MEDIUM: u32 = 6000;
const TIMER_IDX_REFRESH_SLEEP: c_int = 0;

const SCRUPD_MANUAL_STATUSBAR: u8 = 1;
const SCRUPD_AUTO: u8 = 0;

const LAST_NAMED_VARIABLE: u16 = 1999;
const SCREENDUMP: i16 = 9875;

const ERROR_INVALID_DATA_TYPE_FOR_OP: u8 = 24;
const ERROR_OUT_OF_RANGE: u8 = 8;
const ERROR_NO_MVAR_FOUND: u8 = 25;
const ITM_MVAR: u16 = 1524;
const ITM_REM: u16 = 1554;
const FIRST_LABEL: u16 = 2200;
const INVALID_VARIABLE: i16 = 2199;
const ERR_REGISTER_LINE: calcRegister_t = 102; // REGISTER_Z
const REGISTER_X: calcRegister_t = 100;
const amNone: u32 = 5;
const amAngleMask: u32 = 15;
const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const DEC_ROUND_DOWN: c_int = 5;

const FLAG_USB: c_int = 0xc028;

// DMCP status bits (dmcp.h: BIT(n)).
const STAT_RUNNING: u32 = 1 << 1;
const STAT_SUSPENDED: u32 = 1 << 2;
const STAT_KEYUP_WAIT: u32 = 1 << 3;
const STAT_PGM_END: u32 = 1 << 9;
const STAT_CLK_WKUP_FLAG: u32 = 1 << 12;

// constant blob offsets (constantPointers.h).

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------
extern var programRunStop: u8;
extern var currentInputVariable: u16;
extern var currentMvarLabel: u16;
extern var varMenu42: bool;
extern var temporaryInformation: u8;
extern var lastKeyCode: u8;
extern var lastItem: i16;
extern var entryStatus: u8;
extern var screenUpdatingMode: u8;
extern var errorMessage: [*c]u8;
extern var ctxtReal34: realContext_t;

const const34_1 = consts.const34_1();
const const34_65535 = consts.const34_65535();

// ---------------------------------------------------------------------------
// Function externs (linkable everywhere)
// ---------------------------------------------------------------------------

extern fn dmcpResetAutoOff() void;
extern fn fnTimerStart(nr: u8, param: u16, time: u32) void;
extern fn setLastKeyCode(key: c_int) void;
extern fn standardScreenDump() void;
extern fn resetShiftState() void;
extern fn resetKeytimers() void;
extern fn emptyKeyBuffer() bool_t;
extern fn interruptKeyInBuffer() bool_t;
extern fn inKeyBuffer(byte: u8) u8;
extern const keyCodeOfKey: [43]u8; // row and column of the keys 1 to 43
// Returns BUFFER_FAIL (0) or BUFFER_SUCCESS (1); the definition types it u8,
// and any other value read as a Zig bool would be illegal behaviour.
extern fn outKeyBuffer(outKey: *u8) u8;
extern fn getSystemFlag(flag: c_int) bool_t;

extern fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterTag(regist: calcRegister_t) u32;

extern fn liftStack() void;

extern var labelList: [*c]align(4) labelList_t;
extern var numberOfLabels: u16;

// GMP.
extern fn __gmpz_init(p: *mpz_struct) void;
extern fn __gmpz_clear(p: *mpz_struct) void;
extern fn __gmpz_set_ui(p: *mpz_struct, v: c_ulong) void;

// decQuad (real34) helpers.
extern fn decQuadToIntegralValue(res: *real34_t, src: *const real34_t, ctx: *realContext_t, round: c_int) *real34_t;
extern fn decQuadToUInt32(src: *const real34_t, ctx: *realContext_t, round: c_int) u32;
extern fn real34CompareLessThan(a: *const real34_t, b: *const real34_t) bool_t;
extern fn real34CompareGreaterEqual(a: *const real34_t, b: *const real34_t) bool_t;

// ---------------------------------------------------------------------------
// The DMCP ROM function table, whose key, sleep, timer and LCD entries bind the
// HAL on host.
// ---------------------------------------------------------------------------
const rom = @import("dmcp_rom");

// The status-bit macros over the calc_state word.
fn stSet(bit: u32) void {
    rom.SET_ST(bit);
}
fn stClr(bit: u32) void {
    rom.CLR_ST(bit);
}
fn stVal(bit: u32) bool {
    return rom.ST(bit) != 0;
}

// ---------------------------------------------------------------------------
// Inline wrappers (the C macros)
// ---------------------------------------------------------------------------
const reg34 = abi.registerReal34;
fn getRegisterAngularMode(reg: calcRegister_t) u32 {
    return getRegisterTag(reg) & amAngleMask;
}
fn real34ToIntegralValue(source: *const real34_t, destination: *real34_t, mode: c_int) void {
    _ = decQuadToIntegralValue(destination, source, &ctxtReal34, mode);
}
fn real34ToUInt32(source: *const real34_t) u32 {
    return decQuadToUInt32(source, &ctxtReal34, DEC_ROUND_DOWN);
}
fn runningOnSimOrUSB() bool {
    if (comptime dmcp_build) {
        return getSystemFlag(FLAG_USB);
    } else {
        return true;
    }
}
fn moreInfoOnErr(where: [*:0]const u8, hint: [*:0]const u8) void {
    if (comptime extra_info) {
        if (comptime !dmcp_build) {
            moreInfoOnError(where, hint, null, null);
        }
    }
}

// ===========================================================================
// fnInput
// ===========================================================================
pub export fn fnInput(regist: u16) callconv(.c) void {
    if (programRunStop == PGM_RUNNING) {
        programRunStop = PGM_WAITING;
        currentInputVariable = regist;
        frontier_recall.fnRecall(regist);
        frontier_screen.refreshScreen(10);
        rom.lcd_refresh();
        if (comptime ir_printing) {
            printInputPrompt(ITM_INPUT, regist);
        }
    }
}

// ===========================================================================
// fnVarMnu
// ===========================================================================
fn _isVarMenu(label: u16) bool_t {
    if (label < FIRST_LABEL or (label - FIRST_LABEL) >= numberOfLabels) { // a label the list does not hold would index the array from outside it
        return false;
    }
    var step: [*c]u8 = labelList[@as(usize, label - FIRST_LABEL)].instructionPointer;
    while (frontier_manage.checkOpCodeOfStep(step, ITM_REM)) {
        step = frontier_next_step.findNextStep(step);
    }
    return frontier_manage.checkOpCodeOfStep(step, ITM_MVAR);
}

pub export fn fnVarMnu(labelIn: u16) callconv(.c) void {
    const resolved = frontier_manage.findProgramLabel(labelIn, "In function fnVarMnu:");
    if (resolved == INVALID_VARIABLE) {
        return;
    }
    const label: u16 = @intCast(resolved);
    if (!_isVarMenu(label)) {
        frontier_error.displayCalcErrorMessage(ERROR_NO_MVAR_FOUND, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "No MVAR menu variable instruction after the label", .{});
            moreInfoOnErr("In function fnVarMnu:", errorMessage);
        }
    } else {
        currentMvarLabel = label;
        varMenu42 = false;
        frontier_softmenus.showSoftmenu(-MNU_MVAR);
    }
}

// fn42VarMnu: fnVarMnu with varMenu42 set, which makes MNU_MVAR render the
// 42S variable-menu layout instead of the C47 one.
pub export fn fn42VarMnu(labelIn: u16) callconv(.c) void {
    const resolved = frontier_manage.findProgramLabel(labelIn, "In function fn42VarMnu:");
    if (resolved == INVALID_VARIABLE) {
        return;
    }
    const label: u16 = @intCast(resolved);
    if (!_isVarMenu(label)) {
        frontier_error.displayCalcErrorMessage(ERROR_NO_MVAR_FOUND, ERR_REGISTER_LINE);
        if (comptime extra_info) {
            abi.fmtBufZ(errorMessage[0..512], "No MVAR menu variable instruction after the label", .{});
            moreInfoOnErr("In function fn42VarMnu:", errorMessage);
        }
    } else {
        currentMvarLabel = label;
        varMenu42 = true;
        frontier_softmenus.showSoftmenu(-MNU_MVAR);
    }
}

// ---------------------------------------------------------------------------
// goToSleepForMs / pauseKeyExit (file statics).
// ---------------------------------------------------------------------------
fn goToSleepForMs(sleepTime: u32) void {
    if (sleepTime == 1) {
        return;
    }
    if (sleepTime > 1) {
        rom.sys_timer_start(TIMER_IDX_REFRESH_SLEEP, sleepTime);
    }
    stClr(STAT_RUNNING);
    stClr(STAT_KEYUP_WAIT);
    stSet(STAT_SUSPENDED);
    while (true) {
        rom.sys_sleep();
        if (!(!stVal(STAT_PGM_END) and rom.key_empty() != 0 and emptyKeyBuffer() and !stVal(STAT_CLK_WKUP_FLAG))) break;
    }
    stClr(STAT_CLK_WKUP_FLAG);
    stClr(STAT_SUSPENDED);
    stSet(STAT_RUNNING);
    if (sleepTime > 1) {
        rom.sys_timer_disable(TIMER_IDX_REFRESH_SLEEP);
    }
}

fn pauseKeyExit(key: c_int, prevStop: *u8) bool_t {
    if ((key == 36 or key == 33) and prevStop.* == PGM_RUNNING) {
        programRunStop = PGM_WAITING;
        prevStop.* = PGM_WAITING;
    }
    setLastKeyCode(key);
    fnTimerStart(TO_KB_ACTV, TO_KB_ACTV, PROGRAM_KB_ACTV);
    rom.wait_for_key_release(0);
    _ = rom.key_pop();
    return true;
}

// ===========================================================================
// fnPause
// ===========================================================================
pub export fn fnPause(dur: u16) callconv(.c) void {
    var duration: i32 = dur;
    if (duration == 99) {
        if (!runningOnSimOrUSB()) {
            duration = 2 * 60 * 60 * 10; // 2 hours
        } else {
            duration = 0x7FFFFFFF;
        }
    }

    var previousProgramRunStop: u8 = programRunStop;
    if (previousProgramRunStop == PGM_RUNNING) {
        frontier_status_bar.refreshStatusBar(); // with the 256-step refresh cadence the bar can be out of date here; refresh it once so the pause shows the current state
    }
    programRunStop = PGM_PAUSED;

    if (previousProgramRunStop != PGM_RUNNING) {
        frontier_tam.leaveTamModeIfEnabled();
    }

    if (previousProgramRunStop != PGM_RUNNING and dur != 99) {
        screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
        frontier_screen.refreshScreen(12);
    }
    rom.lcd_refresh();
    rom.wait_for_key_release(0);
    _ = rom.key_pop();
    const f_key: c_int = if (is_r47) 11 else 28;
    const targetMs: u32 = rom.sys_current_ms() +% @as(u32, @intCast(duration)) *% 10;
    var i: i32 = 0;
    while ((if (dur == 99) true else i < duration) and programRunStop == PGM_PAUSED) : (i += 1) {
        var key: c_int = rom.key_pop();
        key = rom.convertKeyCode(key);
        if (key > 0) {
            if (key == f_key) { // f does not end the pause
                rom.wait_for_key_release(0);
                continue;
            }
            if (key == 99) { // spurious screen-dump code
                continue;
            }
            if (key == 44) { // DISP special SCREEN DUMP
                standardScreenDump();
                lastItem = SCREENDUMP;
                dmcpResetAutoOff();
                resetShiftState();
                resetKeytimers();
                stClr(STAT_KEYUP_WAIT);
                rom.wait_for_key_release(0);

                var outKey: u8 = undefined;
                while (!emptyKeyBuffer()) {
                    _ = outKeyBuffer(&outKey);
                }

                _ = rom.key_pop();
                continue;
            }
            if (pauseKeyExit(key, &previousProgramRunStop)) {
                break;
            }
        }
        if (dur == 99) {
            if (rom.sys_current_ms() >= targetMs and !runningOnSimOrUSB()) {
                break;
            }
            dmcpResetAutoOff();
            goToSleepForMs(0);
        } else {
            dmcpResetAutoOff();
            fnTimerStart(TO_KB_ACTV, TO_KB_ACTV, if (programRunStop == PGM_RUNNING) PROGRAM_KB_ACTV else TO_KB_ACTV_MEDIUM);
            rom.sys_delay(100);
        }
    }
    if (dur != 0 and previousProgramRunStop != PGM_RUNNING) {
        screenUpdatingMode = SCRUPD_AUTO;
        frontier_screen.refreshScreen(1201);
        rom.lcd_refresh();
    }
    if (programRunStop == PGM_WAITING) {
        previousProgramRunStop = PGM_WAITING;
    }
    programRunStop = previousProgramRunStop;
    if (programRunStop != PGM_RUNNING) {
        screenUpdatingMode &= ~SCRUPD_MANUAL_STATUSBAR;
        frontier_screen.refreshScreen(13);
        rom.lcd_refresh();
    }
}

// ===========================================================================
// _getKeyArg (file static)
// ===========================================================================
fn getKeyArg(regist: u16) u16 {
    var arg: real34_t = undefined;

    switch (getRegisterDataType(@bitCast(regist))) {
        dtLongInteger => {
            frontier_register_value_conversions.convertLongIntegerRegisterToReal34(@bitCast(regist), &arg);
        },
        dtReal34 => {
            if (getRegisterAngularMode(@bitCast(regist)) == amNone) {
                real34ToIntegralValue(reg34(@bitCast(regist)), &arg, DEC_ROUND_DOWN);
            } else {
                frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
                if (comptime extra_info) {
                    abi.fmtBufZ(errorMessage[0..512], "cannot use {s} for the parameter of CASE", .{std.mem.span(frontier_debug.getRegisterDataTypeName(REGISTER_X, true, false))});
                    moreInfoOnErr("In function _getKeyArg:", errorMessage);
                }
                return 0;
            }
        },
        else => {
            frontier_error.displayCalcErrorMessage(ERROR_INVALID_DATA_TYPE_FOR_OP, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "cannot use {s} for the parameter of CASE", .{std.mem.span(frontier_debug.getRegisterDataTypeName(REGISTER_X, true, false))});
                moreInfoOnErr("In function _getKeyArg:", errorMessage);
            }
            return 0;
        },
    }

    if (real34CompareLessThan(&arg, const34_1)) {
        return 0;
    } else if (real34CompareGreaterEqual(&arg, const34_65535)) {
        return 65534;
    } else {
        return @intCast(real34ToUInt32(&arg));
    }
}

// ===========================================================================
// fnKey
// ===========================================================================
pub export fn fnKey(regist: u16) callconv(.c) void {
    if (lastKeyCode == 0) {
        temporaryInformation = TI_TRUE;
        dmcpResetAutoOff(); // prevent auto off occurring within a GTO loop with KEY?, which causes an unrecoverable sleep
        fnTimerStart(TO_KB_ACTV, TO_KB_ACTV, if (programRunStop == PGM_RUNNING) PROGRAM_KB_ACTV else TO_KB_ACTV_MEDIUM); // prevent dying out of the activity timer
    } else {
        temporaryInformation = TI_FALSE;
        if (regist <= LAST_NAMED_VARIABLE) {
            var kc: longInteger_t = undefined;
            __gmpz_init(&kc[0]);
            __gmpz_set_ui(&kc[0], lastKeyCode);
            frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&kc[0], @bitCast(regist));
            __gmpz_clear(&kc[0]);
            lastKeyCode = 0;
        } else {
            frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
            if (comptime extra_info) {
                abi.fmtBufZ(errorMessage[0..512], "register {d} is out of range", .{@as(u32, regist)});
                moreInfoOnErr("In function fnKey:", errorMessage);
            }
        }
    }
}

/// Index of a key code in keyCodeOfKey: 0 to 36 for the keys, 37 to 42 for F1 to F6;
/// null for a number that is not a key code.
fn keyOfKeyCode(keyCode: u16) ?usize {
    return for (keyCodeOfKey, 0..) |code, key| {
        if (code == keyCode) break key;
    } else null;
}

fn keyCodeOutOfRange(comptime where: [*:0]const u8, keyCode: u16) void {
    frontier_error.displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    if (comptime extra_info) {
        abi.fmtBufZ(errorMessage[0..512], "keycode {d} is out of range", .{@as(u32, keyCode)});
        moreInfoOnErr(where, errorMessage);
    }
}

// ===========================================================================
// fnKeyType
// ===========================================================================

/// 0 to 9 digit, 10 number entry, 11 shift, 12 other keys, 13 F1 to F6. The two models
/// have their shift keys in different places: R47 at key codes 35 and 36, C47 at 71.
const keyTypeOfKey: [keyCodeOfKey.len]u8 linksection(code_data_section) = types: {
    const r47_shift: u8 = if (is_r47) 11 else 12;
    const c47_shift: u8 = if (is_r47) 12 else 11;
    break :types [_]u8{ 12, 12, 12, 12, 12, 12 } ++
        [_]u8{ 12, 12, 12, 12, r47_shift, r47_shift } ++
        [_]u8{ 12, 12, 10, 10, 12 } ++
        [_]u8{ 12, 7, 8, 9, 12 } ++
        [_]u8{ 12, 4, 5, 6, 12 } ++
        [_]u8{ c47_shift, 1, 2, 3, 12 } ++
        [_]u8{ 12, 0, 10, 12, 12 } ++
        [_]u8{ 13, 13, 13, 13, 13, 13 };
};

pub export fn fnKeyType(regist: u16) callconv(.c) void {
    const keyCode: u16 = getKeyArg(regist);
    const key = keyOfKeyCode(keyCode) orelse {
        keyCodeOutOfRange("In function fnKeyType:", keyCode);
        return;
    };
    var kt: longInteger_t = undefined;
    __gmpz_init(&kt[0]);
    __gmpz_set_ui(&kt[0], keyTypeOfKey[key]);
    liftStack();
    frontier_register_value_conversions.convertLongIntegerToLongIntegerRegister(&kt[0], REGISTER_X);
    __gmpz_clear(&kt[0]);
}

// ===========================================================================
// fnPutKey
// ===========================================================================
pub export fn fnPutKey(regist: u16) callconv(.c) void {
    const keyCode: u16 = getKeyArg(regist);

    programRunStop = PGM_WAITING;

    const key = keyOfKeyCode(keyCode) orelse {
        keyCodeOutOfRange("In function fnPutKey:", keyCode);
        return;
    };
    if (interruptKeyInBuffer()) return; // an EXIT or R/S that already waits stops a program that repeats PUTK
    _ = inKeyBuffer(0); // inKeyBuffer refuses a byte equal to the one before it, so a release goes first
    _ = inKeyBuffer(@intCast(key + 1)); // the main loop runs the key after the program has stopped at the step after PUTK
    _ = inKeyBuffer(0);
}

// ===========================================================================
// fnEntryQ
// ===========================================================================
pub export fn fnEntryQ(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    if (entryStatus & 0x01 != 0) {
        temporaryInformation = TI_TRUE;
    } else {
        temporaryInformation = TI_FALSE;
    }
}
