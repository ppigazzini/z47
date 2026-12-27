// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi = @import("abi");
const memory_owned = @import("../runtime/register_memory.zig");
const block_math = abi.block_math;
const runtime = @import("register_metadata_runtime.zig");
const stack_runtime = @import("../runtime/stack_runtime.zig");

const localFlags_t = u32;
const NUMBER_OF_LOCAL_FLAGS: u8 = 32;

const register_header_t = abi.RegisterHeader;

// subroutineLevels_t layout is centralized in abi (oracle-verified to match the
// C subroutineLevels_t layout); alias instead of re-mirroring it.
const subroutine_levels_t = abi.SubroutineLevels;

const subroutine_level_header_t = abi.SubroutineLevelHeader;

extern var allSubroutineLevels: subroutine_levels_t;
extern var currentSubroutineLevelData: ?*align(4) subroutine_level_header_t;
extern var currentLocalFlags: ?*localFlags_t;
extern var currentLocalRegisters: ?[*]register_header_t;

/// C's `void *reallocC47Blocks(void *, size_t, size_t)`, bound at the one thing
/// this owner moves with it: a subroutine level.
extern fn reallocC47Blocks(pc_mem_ptr: ?*anyopaque, old_size_in_blocks: usize, new_size_in_blocks: usize) ?*align(4) subroutine_level_header_t;
extern fn reduceC47Blocks(pc_mem_ptr: ?*anyopaque, old_size_in_blocks: usize, new_size_in_blocks: usize) void;

fn toBlocks(bytes: usize) u16 {
    return block_math.toBlocks(u16, bytes);
}

// A subroutine level's pool run holds its header, then its local flags, then its
// local registers, each straight after the one before; the run is 4-aligned and
// so is every offset in it.
fn localFlagsAfterHeader(level_data: *align(4) subroutine_level_header_t) *localFlags_t {
    const bytes: [*]align(4) u8 = std.mem.asBytes(level_data);
    return std.mem.bytesAsValue(localFlags_t, bytes[@sizeOf(subroutine_level_header_t)..][0..@sizeOf(localFlags_t)]);
}

fn localRegistersAfterFlags(flags: *localFlags_t) [*]register_header_t {
    const bytes: [*]align(4) u8 = std.mem.asBytes(flags);
    const first: *[1]register_header_t = std.mem.bytesAsValue(register_header_t, bytes[@sizeOf(localFlags_t)..][0..@sizeOf(register_header_t)]);
    return first;
}

fn levelBlocks(register_count: u16) usize {
    return toBlocks(@sizeOf(subroutine_level_header_t) + @sizeOf(localFlags_t) + @as(usize, register_count) * @sizeOf(register_header_t));
}

fn headerOnlyBlocks() usize {
    return toBlocks(@sizeOf(subroutine_level_header_t));
}

fn reportLocalRegisterRangeError(number_of_registers_to_allocate: u16) void {
    stack_runtime.displayCalcErrorMessage(stack_runtime.ERROR_OUT_OF_RANGE, stack_runtime.ERR_REGISTER_LINE);
    runtime.reportTooManyLocalRegisters(number_of_registers_to_allocate);
}

fn refreshLocalStorage(level_data: *align(4) subroutine_level_header_t, register_count: u16) void {
    currentSubroutineLevelData = level_data;
    currentLocalFlags = localFlagsAfterHeader(level_data);
    level_data.numberOfLocalFlags = NUMBER_OF_LOCAL_FLAGS;
    level_data.numberOfLocalRegisters = @intCast(register_count);
    currentLocalRegisters = if (register_count == 0)
        null
    else
        localRegistersAfterFlags(currentLocalFlags.?);
}

fn clearLocalStorage() void {
    currentLocalFlags = null;
    currentLocalRegisters = null;
}

// Reports a memory issue to allocateLocalRegisters, which is the only caller and
// the only place that turns one into an error: lastErrorCode is left exactly as
// this function found it. A pool down to its reserve is a memory issue before
// anything is allocated. Every branch allocates, including the two that end in a
// conversion: the conversion reallocates the register, and reallocation frees the
// data pointer the register already holds, so the register must own a real34
// block first or the free reads a pointer that was never set.
fn initializeLocalRegister(reg: runtime.calcRegister_t) bool {
    if (!runtime.ramReserveAvailable()) return true;

    if (stack_runtime.lastIntegerBase == 0 and (stack_runtime.inputDefault() == stack_runtime.ID_43S or stack_runtime.inputDefault() == stack_runtime.ID_DP)) {
        const new_mem = stack_runtime.allocC47Blocks(runtime.real34SizeInBlocks()) orelse return true;

        stack_runtime.setRegisterDataType(reg, @intCast(stack_runtime.dtReal34), stack_runtime.amNone);
        memory_owned.setRegisterDataPointer(reg, new_mem);
        memory_owned.zeroReal34(new_mem);
        return false;
    }

    if (stack_runtime.lastIntegerBase == 0 and stack_runtime.inputDefault() == stack_runtime.ID_CPXDP) {
        const complex_tag = if (stack_runtime.getSystemFlag(stack_runtime.FLAG_POLAR)) stack_runtime.currentAngularMode | stack_runtime.amPolar else stack_runtime.amNone;
        const new_mem = abi.allocC47BlocksFor(abi.Complex34, runtime.complex34SizeInBlocks()) orelse return true;

        stack_runtime.setRegisterDataType(reg, @intCast(stack_runtime.dtComplex34), complex_tag);
        memory_owned.setRegisterDataPointer(reg, new_mem);
        memory_owned.zeroReal34(&new_mem.real);
        memory_owned.zeroReal34(&new_mem.imag);
        return false;
    }

    // Everything left over -- the long integer default, any integer base, and an
    // Input_Default outside the four -- converts a zero into the register.
    const new_mem = stack_runtime.allocC47Blocks(runtime.real34SizeInBlocks()) orelse return true;

    stack_runtime.setRegisterDataType(reg, @intCast(stack_runtime.dtReal34), stack_runtime.amNone);
    memory_owned.setRegisterDataPointer(reg, new_mem);

    if (stack_runtime.lastIntegerBase == 0 and stack_runtime.inputDefault() == stack_runtime.ID_LI) {
        stack_runtime.storeZeroLongInteger(reg);
    } else {
        stack_runtime.storeZeroShortInteger(reg, if (stack_runtime.lastIntegerBase == 0) 10 else stack_runtime.lastIntegerBase);
    }

    return false;
}

fn freeLocalRegisterRange(start_index: u16, end_index: u16) void {
    var index = start_index;
    while (index < end_index) : (index += 1) {
        memory_owned.freeRegisterData(runtime.FIRST_LOCAL_REGISTER + @as(runtime.calcRegister_t, @intCast(index)));
    }
}

fn updateSubroutineLinks() void {
    const current_level = currentSubroutineLevelData orelse return;

    if (current_level.subroutineLevel == 0) {
        allSubroutineLevels.ptrToSubroutineLevel0Header = runtime.toC47MemPtr(current_level);
        return;
    }

    const previous_level = runtime.toPcMemPtrAs(subroutine_level_header_t, current_level.ptrToPreviousLevel) orelse return;
    previous_level.ptrToNextLevel = runtime.toC47MemPtr(current_level);
}

fn allocateFirstLocalRegisters(number_of_registers_to_allocate: u16) void {
    const old_level = currentSubroutineLevelData;
    const level = reallocC47Blocks(
        if (old_level) |level| level else null,
        headerOnlyBlocks(),
        levelBlocks(number_of_registers_to_allocate),
    ) orelse {
        currentSubroutineLevelData = old_level;
        runtime.reportRamFull();
        return;
    };

    refreshLocalStorage(level, number_of_registers_to_allocate);
    currentLocalFlags.?.* = 0;

    var index: u16 = 0;
    while (index < number_of_registers_to_allocate) : (index += 1) {
        if (initializeLocalRegister(runtime.FIRST_LOCAL_REGISTER + @as(runtime.calcRegister_t, @intCast(index)))) {
            freeLocalRegisterRange(0, index);
            reduceC47Blocks(level, levelBlocks(number_of_registers_to_allocate), headerOnlyBlocks());
            currentSubroutineLevelData = level;
            clearLocalStorage();
            level.numberOfLocalFlags = 0;
            level.numberOfLocalRegisters = 0;
            runtime.reportRamFull();
            return;
        }
    }

    updateSubroutineLinks();
}

fn growLocalRegisters(number_of_registers_to_allocate: u16, old_number_of_local_registers: u16) void {
    const old_level = currentSubroutineLevelData;
    const level = reallocC47Blocks(
        if (old_level) |level| level else null,
        levelBlocks(@intCast(old_number_of_local_registers)),
        levelBlocks(number_of_registers_to_allocate),
    ) orelse {
        currentSubroutineLevelData = old_level;
        runtime.reportRamFull();
        return;
    };

    refreshLocalStorage(level, number_of_registers_to_allocate);

    var index = old_number_of_local_registers;
    while (index < number_of_registers_to_allocate) : (index += 1) {
        if (initializeLocalRegister(runtime.FIRST_LOCAL_REGISTER + @as(runtime.calcRegister_t, @intCast(index)))) {
            freeLocalRegisterRange(old_number_of_local_registers, index);
            reduceC47Blocks(level, levelBlocks(number_of_registers_to_allocate), levelBlocks(@intCast(old_number_of_local_registers)));
            currentSubroutineLevelData = level;
            refreshLocalStorage(level, @intCast(old_number_of_local_registers));
            runtime.reportRamFull();
            return;
        }
    }

    updateSubroutineLinks();
}

fn shrinkLocalRegisters(number_of_registers_to_allocate: u16, old_number_of_local_registers: u16) void {
    const level = currentSubroutineLevelData orelse return;

    freeLocalRegisterRange(number_of_registers_to_allocate, old_number_of_local_registers);
    reduceC47Blocks(
        level,
        levelBlocks(@intCast(old_number_of_local_registers)),
        levelBlocks(number_of_registers_to_allocate),
    );
    refreshLocalStorage(level, number_of_registers_to_allocate);
    updateSubroutineLinks();
}

pub fn allocateLocalRegisters(number_of_registers_to_allocate: u16) void {
    if (number_of_registers_to_allocate > 99) {
        reportLocalRegisterRangeError(number_of_registers_to_allocate);
        return;
    }

    if (currentLocalFlags == null) {
        allocateFirstLocalRegisters(number_of_registers_to_allocate);
        return;
    }

    const current_level = currentSubroutineLevelData orelse return;
    const old_number_of_local_registers: u16 = current_level.numberOfLocalRegisters;
    if (number_of_registers_to_allocate == old_number_of_local_registers) {
        return;
    }

    if (number_of_registers_to_allocate > old_number_of_local_registers) {
        growLocalRegisters(number_of_registers_to_allocate, old_number_of_local_registers);
        return;
    }

    shrinkLocalRegisters(number_of_registers_to_allocate, old_number_of_local_registers);
}
