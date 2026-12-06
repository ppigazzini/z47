// SPDX-License-Identifier: GPL-3.0-only
const runtime = @import("program_serialization_runtime.zig");
const space_owned = @import("program_serialization_space.zig");

pub fn applyLoadedProgram(program_size_in_bytes: u32) void {
    @setRuntimeSafety(true); // untrusted file input -- see calc_state.zig's panic decl
    var value_buffer: [256]u8 = undefined;

    if (space_owned.addEndNeeded()) {
        space_owned.addSpaceAfterPrograms(2);
        (runtime.firstFreeProgramByte - 2)[0] = @intCast((runtime.ITM_END >> 8) | 0x80);
        (runtime.firstFreeProgramByte - 1)[0] = @intCast(runtime.ITM_END & 0xff);
        runtime.firstFreeProgramByte[0] = 0xff;
        (runtime.firstFreeProgramByte + 1)[0] = 0xff;
        runtime.scanLabelsAndPrograms();
    }
    if (space_owned.delEndNeeded()) {
        runtime.firstFreeProgramByte -= 2;
        runtime.freeProgramBytes += 2;
        runtime.firstFreeProgramByte[0] = 0xff;
        (runtime.firstFreeProgramByte + 1)[0] = 0xff;
    }

    space_owned.addSpaceAfterPrograms(@intCast(program_size_in_bytes));
    const start_of_program = space_owned.offsetPointer(runtime.firstFreeProgramByte, -@as(isize, @intCast(program_size_in_bytes)));
    var index: u32 = 0;
    while (index < program_size_in_bytes) : (index += 1) {
        runtime.readLine(value_buffer[0..]);
        start_of_program[index] = runtime.parseU8Line(value_buffer[0..]);
    }

    runtime.firstFreeProgramByte[0] = 0xff;
    (runtime.firstFreeProgramByte + 1)[0] = 0xff;
    runtime.scanLabelsAndPrograms();

    if (!runtime.programIsRunning()) {
        // goToGlobalStep diverts to a dynamic-menu label whenever dynamicMenuItem >= 0,
        // and a program loaded while a static menu is on top has no such label to reach.
        runtime.setDynamicMenuItemNone();
        runtime.goToLastProgram(); // Set active program to the loaded program and display the first step
    }
}
