// SPDX-License-Identifier: GPL-3.0-only
const abi = @import("abi");
const header_owned = @import("program_serialization_header.zig");
const load_apply_owned = @import("program_serialization_load_apply.zig");
const export_owned = @import("program_serialization_export.zig");
const save_owned = @import("program_serialization_save.zig");
const screen_owned = @import("program_serialization_screen.zig");
const runtime = @import("program_serialization_runtime.zig");
const space_owned = @import("program_serialization_space.zig");

// This object parses a `.p47` whose bytes z47 did not write, so its load
// functions raise `@setRuntimeSafety(true)`. Trap rather than format on the
// firmware; hosted targets keep the default handler and its stack trace. Must be
// declared in this ROOT file -- see calc_state.zig for the same note.
pub const panic = abi.trap_panic.namespace;

pub fn saveProgram(label: u16) void {
    save_owned.saveProgram(label);
}

pub fn loadProgram() void {
    runtime.temporaryInformation = runtime.TI_NO_INFO; // only a completed load sets TI_PROGRAM_LOADED, so a refusal cannot leave the previous load's value standing.
    const ret = runtime.openLoadProgram();
    if (ret != runtime.FILE_OK) {
        if (ret != runtime.FILE_CANCEL) {
            runtime.displayReadError();
        }
        return;
    }
    defer runtime.closeFile();

    const header = header_owned.parseLoadHeader();
    if (!header.valid) {
        return;
    }
    const loaded_version = header.loaded_version;
    const program_size_in_bytes = header.program_size_in_bytes;
    const size_error = programTooLarge(program_size_in_bytes);
    if (size_error != runtime.ERROR_NONE) {
        runtime.displaySizeError(size_error);
        return;
    }
    // First pass: screen the file before loading anything, so a refusal needs no rollback.
    if (screen_owned.programFileRefused(program_size_in_bytes)) {
        runtime.displayCorruptedDataError();
        return;
    }
    runtime.seekLoadFileStart();
    var skip: u32 = 0;
    var line_buffer: [256]u8 = undefined;
    while (skip < 6) : (skip += 1) { // skip the header lines the screening pass already validated
        runtime.readLine(line_buffer[0..]);
    }
    load_apply_owned.insertProgram(program_size_in_bytes);

    if (loaded_version < runtime.OLDEST_COMPATIBLE_PROGRAM_VERSION) {
        runtime.showWarning(" \n   !!! Program version is too old !!!\nNot compatible with current version\n \nIt will not be loaded.");
        return;
    }

    programLoaded();
}

// Refuse what cannot fit, before reserving anything. The second bound is the program area's own accounting: freeProgramBytes is a uint16_t,
// and addSpaceAfterPrograms() takes a uint16_t size, so a larger claim would reserve only its low 16 bits while the read loop writes them all.
fn programTooLarge(program_size_in_bytes: u32) u8 {
    if (@as(u64, program_size_in_bytes) + 2 > 0xFFFF) {
        return runtime.ERROR_RAM_FULL;
    }
    return runtime.programMemoryError(program_size_in_bytes + 2 -| runtime.freeProgramBytes);
}

fn programLoaded() void {
    runtime.temporaryInformation = runtime.TI_PROGRAM_LOADED;

    if (comptime runtime.option_structured_pgm) {
        if (runtime.systemFlag(runtime.FLAG_AUTOVALID)) {
            runtime.fnValid(runtime.NOPARAM); // the load leaves its own program open, so the setting numbers and checks it here, as it does on leaving the program editor
            if (runtime.lastErrorCode == runtime.ERROR_NONE) { // VALID clears the confirmation as it leaves, so put it back; where it found a fault that message stands instead
                runtime.temporaryInformation = runtime.TI_PROGRAM_LOADED;
            }
        }
    }
}

// Program bytes for S.SENDp and S.RCVp, with no file between.

/// The bytes of the program that holds a global label: the bytes WRITEP writes
/// after its PROGRAM line, refused in the cases WRITEP refuses. start points into
/// the program memory, which does not move until the next program change. The
/// byte count, or 0 with the error shown when the program is refused.
pub export fn programBytesOfLabel(label: u16, start: *?[*]const u8, version: *u32) callconv(.c) u32 {
    if (runtime.calcMode == runtime.CM_PEM) { // as in saveProgramToPath: selectProgram reaches fnGoto, which inserts a GTO step while the editor is open
        runtime.displayOperationUndefined();
        return 0;
    }
    const saved_position = runtime.EditorPosition.save();
    runtime.selectProgram(label);
    if (runtime.structProgramHasUnnumbered() != 0) {
        runtime.displayStructureNotNumbered();
        saved_position.restore();
        return 0;
    }
    var program_size_in_bytes = @intFromPtr(runtime.endOfCurrentProgram) - @intFromPtr(runtime.beginOfCurrentProgram);
    if (runtime.currentProgramNumber == runtime.numberOfPrograms) {
        program_size_in_bytes -= 2;
    }
    start.* = runtime.beginOfCurrentProgram;
    version.* = runtime.PROGRAM_VERSION;
    saved_position.restore();
    return @intCast(program_size_in_bytes);
}

// The space reserveProgramBytes gives is the free program memory after the last
// program, PROGRAM_ROOM_GAP bytes after firstFreeProgramByte. The gap leaves room
// for insertProgram to write an END and the 0xff 0xff end mark; it then copies
// the program bytes down to firstFreeProgramByte, a lower address, one byte at a
// time, so each byte is copied before it is overwritten. The request counts the
// gap twice, so the space ends inside the program memory.
const PROGRAM_ROOM_GAP: u32 = 4;

var roomSavedBlocks: u16 = 0; // program memory size in blocks before reserveProgramBytes, for releaseProgramBytes
var roomSavedFreeBytes: u16 = 0; // freeProgramBytes before reserveProgramBytes

// After resizeProgramMemory has moved the program memory, moves the pointers into
// it as addSpaceAfterPrograms does, and rebuilds the label and program lists.
fn programMemoryMoved(old_begin_of_program_memory: usize) void {
    const delta: isize = @intCast(@as(i64, @intCast(@intFromPtr(runtime.beginOfProgramMemory))) - @as(i64, @intCast(old_begin_of_program_memory)));
    runtime.currentStep = space_owned.offsetPointer(runtime.currentStep, delta);
    runtime.firstDisplayedStep = space_owned.offsetPointer(runtime.firstDisplayedStep, delta);
    runtime.beginOfCurrentProgram = space_owned.offsetPointer(runtime.beginOfCurrentProgram, delta);
    runtime.endOfCurrentProgram = space_owned.offsetPointer(runtime.endOfCurrentProgram, delta);
    runtime.scanLabelsAndPrograms();
}

/// Makes the program memory large enough for a program of pgmSizeInByte bytes
/// after the last one, and returns the free space where the bytes are received
/// for loadProgramBytes, so the program needs no second copy in RAM.
/// firstFreeProgramByte and the programs are not changed, so releaseProgramBytes
/// can give the space back. Null, with the error shown and nothing changed,
/// when the program does not fit.
pub export fn reserveProgramBytes(pgmSizeInByte: u32) callconv(.c) ?[*]u8 {
    const claim: u64 = @as(u64, pgmSizeInByte) + 2 * PROGRAM_ROOM_GAP;
    const old_begin_of_program_memory = runtime.beginOfProgramMemory;

    // addSpaceAfterPrograms takes a u16 size, and freeProgramBytes, a u16 too,
    // must have room for the request plus up to one block of rounding.
    const size_error = if (claim + space_owned.toBytes(1) > 0xFFFF) runtime.ERROR_RAM_FULL else runtime.programMemoryError(@intCast(claim -| runtime.freeProgramBytes));
    if (size_error != runtime.ERROR_NONE) {
        runtime.displaySizeError(size_error);
        return null;
    }
    roomSavedBlocks = runtime.getRamSizeInBlocks() - runtime.toC47MemPtr(runtime.beginOfProgramMemory);
    roomSavedFreeBytes = runtime.freeProgramBytes;
    const claim16: u16 = @intCast(claim);
    space_owned.addSpaceAfterPrograms(claim16);
    runtime.firstFreeProgramByte -= claim16;
    runtime.freeProgramBytes += claim16;
    if (runtime.beginOfProgramMemory != old_begin_of_program_memory) {
        runtime.scanLabelsAndPrograms(); // insertProgram finds the last program through programList
    }
    return runtime.firstFreeProgramByte + PROGRAM_ROOM_GAP;
}

/// Gives back the part of the memory reserveProgramBytes reserved that the loaded
/// program does not use. The program memory then has the size READP leaves: the
/// blocks the programs need, and never fewer than before reserveProgramBytes.
pub export fn trimProgramBytes() callconv(.c) void {
    const old_begin_of_program_memory = runtime.beginOfProgramMemory;
    const blocks: u16 = runtime.getRamSizeInBlocks() - runtime.toC47MemPtr(runtime.beginOfProgramMemory);
    const needed: u16 = @max(roomSavedBlocks, space_owned.toBlocks(space_owned.toBytes(blocks) - runtime.freeProgramBytes));

    if (needed < blocks) {
        runtime.freeProgramBytes -= @intCast(space_owned.toBytes(blocks - needed));
        runtime.resizeProgramMemory(needed);
        if (runtime.beginOfProgramMemory != old_begin_of_program_memory) {
            programMemoryMoved(@intFromPtr(old_begin_of_program_memory));
        }
    }
}

/// Gives back the memory reserveProgramBytes reserved when the program is not
/// loaded, so the program memory is as it was before.
pub export fn releaseProgramBytes() callconv(.c) void {
    const old_begin_of_program_memory = runtime.beginOfProgramMemory;

    runtime.freeProgramBytes = roomSavedFreeBytes;
    runtime.resizeProgramMemory(roomSavedBlocks);
    if (runtime.beginOfProgramMemory != old_begin_of_program_memory) {
        programMemoryMoved(@intFromPtr(old_begin_of_program_memory));
    }
}

/// Loads a program from its bytes in memory, with the checks READP makes: the
/// program file version, the free space, and the check of every step. The program
/// goes after the last one and becomes the current program. False, with the error
/// shown and the program memory unchanged, when the program is refused.
pub export fn loadProgramBytes(bytes: [*]const u8, pgmSizeInByte: u32, version: u32) callconv(.c) bool {
    runtime.temporaryInformation = runtime.TI_NO_INFO;
    if (version < runtime.OLDEST_COMPATIBLE_PROGRAM_VERSION) {
        runtime.displayCorruptedDataError();
        runtime.moreInfo("In function loadProgramBytes:", "the program version is too old.");
        return false;
    }
    const size_error = programTooLarge(pgmSizeInByte);
    if (size_error != runtime.ERROR_NONE) {
        runtime.displaySizeError(size_error);
        return false;
    }
    runtime.programBytes = bytes;
    const refused = screen_owned.programFileRefused(pgmSizeInByte);
    runtime.programBytes = null;
    if (refused) {
        runtime.displayCorruptedDataError();
        return false;
    }
    runtime.programBytes = bytes;
    load_apply_owned.insertProgram(pgmSizeInByte);
    runtime.programBytes = null;
    programLoaded();
    return true;
}

pub export fn fnSaveProgram(label: u16) void {
    saveProgram(label);
}

pub export fn fnExportProgram(label: u16) void {
    export_owned.exportProgram(label, runtime.ioPathExportRTFProgram);
}

pub export fn fnSaveAllPrograms(unusedButMandatoryParameter: u16) void {
    _ = unusedButMandatoryParameter;
    save_owned.saveAllPrograms();
}

pub export fn fnLoadProgram(unusedButMandatoryParameter: u16) void {
    _ = unusedButMandatoryParameter;
    loadProgram();
}
