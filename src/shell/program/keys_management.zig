// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const abi = @import("abi");
const frontier_addons = @import("../extensions/addons.zig");
const frontier_assign = @import("../input/assign.zig");
const frontier_config = @import("../config.zig");
const frontier_radio_button_catalog = @import("../extensions/radio_button_catalog.zig");
const frontier_softmenus = @import("../display/softmenus/softmenus.zig");
// OPTION_XFN_1000: the XFN keysets and the two KEYSETS choices that load them.
const option_xfn_1000: bool = @import("frontier_build_options").option_xfn_1000;
const TO_USER: u16 = 29;
const FROM_USER: u16 = 30;

const USER_C47: u16 = 46;
const USER_ARESET: u16 = 48;
const USER_MRESET: u16 = 49;
const USER_KRESET: u16 = 50;
const USER_HRESET: u16 = 58;
const USER_PRESET: u16 = 59;
const USER_R47f_g: u16 = 61;
const USER_R47bk_fg: u16 = 62;
const USER_R47fg_bk: u16 = 63;
const USER_R47fg_g: u16 = 64;
const USER_DM42: u16 = 45;
const USER_XFN_C47: u16 = 67;
const USER_XFN_R47: u16 = 69;

const ITM_SHIFTf: i16 = 1731;
const ITM_SHIFTg: i16 = 1732;
const KEY_fg: i16 = 1893;

const ITM_RIBBON_CPX: u16 = 2506;
const ITM_RIBBON_FIN: u16 = 2507;
const ITM_RIBBON_SAV: u16 = 2508;
const ITM_RIBBON_C47: u16 = 2509;
const ITM_RIBBON_C47PL: u16 = 2510;
const ITM_RIBBON_R47: u16 = 2511;
const ITM_RIBBON_R47PL: u16 = 2512;
const ITM_RIBBON_ENG: u16 = 2513;
const ITM_RIBBON_FIN2: u16 = 2514;
const ITM_RIBBON_SAV2: u16 = 2515;

const MNU_HOME: i16 = 3070;
const MNU_PFN: i16 = 3095;
const MNU_MyMenu: i16 = 3090;

const FLAG_USER: u16 = 0x8014;
const FLAG_MYM_TRIPLE: u16 = 0x805f;
const FLAG_HOME_TRIPLE: u16 = 0x8060;

fn applyToUser() void {
    frontier_config.z47_frontier_keys_to_user_case();
}

fn applyFromUser() void {
    frontier_config.z47_frontier_keys_from_user_case();
}

fn applyKReset(choice: u16) void {
    frontier_config.fnShowVersion(choice);
    frontier_config.z47_frontier_keys_user_layout_reset_case();
}

fn applyModelChoice(choice: u16) void {
    calcModel = @as(u8, @intCast(choice));
    fnClearFlag(FLAG_USER);
    applyKReset(USER_KRESET);

    if (choice == USER_R47bk_fg) {
        fnClearFlag(FLAG_HOME_TRIPLE);
        fnSetFlag(FLAG_MYM_TRIPLE);
    } else {
        fnSetFlag(FLAG_HOME_TRIPLE);
        fnClearFlag(FLAG_MYM_TRIPLE);
    }

    frontier_config.fnShowVersion(choice);
}

fn applyHReset(choice: u16) void {
    _ = frontier_softmenus.createHOME();
    frontier_softmenus.showSoftmenu(-MNU_HOME);
    frontier_config.fnShowVersion(choice);
}

fn applyPReset(choice: u16) void {
    _ = frontier_softmenus.createPFN();
    frontier_softmenus.showSoftmenu(-MNU_PFN);
    frontier_config.fnShowVersion(choice);
}

fn applyMReset(choice: u16) void {
    frontier_addons.fnRESET_MyM(0);
    frontier_config.fnShowVersion(choice);
}

fn applyAReset(choice: u16) void {
    frontier_addons.fnRESET_Mya();
    frontier_config.fnShowVersion(choice);
}

fn isShiftKey(key: *const abi.CalcKey) bool {
    return key.primary == ITM_SHIFTf or key.primary == ITM_SHIFTg or key.primary == KEY_fg;
}

// Copies a keyset template into the user key profile, taking only the keys the
// template changes from the standard layout in a function or a label. A key equal
// to the standard at both is kept as the user profile has it, so a keyset load
// overlays the set's custom keys and leaves every key outside the set unchanged.
// An f, g or f/g shift key position stays as the standard layout sets it: a
// keyset load neither overwrites a shift key nor lays a shift onto another
// position.
fn copyUserKeyset(keyset: *const [37]abi.CalcKey) void {
    const std_kbd = frontier_assign.kbdStd();
    for (keyset, std_kbd, 0..) |*key, *std_key, i| {
        if (isShiftKey(std_key) or isShiftKey(key)) {
            continue;
        }
        if (!std.mem.eql(u8, std.mem.asBytes(key), std.mem.asBytes(std_key))) {
            kbd_usr[i] = key.*;
        }
    }
}

fn applyKeyset(keyset: *const [37]abi.CalcKey) void {
    copyUserKeyset(keyset);
    fnSetFlag(FLAG_USER);
    frontier_radio_button_catalog.fnRefreshState();
}

fn applyRibbon(choice: u16) void {
    frontier_addons.fnRESET_MyM(choice);
    frontier_config.fnShowVersion(choice);
    frontier_softmenus.showSoftmenu(-MNU_MyMenu);
}

pub fn run(choice: u16) void {
    switch (choice) {
        TO_USER => applyToUser(),
        FROM_USER => applyFromUser(),
        USER_R47f_g, USER_R47bk_fg, USER_R47fg_bk, USER_R47fg_g, USER_C47, USER_DM42 => applyModelChoice(choice),
        USER_XFN_C47 => if (comptime option_xfn_1000) applyKeyset(&frontier_assign.kbd_xfn_C47),
        USER_XFN_R47 => if (comptime option_xfn_1000) applyKeyset(&frontier_assign.kbd_xfn_R47),
        USER_KRESET => applyKReset(choice),
        USER_HRESET => applyHReset(choice),
        USER_PRESET => applyPReset(choice),
        USER_MRESET => applyMReset(choice),
        USER_ARESET => applyAReset(choice),
        // All ten ribbons share one arm: fnRESET_MyM loads the ribbon into
        // MyMenu, fnShowVersion names it, showSoftmenu opens it.
        ITM_RIBBON_CPX,
        ITM_RIBBON_FIN,
        ITM_RIBBON_FIN2,
        ITM_RIBBON_ENG,
        ITM_RIBBON_SAV,
        ITM_RIBBON_SAV2,
        ITM_RIBBON_C47,
        ITM_RIBBON_C47PL,
        ITM_RIBBON_R47,
        ITM_RIBBON_R47PL,
        => applyRibbon(choice),
        else => {},
    }
}

extern var calcModel: u8;
extern var kbd_usr: [37]abi.CalcKey;

extern fn fnClearFlag(flag: u16) void;
extern fn fnSetFlag(flag: u16) void;

pub export fn fnKeysManagement(choice: u16) callconv(.c) void {
    run(choice);
}
