// SPDX-License-Identifier: GPL-3.0-only
// SAVE-side serialization of the calculator state file (c47.sav text format).
//
// This is a faithful Zig port of saveRestoreCalcState.c doSave()'s section
// writer (the C body between opening and closing the file, lines ~1768-2032).
// The host Zig io_flow path (calc_state_io_flow_owned.doSave) already owns the
// open/close/status orchestration and calls writeSaveSections() -> this. The
// per-element value formatters (registerToSaveString / saveMatrixElements /
// UI64toString / realToString) and the few file-static / enum-typed reads stay
// in C, reached as direct externs to the canonical core symbols; this owner
// frames every section and selects the fields.
//
// Byte-compared against `save_load_golden.sav` by `zig build saveload_roundtrip`.
// That golden WAS the C doSave bytes when this port landed; it has been regenerated
// from this Zig writer several times since, so today it is a snapshot of z47's own
// output -- a change detector, not a parity reference. What still
// holds z47 to c43 here is the round-trip check and the testSuite, not the golden.

const std = @import("std");
const text = @import("calc_state_text.zig");
const codec = @import("calc_state_register_codec.zig");
const calc_state = @import("calc_state.zig"); // intra-object Zig-to-Zig
const progmem = @import("calc_state_progmem.zig");
const build_options = @import("calc_state_build_options");

const state_old_hw: bool = build_options.state_old_hw;

// calc_state_progmem keeps both boards' counts, to relocate a program saved on
// the other one; the count for this board must be the one defines.h gives.
comptime {
    std.debug.assert(build_options.ram_size_in_blocks == if (state_old_hw) progmem.RAM_SIZE_IN_BLOCKS_OLD_HW else progmem.RAM_SIZE_IN_BLOCKS_NEW_HW);
}
const option_atext_fonts: bool = build_options.option_atext_fonts;
// OPTION_DRG_CFG: the units the DRG menu chose are saved after DRG_Cycling.
const option_drg_cfg: bool = build_options.option_drg_cfg;

const USER_R47: u16 = 66;
const calc_model_user_id: u16 = build_options.calc_model_user_id;
/// The RAM pool at this build's geometry.
fn pool() progmem.Ram {
    return progmem.Ram.of(ram, build_options.ram_size_in_blocks, state_old_hw);
}

// --- Resolved constants (probed from the real headers) ---
const FIRST_GLOBAL_REGISTER: i16 = 0;
const LAST_GLOBAL_REGISTER: i16 = 136;
const FIRST_LOCAL_REGISTER: i16 = 7000;
const FIRST_NAMED_VARIABLE: i16 = 256;
const NUMBER_OF_STATISTICAL_SUMS: u16 = 28;
const C47_NULL: u16 = 65535;
const configFileVersion: u32 = 10000029; // C saveRestoreCalcState.c:7 (GRAMOD moved from the reserved variable table to the graMod global)

// --- Struct models (sizes/offsets asserted at comptime against the C ABI) ---
const abi = @import("abi"); // shared ABI bindings
const subroutineLevelHeader_t = abi.SubroutineLevelHeader;

const calcKey_t = abi.CalcKey;

const userMenuItem_t = abi.UserMenuItem;

const userMenu_t = abi.UserMenu;

const namedVariableHeader_t = abi.NamedVariableHeader;

const formulaHeader_t = abi.FormulaHeader;

const normKey_t = abi.NormKey;

const pcg32_random_t = abi.Pcg32Random;

comptime {
    const assert = @import("std").debug.assert;
    assert(@sizeOf(calcKey_t) == 18);
    assert(@sizeOf(userMenuItem_t) == 20);
    assert(@sizeOf(userMenu_t) == 376);
    assert(@sizeOf(namedVariableHeader_t) == 20);
    assert(@offsetOf(namedVariableHeader_t, "variableName") == 4);
    assert(@sizeOf(formulaHeader_t) == 4);
    assert(@sizeOf(normKey_t) == 20);
    assert(@offsetOf(normKey_t, "used") == 18);
    assert(@sizeOf(pcg32_random_t) == 16);
}

// --- libc / core helpers ---
extern fn ioFileWrite(buffer: ?*const anyopaque, size: u32) void;
extern fn strlen(s: [*c]const u8) usize;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn stringToUtf8(str: [*c]const u8, utf8: [*c]u8) void;
extern fn getNthString(ptr: [*c]u8, n: i16) [*c]u8;

// --- save-serialization leaf externs (canonical core C symbols) ---
const runtime = @import("calc_state_runtime.zig");
const MNU_HOME: i16 = 3070;
extern var printerState: [16]u8; // {print_on@0:u8, printer_model@8, delay@12:u16}
extern fn setLongPressFg(calc_model0: c_int, menu_item: i16) void;

// --- core state globals ---
extern var aimBuffer1: [calc_state.AIM_BUFFER_1_LENGTH]u8;
extern var globalFlags: [8]u16;
extern var currentSubroutineLevelData: ?*subroutineLevelHeader_t;
extern var currentLocalRegisters: [*c]abi.RegisterHeader;
extern var currentLocalFlags: ?*u32;
extern var numberOfNamedVariables: u16;
extern var allNamedVariables: [*c]namedVariableHeader_t;
extern var statisticalSumsPointer: ?*anyopaque;
extern var systemFlags0: u64;
extern var systemFlags1: u64;
extern var userKeyLabel: [*c]u8;
// assign.c's NULL-tolerant reader for userKeyLabel.
extern fn getUserKeyLabelString(n: i16) [*c]const u8;
extern var userMenuItems: [18]userMenuItem_t;
extern var userAlphaItems: [18]userMenuItem_t;
extern var numberOfUserMenus: u16;
extern var userMenus: [*c]userMenu_t;
extern var beginOfProgramMemory: [*c]u8;
extern var currentStep: [*c]u8;
extern var firstFreeProgramByte: [*c]u8;
extern var freeProgramBytes: u16;
extern var numberOfFormulae: u16;
extern var allFormulae: [*c]formulaHeader_t;
extern var ram: [*c]u32;
extern var kbd_usr: [37]calcKey_t;
extern var Norm_Key_00: normKey_t;
extern var pcg32_global: pcg32_random_t;

// --- OTHER_CONFIGURATION_STUFF scalars ---
extern var firstGregorianDay: u32;
extern var graMod: u8;
extern var graFont: u8;
extern var usbMode: u8;
extern var longPressFactor: i16;
extern var doublePressFactor: i16;
extern var alphaRegister: u16;
extern var denMax: u32;
extern var lastDenominator: u32;
extern var displayFormat: u8;
extern var displayFormatDigits: u8;
extern var timeDisplayFormatDigits: u8;
extern var shortIntegerWordSize: u8;
extern var shortIntegerMode: u8;
extern var significantDigits: u8;
extern var xSignificantDigits: u16;
extern var fractionDigits: u8;
extern var currentAngularMode: c_int; // angularMode_t (4 bytes), saved as uint8_t
extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;
extern var lastCenturyHighUsed: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
extern var roundingMode: u8;
extern var displayRoundingMode: u8;
extern var displayStack: u8;
extern var exponentLimit: i16;
extern var exponentHideLimit: i16;
extern var lrSelection: u16;
extern var dispBase: u8;
extern var calcModel: u8;
extern var Input_Default: u8;
extern var displayStackSHOIDISP: u8;
extern var bcdDisplaySign: u8;
extern var DRG_Cycling: u8;
extern var drgConfig: u8;
extern var DM_Cycling: u8;
extern var LongPressM: u8;
extern var LongPressF: u8;
extern var lastIntegerBase: u32; // saved as uint8_t
extern var amortP1: u16;
extern var amortP2: u16;
extern var lrChosen: u16;
extern var roundedTicks: u8;
extern var PLOT_AXIS: u8;
extern var PLOT_ZMY: i8;
extern var firstDayOfWeek: u8;
extern var firstWeekOfYearDay: u8;
extern var retainedPageFirstItem: [2]i16; // NUMBER_OF_RETAINED_PAGE_MENUS

// Section-framing scratch buffer; mirrors the `char *tmpString = malloc(3000)`
// that doSave and fnSaveDataRegisters each own upstream (deliberately distinct
// from the global tmpString into which registerToSaveString writes register
// values). It has to come from the heap, not from a module-level array: as
// static data it lands in .bss, and on the DM42 (DMCP_BUILD && OLD_HW) .data +
// .bss share the 8Kb below the DMCP system data block at 0x10002000, so a
// permanent 3000-byte buffer is 36% of that budget spent on a scratch area that
// is only live while a save runs. The linker script asserts the bound.
//
// doSaveDataFile frames its own header and then calls fnSaveDataRegisters, so
// the two owners nest; a depth count keeps the inner acquire from reallocating
// and the inner release from freeing underneath the outer one.
const SAVE_BUFFER_SIZE = 3000;

var buf_ptr: [*c]u8 = null;
var buf_depth: u32 = 0;

// malloc returns void*, which is assignment-compatible with any object pointer
// in C. Binding it at the type this owner actually wants keeps the call free of
// a @ptrCast that would carry no information.
extern fn malloc(n: usize) [*c]u8;
extern fn free(p: [*c]u8) void;

fn acquireBuf() bool {
    if (buf_depth == 0) {
        buf_ptr = malloc(SAVE_BUFFER_SIZE);
        if (buf_ptr == null) return false;
        buf_ptr[0] = 0;
    }
    buf_depth += 1;
    return true;
}

fn releaseBuf() void {
    if (buf_depth == 0) return;
    buf_depth -= 1;
    if (buf_depth == 0) {
        free(buf_ptr);
        buf_ptr = null;
    }
}

fn b() [*c]u8 {
    return buf_ptr;
}

// One save line into the save buffer, bounded by the buffer itself. A register
// line carries the whole value -- a 1019-byte string or a long integer of about a
// thousand digits -- so it is formatted in place rather than through a smaller
// staging buffer.
fn saveLine(comptime fmt: []const u8, args: anytype) void {
    abi.fmtBufZ(buf_ptr[0..SAVE_BUFFER_SIZE], fmt, args);
}

fn save(bytes: [*c]const u8) void {
    ioFileWrite(bytes, @intCast(strlen(bytes)));
}

fn cu(value: anytype) c_uint {
    return @intCast(value);
}

fn ci(value: anytype) c_int {
    return @intCast(value);
}

// Program-memory pointer arithmetic, delegated to the geometry-parameterized,
// separately-tested progmem module (`zig build state-progmem-test`).
fn toC47memptr(p: [*c]const u8) u16 {
    return pool().toC47memptr(p);
}
fn offsetWithinBlock(p: [*c]const u8) u32 {
    return pool().offsetWithinBlock(p);
}
fn toPcmemptr(p: u16) [*c]u8 {
    return pool().toPcmemptr(p);
}

/// True when equation `id` has text a state file can carry. A formula with none
/// is either fresh from fnEqNew(), whose pointerToFormulaData is C47_NULL, or the
/// empty string a restore leaves when its count outran the file.
fn formulaHasText(id: u16) bool {
    if (allFormulae[id].pointerToFormulaData == C47_NULL) {
        return false;
    }
    return toPcmemptr(allFormulae[id].pointerToFormulaData)[0] != 0;
}

pub fn writeSaveSections() void {
    if (!acquireBuf()) return;
    defer releaseBuf();

    // SAV file version number + identifying model line.
    saveLine("SAVE_FILE_REVISION\n{d}\n", .{cu(@as(u8, 0))});
    save(b());
    // Identify which model wrote the file: the reader compares this against its
    // own model before it will restore keyboard assignments.
    saveLine(if (calc_model_user_id == USER_R47)
        "R47_save_file_00\n{d}\n"
    else
        "C47_save_file_00\n{d}\n", .{cu(configFileVersion)});
    save(b());

    // Global registers
    saveLine("GLOBAL_REGISTERS\n{d}\n", .{cu(@as(u16, @intCast(LAST_GLOBAL_REGISTER + 1)))});
    save(b());
    {
        var regist: i16 = FIRST_GLOBAL_REGISTER;
        while (regist <= LAST_GLOBAL_REGISTER) : (regist += 1) {
            codec.registerToSaveString(regist, false);
            saveLine("R{d:0>3}\n{s}\n{s}\n", .{ @as(u32, @intCast(ci(regist))), std.mem.sliceTo(aimBuffer1[0..], 0), @as([*:0]const u8, codec.regValueBuf()) });
            save(b());
            codec.saveMatrixElements(regist);
        }
    }

    // Global flags
    save("GLOBAL_FLAGS\n");
    saveLine("{d} {d} {d} {d} {d} {d} {d} {d}\n", .{ cu(globalFlags[0]), cu(globalFlags[1]), cu(globalFlags[2]), cu(globalFlags[3]), cu(globalFlags[4]), cu(globalFlags[5]), cu(globalFlags[6]), cu(globalFlags[7]) });
    save(b());

    // Local registers
    const localRegisterCount: u8 = currentSubroutineLevelData.?.numberOfLocalRegisters;
    saveLine("LOCAL_REGISTERS\n{d}\n", .{cu(localRegisterCount)});
    save(b());
    {
        var i: u32 = 0;
        while (i < localRegisterCount) : (i += 1) {
            codec.registerToSaveString(@intCast(FIRST_LOCAL_REGISTER + @as(i32, @intCast(i))), false);
            saveLine("R.{d:0>2}\n{s}\n{s}\n", .{ cu(i), std.mem.sliceTo(aimBuffer1[0..], 0), @as([*:0]const u8, codec.regValueBuf()) });
            save(b());
            codec.saveMatrixElements(@intCast(FIRST_LOCAL_REGISTER + @as(i32, @intCast(i))));
        }
    }

    // Local flags
    if (currentLocalRegisters != null) {
        saveLine("LOCAL_FLAGS\n{d}\n", .{cu(currentLocalFlags.?.*)});
        save(b());
    }

    // Named variables
    saveLine("NAMED_VARIABLES\n{d}\n", .{cu(numberOfNamedVariables)});
    save(b());
    {
        var i: u32 = 0;
        while (i < numberOfNamedVariables) : (i += 1) {
            codec.registerToSaveString(@intCast(FIRST_NAMED_VARIABLE + @as(i32, @intCast(i))), false);
            stringToUtf8(&allNamedVariables[i].variableName[1], b());
            const n = strlen(b());
            abi.fmtBufZ(buf_ptr[n..SAVE_BUFFER_SIZE], "\n{s}\n{s}\n", .{ std.mem.sliceTo(aimBuffer1[0..], 0), @as([*:0]const u8, codec.regValueBuf()) });
            save(b());
            codec.saveMatrixElements(@intCast(FIRST_NAMED_VARIABLE + @as(i32, @intCast(i))));
        }
    }

    // Statistical sums
    const sumsCount: u16 = if (statisticalSumsPointer != null) NUMBER_OF_STATISTICAL_SUMS else 0;
    saveLine("STATISTICAL_SUMS\n{d}\n", .{cu(sumsCount)});
    save(b());
    {
        var i: u16 = 0;
        while (i < sumsCount) : (i += 1) {
            codec.statSumToString(i);
            saveLine("{s}\n", .{@as([*:0]const u8, codec.regValueBuf())});
            save(b());
        }
    }

    // System flags
    var yy1: [35]u8 = undefined;
    var yy2: [35]u8 = undefined;
    text.ui64ToString(systemFlags0, &yy1[0]);
    saveLine("SYSTEM_FLAGS\n{s}\n", .{std.mem.sliceTo(yy1[0..], 0)});
    save(b());
    text.ui64ToString(systemFlags1, &yy1[0]);
    saveLine("SYSTEM_FLAGS1\n{s}\n", .{std.mem.sliceTo(yy1[0..], 0)});
    save(b());

    // Keyboard assignments
    save("KEYBOARD_ASSIGNMENTS\n37\n");
    {
        var i: usize = 0;
        while (i < 37) : (i += 1) {
            const k = kbd_usr[i];
            saveLine("{d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{ ci(k.keyId), ci(k.primary), ci(k.fShifted), ci(k.gShifted), ci(k.keyLblAim), ci(k.primaryAim), ci(k.fShiftedAim), ci(k.gShiftedAim), ci(k.primaryTam) });
            save(b());
        }
    }
    if (runtime.getLoadedVersion() < 10000023) setLongPressFg(calcModel, -MNU_HOME);

    // Keyboard arguments
    save("KEYBOARD_ARGUMENTS\n");
    {
        var num: u32 = 0;
        var i: u32 = 0;
        while (i < 37 * 6) : (i += 1) {
            if (getUserKeyLabelString(@intCast(i))[0] != 0) {
                num += 1;
            }
        }
        saveLine("{d}\n", .{cu(num)});
        save(b());

        i = 0;
        while (i < 37 * 6) : (i += 1) {
            if (getUserKeyLabelString(@intCast(i))[0] != 0) {
                saveLine("{d} ", .{cu(i)});
                stringToUtf8(getUserKeyLabelString(@intCast(i)), b() + strlen(b()));
                _ = strcat(b(), "\n");
                save(b());
            }
        }
    }

    // MyMenu
    save("MYMENU\n18\n");
    saveUserMenuBlock(&userMenuItems);

    // MyAlpha
    save("MYALPHA\n18\n");
    saveUserMenuBlock(&userAlphaItems);

    // User menus
    save("USER_MENUS\n");
    saveLine("{d}\n", .{cu(numberOfUserMenus)});
    save(b());
    {
        var j: u32 = 0;
        while (j < numberOfUserMenus) : (j += 1) {
            stringToUtf8(&userMenus[j].menuName[0], b());
            _ = strcat(b(), "\n18\n");
            save(b());
            saveUserMenuBlock(&userMenus[j].menuItem);
        }
    }

    // Programs
    const currentSizeInBlocks: u16 = pool().programSizeInBlocks(beginOfProgramMemory);
    saveLine("PROGRAMS\n{d}\n", .{cu(currentSizeInBlocks)});
    save(b());
    saveLine("{d}\n{d}\n", .{ cu(toC47memptr(currentStep)), cu(offsetWithinBlock(currentStep)) });
    save(b());
    saveLine("{d}\n{d}\n", .{ cu(toC47memptr(firstFreeProgramByte)), cu(offsetWithinBlock(firstFreeProgramByte)) });
    save(b());
    saveLine("{d}\n", .{cu(freeProgramBytes)});
    save(b());
    {
        // The words run to the end of the last block, past the end mark into the
        // free program bytes, which resizeProgramMemory hands over unwritten and
        // memcheck holds as undefined (see memory_resize_program.zig). The file
        // carries them as they are, so the save is a reader entitled to them.
        const program_bytes = @as(usize, currentSizeInBlocks) * 4;
        const used_bytes = @min(@intFromPtr(firstFreeProgramByte) - @intFromPtr(beginOfProgramMemory) + 2, program_bytes);
        std.valgrind.memcheck.makeMemDefined(beginOfProgramMemory[used_bytes..program_bytes]);

        var i: u16 = 0;
        while (i < currentSizeInBlocks) : (i += 1) {
            const word = std.mem.readInt(u32, beginOfProgramMemory[@as(usize, i) * 4 ..][0..4], .native);
            saveLine("{d}\n", .{cu(word)});
            save(b());
        }
    }

    // Equations
    // A formula can hold no text in two ways, and this section can represent
    // neither. fnEqNew() leaves pointerToFormulaData at C47_NULL until something is
    // typed in, and TO_PCMEMPTR() turns that into the NULL stringToUtf8()
    // dereferences; a restore whose count outran the file leaves empty strings
    // instead, and writing those as blank lines is no better, because readLine()
    // skips blank lines and the reader would take the next section header for the
    // formula's text. Both are the same thing to a reader -- a formula with nothing
    // in it -- so the section holds the ones that have text and the count says how
    // many that is.
    {
        var formulaeWithText: u16 = 0;
        var i: u32 = 0;
        while (i < numberOfFormulae) : (i += 1) {
            if (formulaHasText(@intCast(i))) {
                formulaeWithText += 1;
            }
        }
        saveLine("EQUATIONS\n{d}\n", .{cu(formulaeWithText)});
        save(b());

        i = 0;
        while (i < numberOfFormulae) : (i += 1) {
            if (!formulaHasText(@intCast(i))) {
                continue;
            }
            stringToUtf8(toPcmemptr(allFormulae[i].pointerToFormulaData), b());
            _ = strcat(b(), "\n");
            save(b());
        }
    }

    // Other configuration stuff
    saveLine("OTHER_CONFIGURATION_STUFF\n00\n", .{});
    save(b());
    save(b()); // historical repeat (now a short-circuit marker on load)

    saveField("firstGregorianDay", "%u\n", .{cu(firstGregorianDay)});
    saveField("denMax", "%u\n", .{cu(denMax)});
    saveField("graMod", "%u\n", .{cu(graMod)});
    if (comptime option_atext_fonts) {
        saveField("graFont", "%u\n", .{cu(graFont)});
    }
    saveField("usbMode", "%u\n", .{cu(usbMode)});
    saveField("longPressFactor", "%d\n", .{ci(longPressFactor)});
    saveField("doublePressFactor", "%d\n", .{ci(doublePressFactor)});
    saveField("lastDenominator", "%u\n", .{cu(lastDenominator)});
    saveField("displayFormat", "%u\n", .{cu(displayFormat)});
    saveField("displayFormatDigits", "%u\n", .{cu(displayFormatDigits)});
    saveField("timeDisplayFormatDigits", "%u\n", .{cu(timeDisplayFormatDigits)});
    saveField("shortIntegerWordSize", "%u\n", .{cu(shortIntegerWordSize)});
    saveField("shortIntegerMode", "%u\n", .{cu(shortIntegerMode)});
    saveField("significantDigits", "%u\n", .{cu(significantDigits)});
    saveField("xSignificantDigits", "%u\n", .{cu(xSignificantDigits)});
    saveField("fractionDigits", "%u\n", .{cu(fractionDigits)});
    saveField("currentAngularMode", "%u\n", .{cu(@as(u8, @truncate(@as(u32, @bitCast(currentAngularMode)))))});
    saveField("gapItemLeft", "%u\n", .{cu(gapItemLeft)});
    saveField("gapItemRight", "%u\n", .{cu(gapItemRight)});
    saveField("gapItemRadix", "%u\n", .{cu(gapItemRadix)});
    saveField("lastCenturyHighUsed", "%u\n", .{cu(lastCenturyHighUsed)});
    saveField("grpGroupingLeft", "%u\n", .{cu(grpGroupingLeft)});
    saveField("grpGroupingGr1LeftOverflow", "%u\n", .{cu(grpGroupingGr1LeftOverflow)});
    saveField("grpGroupingGr1Left", "%u\n", .{cu(grpGroupingGr1Left)});
    saveField("grpGroupingRight", "%u\n", .{cu(grpGroupingRight)});
    saveField("grpGroupingHex", "%u\n", .{cu(grpGroupingHex)});
    saveField("grpGroupingBin", "%u\n", .{cu(grpGroupingBin)});
    saveField("displayRoundingMode", "%u\n", .{cu(displayRoundingMode)});
    saveField("roundingMode", "%u\n", .{cu(roundingMode)});
    saveField("displayStack", "%u\n", .{cu(displayStack)});

    text.ui64ToString(pcg32_global.state, &yy1[0]);
    text.ui64ToString(pcg32_global.inc, &yy2[0]);
    saveLine("rngState\n{s} {s}\n", .{ std.mem.sliceTo(yy1[0..], 0), std.mem.sliceTo(yy2[0..], 0) });
    save(b());

    saveField("exponentLimit", "%d\n", .{ci(exponentLimit)});
    saveField("exponentHideLimit", "%d\n", .{ci(exponentHideLimit)});
    saveField("bestF", "%u\n", .{cu(lrSelection)});
    saveField("dispBase", "%u\n", .{cu(dispBase)});
    saveField("calcModel", "%d\n", .{ci(@as(i16, calcModel))});
    saveField("Norm_Key_00.func", "%d\n", .{ci(Norm_Key_00.func)});
    {
        const paramPtr: [*c]const u8 = if (Norm_Key_00.funcParam[0] == 0) "NoNormKeyParamDef" else &Norm_Key_00.funcParam[0];
        saveLine("Norm_Key_00.funcParam\n{s}\n", .{@as([*:0]const u8, paramPtr)});
        save(b());
    }
    saveField("Norm_Key_00.used", "%u\n", .{cu(@intFromBool(Norm_Key_00.used))});
    saveField("Input_Default", "%u\n", .{cu(Input_Default)});
    saveField("displayStackSHOIDISP", "%u\n", .{cu(displayStackSHOIDISP)});
    saveField("bcdDisplaySign", "%u\n", .{cu(bcdDisplaySign)});
    saveField("DRG_Cycling", "%u\n", .{cu(DRG_Cycling)});
    if (comptime option_drg_cfg) {
        saveField("drgConfig", "%u\n", .{cu(drgConfig)});
    }
    saveField("DM_Cycling", "%u\n", .{cu(DM_Cycling)});
    saveField("LongPressM", "%u\n", .{cu(LongPressM)});
    saveField("LongPressF", "%u\n", .{cu(LongPressF)});
    saveField("lastIntegerBase", "%u\n", .{cu(@as(u8, @truncate(lastIntegerBase)))});
    saveField("amortP1", "%u\n", .{cu(amortP1)});
    saveField("amortP2", "%u\n", .{cu(amortP2)});
    saveField("lrChosen", "%u\n", .{cu(lrChosen)});
    saveField("roundedTicks", "%u\n", .{cu(roundedTicks)});
    saveField("PLOT_AXIS", "%u\n", .{cu(PLOT_AXIS)});
    saveField("PLOT_ZMY", "%u\n", .{cu(@as(u8, @bitCast(PLOT_ZMY)))});
    saveField("firstDayOfWeek", "%u\n", .{cu(firstDayOfWeek)});
    saveField("firstWeekOfYearDay", "%u\n", .{cu(firstWeekOfYearDay)});
    saveLine("retainedPageFirstItem\n", .{});
    save(b());
    for (retainedPageFirstItem, 0..) |first_item, n| { // one firstItem per entry of retainedPageMenu[], space separated on one line
        saveLine("{d}{s}", .{ first_item, if (n == retainedPageFirstItem.len - 1) "\n" else " " });
        save(b());
    }

    {
        const pdelay = std.mem.readInt(u16, printerState[12..14], .native);
        saveField("printerOn", "%u\n", .{cu(printerState[0])});
        saveField("printerModel", "%u\n", .{cu(printerState[8])});
        saveField("printerLineDelay", "%u\n", .{cu(pdelay)});
    }
    saveField("alphaRegister", "%u\n", .{cu(alphaRegister)});

    saveLine("END_OTHER_PARAM\n", .{});
    save(b());
}

// Emit one `name\n<value>` config line. `value_format` is the C printf format
// for the value portion (e.g. "%u\n"); args are the already-promoted variadic
// arguments matching it.
fn saveField(comptime name: []const u8, comptime value_format: []const u8, args: anytype) void {
    // The only value formats in use are "%u\n"/"%d\n" (plain decimal; args
    // pre-cast via cu()/ci() to the right signedness, so both -> "{d}\n"). A new
    // spec trips the @compileError rather than silently mis-formatting the save.
    const zfmt = comptime if (std.mem.eql(u8, value_format, "%u\n") or std.mem.eql(u8, value_format, "%d\n"))
        "{d}\n"
    else
        @compileError("saveField: unhandled value_format \"" ++ value_format ++ "\"");
    saveLine(name ++ "\n" ++ zfmt, args);
    save(b());
}

// MYMENU / MYALPHA / per-user-menu item block: 18 items, each `item` then an
// optional space + utf8 argument name, then newline.
fn saveUserMenuBlock(items: [*c]const userMenuItem_t) void {
    var i: usize = 0;
    while (i < 18) : (i += 1) {
        saveLine("{d}", .{ci(items[i].item)});
        if (items[i].argumentName[0] != 0) {
            _ = strcat(b(), " ");
            stringToUtf8(&items[i].argumentName[0], b() + strlen(b()));
        }
        _ = strcat(b(), "\n");
        save(b());
    }
}

// ===========================================================================
// Data-file register export (DATA_FILE format).
//
// Faithful port of saveRestoreCalcState.c's fnSaveDataRegisters / doSaveDataFile
// and the five fnSave* item entry points. These write a register-only file (via
// ioPathRegExport) with codec.dataFileMode = true so the compact human-readable
// value forms are emitted. EXTRA_INFO_ON_CALC_ERROR is 0 in TESTSUITE_BUILD, so
// the moreInfoOnError branches are intentionally omitted (they don't compile in
// the reference build either). Round-trip verified by the save/load parity test.
// ===========================================================================

const FIRST_LETTERED_REGISTER: i16 = 100;
const LAST_SPARE_REGISTER: u16 = 125;
const REGISTER_X_REG: u16 = 100;
const REGISTER_W_REG: u16 = 125;
const ERR_REGISTER_LINE: i16 = 102; // REGISTER_Z
const REGISTER_X_LINE: i16 = 100;
const INVALID_VARIABLE: i16 = 2199;
const FLAG_SSIZE8: c_int = 0x8018;
const TI_DATA_SAVED: u16 = 144;
const ERROR_CANNOT_WRITE_FILE: u8 = 55;
const ERROR_OUT_OF_RANGE: u8 = 8;
const SCRUPD_AUTO_MODE: u8 = 0x00;
const FILE_OK_RC: c_int = 1;
const FILE_CANCEL_RC: c_int = 2;
const ioModeWrite_MODE: c_int = 1;
const ioPathRegExport_PATH: c_int = 15;
const isXFN: bool = true; // master's `#define isXFN true`

const registerLetters = "XYZTABCDLIJKMNPQRSEFGHOUVW";

extern fn ioFileOpen(path: c_int, mode: c_int) c_int;
extern fn ioFileClose() void;
const refreshScreen = abi.host.requestRefresh; // routed through the host-callback boundary
extern fn showHideHourGlass() void;
extern fn displayCalcErrorMessage(error_code: u8, errMessageRegisterLine: i16) void;
extern fn findNamedVariable(variableName: [*c]const u8) i16;
extern fn getSystemFlag(sf: c_int) bool;
extern fn getFlag(flag: u16) bool;
const indexOfItems = @extern([*]const abi.Item, .{ .name = "indexOfItems" });
extern var screenUpdatingMode: u8;
extern var temporaryInformation: u8;
extern var hourGlassIconEnabled: bool;

fn registerNumberToString(regist: i16, name: [*c]u8) void {
    if (regist >= FIRST_LETTERED_REGISTER and regist <= @as(i16, @intCast(LAST_SPARE_REGISTER))) {
        abi.fmtCStr(name, "R{c}", .{@as(u8, @intCast(@as(c_int, registerLetters[@intCast(regist - FIRST_LETTERED_REGISTER)])))});
    } else {
        abi.fmtCStr(name, "R{d:0>3}", .{@as(u32, @intCast(ci(regist)))});
    }
}

// Appends a register section to the already-open file: header, count, then one
// id/type/value (+ matrix element) block per register. registerName != null
// saves that single named variable; otherwise the range *beginR..*endR.
pub fn fnSaveDataRegisters(beginR: ?*const u16, endR: ?*const u16, registerName: [*c]const u8, isXFNRegister: bool) bool {
    if (!acquireBuf()) return false;
    defer releaseBuf();

    if (registerName != null) {
        const regist = findNamedVariable(registerName); // read-only lookup: must not allocate
        if (regist == INVALID_VARIABLE) return false;
        saveLine("NAMED_VARIABLES\n{d}\n", .{cu(@as(u16, 1))});
        save(b());
        codec.registerToSaveString(regist, !isXFN);
        saveLine("{s}\n{s}\n{s}\n", .{ @as([*:0]const u8, registerName), std.mem.sliceTo(aimBuffer1[0..], 0), @as([*:0]const u8, codec.regValueBuf()) });
        save(b());
        codec.saveMatrixElements(regist);
        return true;
    }

    if (beginR == null or endR == null or endR.?.* < beginR.?.*) return false;

    saveLine("GLOBAL_REGISTERS\n{d}\n", .{cu(@as(u16, @intCast(endR.?.* - beginR.?.* + 1)))});
    save(b());
    var regName: [16]u8 = undefined;
    var regist: i16 = @intCast(beginR.?.*);
    while (regist <= @as(i16, @intCast(endR.?.*))) : (regist += 1) {
        codec.registerToSaveString(regist, isXFNRegister);
        registerNumberToString(regist, &regName[0]);
        saveLine("{s}\n{s}\n{s}\n", .{ std.mem.sliceTo(regName[0..], 0), std.mem.sliceTo(aimBuffer1[0..], 0), @as([*:0]const u8, codec.regValueBuf()) });
        save(b());
        codec.saveMatrixElements(regist); // only emits when the register really is a matrix
    }
    return true;
}

fn doSaveDataFile(beginR: ?*const u16, endR: ?*const u16, registerName: [*c]const u8, isXFNRegister: bool) void {
    if (!acquireBuf()) return;
    defer releaseBuf();

    const ret = ioFileOpen(ioPathRegExport_PATH, ioModeWrite_MODE);
    if (ret != FILE_OK_RC) {
        if (ret == FILE_CANCEL_RC) {
            screenUpdatingMode = SCRUPD_AUTO_MODE;
            refreshScreen(2996);
            return;
        } else {
            displayCalcErrorMessage(ERROR_CANNOT_WRITE_FILE, ERR_REGISTER_LINE);
            return;
        }
    }

    hourGlassIconEnabled = true;
    showHideHourGlass();

    codec.dataFileMode = true; // compact human-readable value forms for this file
    saveLine("DATA_FILE_REVISION\n{d}\n", .{cu(@as(u8, 0))});
    save(b());
    // Data file version number, mirroring the state file convention. The tag is
    // model-independent, unlike the save file's C47_/R47_ tags: a data file
    // carries no model-specific content, so C47 and R47 read each other's.
    saveLine("C47/R47_data_file_00\n{d}\n", .{cu(configFileVersion)});
    save(b());

    _ = fnSaveDataRegisters(beginR, endR, registerName, isXFNRegister);

    codec.dataFileMode = false;
    ioFileClose();
    temporaryInformation = TI_DATA_SAVED;

    screenUpdatingMode = SCRUPD_AUTO_MODE;
    refreshScreen(2997);
}

pub export fn fnSaveStackRegisters(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var beginR: u16 = REGISTER_X_REG;
    var endR: u16 = REGISTER_X_REG + @as(u16, if (getSystemFlag(FLAG_SSIZE8)) 7 else 3);
    doSaveDataFile(&beginR, &endR, null, !isXFN);
}

pub export fn fnSaveLetteredRegisters(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var beginR: u16 = REGISTER_X_REG;
    var endR: u16 = REGISTER_W_REG;
    doSaveDataFile(&beginR, &endR, null, !isXFN);
}

pub export fn fnSaveNRegisters(N: u16) callconv(.c) void {
    if (N >= 1 and N <= LAST_SPARE_REGISTER + 1) { // N registers = 0..N-1; max is all 126 (0..125, i.e. up to RW)
        var beginR: u16 = 0;
        var endR: u16 = N - 1;
        doSaveDataFile(&beginR, &endR, null, !isXFN);
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnSaveRegister(regist: u16) callconv(.c) void {
    if (@as(i32, regist) >= @as(i32, FIRST_NAMED_VARIABLE) and
        @as(i32, regist) < @as(i32, FIRST_NAMED_VARIABLE) + @as(i32, numberOfNamedVariables))
    {
        var varName: [16]u8 = undefined;
        const idx: usize = @as(usize, regist) - @as(usize, @intCast(FIRST_NAMED_VARIABLE));
        stringToUtf8(&allNamedVariables[idx].variableName[1], &varName[0]); // named variable: save by name
        doSaveDataFile(null, null, &varName[0], !isXFN);
    } else if (regist <= LAST_SPARE_REGISTER) {
        var beginR: u16 = regist;
        var endR: u16 = regist;
        doSaveDataFile(&beginR, &endR, null, !isXFN); // numbered or lettered register: save by number (through RW = LAST_SPARE_REGISTER)
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnSaveXFNRegister(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    const regist: u16 = REGISTER_X_REG;
    if (regist < LAST_SPARE_REGISTER - 2) {
        var beginR: u16 = regist;
        var endR: u16 = regist;
        doSaveDataFile(&beginR, &endR, null, isXFN);
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

// ===========================================================================
// Data-file flag export (the NAMED_FLAGS section).
//
// The three flag exports write the NAMED_FLAGS section: a count line, then one
// line per flag, the name, a space, and 0 or 1. The name on the line is the
// flag, so a file of one line sets one flag and leaves the others unchanged.
// FLAG_nn is a global flag, FLAG_.nn a local one, any other name a system
// flag's catalogue name.
// ===========================================================================

const NUMBER_OF_GLOBAL_FLAGS: u16 = 112;
const NUMBER_OF_LOCAL_FLAGS: u16 = 32;
const FIRST_LOCAL_FLAG: u16 = 112;
const LAST_ITEM: u16 = 3541; // items.h
const CAT_STATUS: u16 = 0x00f0;
const CAT_SYFL: u16 = 8 << 4;

const FlagKind = enum { global, local, system };

fn isSystemFlagItem(item: *const abi.Item) bool {
    return (item.status & CAT_STATUS) == CAT_SYFL;
}

fn doSaveFlagFile(kind: FlagKind, count: u16) void {
    if (!acquireBuf()) return;
    defer releaseBuf();

    const ret = ioFileOpen(ioPathRegExport_PATH, ioModeWrite_MODE);
    if (ret != FILE_OK_RC) {
        if (ret == FILE_CANCEL_RC) {
            screenUpdatingMode = SCRUPD_AUTO_MODE;
            refreshScreen(2994);
            return;
        } else {
            displayCalcErrorMessage(ERROR_CANNOT_WRITE_FILE, ERR_REGISTER_LINE);
            return;
        }
    }

    hourGlassIconEnabled = true;
    showHideHourGlass();

    saveLine("DATA_FILE_REVISION\n{d}\n", .{cu(@as(u8, 0))});
    save(b());
    saveLine("C47/R47_data_file_00\n{d}\n", .{cu(configFileVersion)});
    save(b());

    saveLine("NAMED_FLAGS\n{d}\n", .{cu(count)});
    save(b());

    switch (kind) {
        .system => {
            var i: u16 = 0;
            while (i < LAST_ITEM) : (i += 1) {
                const item = &indexOfItems[i];
                if (isSystemFlagItem(item)) {
                    var flagName: [64]u8 = undefined; // room for the UTF-8 of a 15-glyph catalogue name
                    stringToUtf8(&item.itemCatalogName, &flagName);
                    saveLine("{s} {d}\n", .{ std.mem.sliceTo(flagName[0..], 0), cu(@intFromBool(getSystemFlag(@intCast(item.param)))) });
                    save(b());
                }
            }
        },
        .local => {
            var i: u16 = 0;
            while (i < count) : (i += 1) {
                saveLine("FLAG_.{d:0>2} {d}\n", .{ cu(i), cu(@intFromBool(getFlag(FIRST_LOCAL_FLAG + i))) });
                save(b());
            }
        },
        .global => {
            var i: u16 = 0;
            while (i < count) : (i += 1) {
                saveLine("FLAG_{d:0>2} {d}\n", .{ cu(i), cu(@intFromBool(getFlag(i))) });
                save(b());
            }
        },
    }

    ioFileClose();
    temporaryInformation = TI_DATA_SAVED;

    screenUpdatingMode = SCRUPD_AUTO_MODE;
    refreshScreen(2995);
}

pub export fn fnSaveGlobalFlags(N: u16) callconv(.c) void {
    if (N >= 1 and N <= NUMBER_OF_GLOBAL_FLAGS) {
        doSaveFlagFile(.global, N);
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnSaveLocalFlags(N: u16) callconv(.c) void {
    if (currentLocalFlags == null) { // no local registers, so the open program has no local flags to write
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
        return;
    }
    if (N >= 1 and N <= NUMBER_OF_LOCAL_FLAGS) {
        doSaveFlagFile(.local, N);
    } else {
        displayCalcErrorMessage(ERROR_OUT_OF_RANGE, ERR_REGISTER_LINE);
    }
}

pub export fn fnSaveSystemFlags(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
    var count: u16 = 0;
    var i: u16 = 0;
    while (i < LAST_ITEM) : (i += 1) { // the count must agree with the lines written, and only a named system flag is written
        if (isSystemFlagItem(&indexOfItems[i])) {
            count += 1;
        }
    }
    doSaveFlagFile(.system, count);
}
