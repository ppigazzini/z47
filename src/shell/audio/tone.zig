// SPDX-License-Identifier: GPL-3.0-only
const abi = @import("abi");
const build_options = @import("tone_build_options");
const rom = @import("dmcp_rom");

const FLAG_QUIET: i32 = 0x8019;

extern fn getSystemFlag(sf: i32) bool;
extern fn audioTone(frequency: u32) void;

// Not static upstream: the symbol is part of the C surface, so it is exported
// under its own name rather than kept module-local.
pub export const frequency: [10]u32 linksection(abi.codeDataSection(build_options.dmcp_build and build_options.old_hw)) = .{ 164814, 220000, 246942, 277183, 293665, 329628, 369995, 415305, 440000, 554365 };

fn tonePlay(tone_num: u16) void {
    if (getSystemFlag(FLAG_QUIET)) {
        return;
    }

    if (tone_num < frequency.len) {
        audioTone(frequency[tone_num]);
    }
}

// tone.c pushes the screen before it plays: the SDK's lcd_refresh on firmware,
// the HAL's on host.
fn refreshDisplay() void {
    rom.lcd_refresh();
}

pub export fn fnTone(tone_num: u16) callconv(.c) void {
    refreshDisplay();
    tonePlay(tone_num);
}

pub export fn fnBeep(unused_but_mandatory_parameter: u16) callconv(.c) void {
    _ = unused_but_mandatory_parameter;

    refreshDisplay();
    tonePlay(8);
    tonePlay(5);
    tonePlay(9);
    tonePlay(8);
}
