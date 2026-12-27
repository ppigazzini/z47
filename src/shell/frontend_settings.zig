// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const frontier_config = @import("config.zig");
const frontier_radio_button_catalog = @import("extensions/radio_button_catalog.zig");
const frontier_screen_snap = @import("display/screen_snap.zig");
const frontier_softmenus = @import("display/softmenus/softmenus.zig");
const FLAG_FRACT: c_uint = 0x8007;
const FLAG_PROPFR: c_uint = 0x8008;
const FLAG_FRCYC: c_uint = 0x8041;
const FLAG_IRFRAC: c_uint = 0x8047;
const FLAG_IRFRQ: c_uint = 0xc048;

const SETTING_AMODE: c_int = 0x0080;
const SETTING_SINT_MODE: c_int = 0x0083;
const SETTING_FDIGS: c_int = 0x0087;

const TI_VERSION: u8 = 10;
const TI_WHO: u8 = 11;
const TI_ROUNDING_MODE_ONLY: u8 = 149; // X line blanked
const TI_DISPLAY_ROUNDING_MODE_ONLY: u8 = 161; // X line blanked

const PGM_RUNNING: u8 = 1;

const CM_CONFIRMATION: u8 = 11;

const CONFIRMED: u16 = 9877;

const MNU_GAP_L: i16 = 3064;
const MNU_GAP_RX: i16 = 3066;
const MNU_GAP_R: i16 = 3065;

const DF_DMX_MIN: i16 = 99;
const DF_HIDE_MIN: i16 = 12;
const DECQUAD_Emax: i16 = 6144; // the largest exponent of a real34

const ConfirmedFunction = *const fn (u16) callconv(.c) void;

pub const Command = enum {
    set_gap_char,
    set_group_left,
    set_group_1lo,
    set_group_1l,
    set_group_right,
    set_group_hex,
    set_group_bin,
    menu_gap_l,
    menu_gap_rx,
    menu_gap_r,
    integer_mode,
    who,
    version,
    set_rounding_mode,
    set_significant_digits,
    set_base_nr,
    set_fraction_digits,
    angular_mode,
    fraction_type,
    set_range,
    set_hide,
    confirmation_yes,
    confirmation_no,
    get_range,
    get_hide,
    get_last_error,
};

fn applySetGapChar(value: u16) void {
    const group = value & 49152;
    const payload = value & 16383;
    if (group == 0) {
        gapItemLeft = payload;
    } else if (group == 32768) {
        gapItemRight = payload;
    } else if (group == 49152) {
        gapItemRadix = payload;
    }
}

// The four grouping setters and the five below store a uint16_t item parameter
// into a uint8_t global: the item table's TAM maximum keeps every live value in
// range, and anything wider truncates into the field as C's assignment does.
fn applyGroupLeft(value: u16) void {
    grpGroupingLeft = @truncate(value);
}

fn applyGroup1Lo(value: u16) void {
    grpGroupingGr1LeftOverflow = @truncate(value);
}

fn applyGroup1L(value: u16) void {
    grpGroupingGr1Left = @truncate(value);
}

fn applyGroupRight(value: u16) void {
    grpGroupingRight = @truncate(value);
}

fn applyGroupHex(value: u16) void {
    grpGroupingHex = @truncate(value);
}

fn applyGroupBin(value: u16) void {
    // The TAM minimum field is two bits wide, so 3 is an accepted entry; the
    // binary group is lifted to 4 rather than refused.
    grpGroupingBin = if (value < 4) 4 else @truncate(value);
}

fn applyMenuGapL() void {
    frontier_softmenus.showSoftmenu(-MNU_GAP_L);
}

fn applyMenuGapRx() void {
    frontier_softmenus.showSoftmenu(-MNU_GAP_RX);
}

fn applyMenuGapR() void {
    frontier_softmenus.showSoftmenu(-MNU_GAP_R);
}

fn applyIntegerMode(value: u16) void {
    // The inequality is evaluated at int width, so a request whose low byte
    // matches the stored mode still counts as a change.
    if (@as(u16, shortIntegerMode) != value) {
        setSystemFlagChanged(SETTING_SINT_MODE);
    }
    shortIntegerMode = @truncate(value);
    frontier_radio_button_catalog.fnRefreshState();
}

fn applyWho() void {
    temporaryInformation = TI_WHO;
}

fn applyVersion() void {
    frontier_screen_snap.versionToRegisterX();
    if (programRunStop != PGM_RUNNING) {
        temporaryInformation = TI_VERSION;
    }
}

fn applyRounding(value: u16) void {
    if (frontier_config.displayRoundActive() and programRunStop != PGM_RUNNING) { // a program step sets RM whatever menu is on show
        displayRoundingMode = @truncate(value);
        temporaryInformation = TI_DISPLAY_ROUNDING_MODE_ONLY;
        return;
    }
    frontier_config.setRoundingMode(value);
    temporaryInformation = TI_ROUNDING_MODE_ONLY; // a mode key of RMODE sets the mode outright, so the X content is not part of the reading
}

fn applySignificantDigits(value: u16) void {
    significantDigits = @truncate(value);
    if (significantDigits == 0) {
        significantDigits = 34;
    }
}

fn applyBaseNr(value: u16) void {
    dispBase = @truncate(value);
    if (dispBase == 1) {
        dispBase = 0;
    }
}

fn applyFractionDigits(value: u16) void {
    setSystemFlagChanged(SETTING_FDIGS); // the statusbar's fraction message follows FDIGS
    fractionDigits = @truncate(value);
    if (fractionDigits == 0) {
        fractionDigits = 34;
    }
}

fn applyAngularMode(value: u16) void {
    if (currentAngularMode != @as(c_int, @intCast(value))) {
        setSystemFlagChanged(SETTING_AMODE);
    }
    currentAngularMode = @as(c_int, @intCast(value));
    frontier_radio_button_catalog.fnRefreshState();
}

fn applyFractionType() void {
    var state: u8 = 0;
    if (getSystemFlag(@as(c_int, @intCast(FLAG_IRFRAC)))) state += 8;
    if (getSystemFlag(@as(c_int, @intCast(FLAG_IRFRQ)))) state += 4;
    if (getSystemFlag(@as(c_int, @intCast(FLAG_PROPFR)))) state += 2;
    if (getSystemFlag(@as(c_int, @intCast(FLAG_FRACT)))) state += 1;

    if (getSystemFlag(@as(c_int, @intCast(FLAG_FRCYC)))) {
        state = switch (state) {
            0b0000 => 0b0001,
            0b0010 => 0b0011,
            0b0100 => 0b1100,
            0b0110 => 0b1110,
            0b0001 => 0b1110,
            0b0011 => 0b0001,
            0b1100 => 0b0011,
            0b1110 => 0b1100,
            else => 0b0011,
        };

        if ((state & 8) != 0) setSystemFlag(FLAG_IRFRAC) else clearSystemFlag(FLAG_IRFRAC);
        if ((state & 4) != 0) setSystemFlag(FLAG_IRFRQ) else clearSystemFlag(FLAG_IRFRQ);
        if ((state & 2) != 0) setSystemFlag(FLAG_PROPFR) else clearSystemFlag(FLAG_PROPFR);
        if ((state & 1) != 0) setSystemFlag(FLAG_FRACT) else clearSystemFlag(FLAG_FRACT);
    } else {
        if (getSystemFlag(@as(c_int, @intCast(FLAG_IRFRQ)))) {
            flipSystemFlag(FLAG_IRFRAC);
        } else {
            flipSystemFlag(FLAG_FRACT);
        }
    }
}

fn applyRange(value: u16) void {
    // uint16_t into an int16_t global: the conversion is modular, so a request
    // above 32767 lands negative and the clamp raises it to the minimum.
    exponentLimit = std.math.clamp(@as(i16, @bitCast(value)), DF_DMX_MIN, DECQUAD_Emax);
}

fn applyHide(value: u16) void {
    // Modular into int16_t, as above; the clamp here only acts on positives, so
    // a negative limit survives.
    exponentHideLimit = @bitCast(value);
    if (exponentHideLimit > 0 and exponentHideLimit < DF_HIDE_MIN) {
        exponentHideLimit = DF_HIDE_MIN;
    }
}

fn applyConfirmationYes() void {
    if (calcMode == CM_CONFIRMATION) {
        calcMode = previousCalcMode;
        frontier_softmenus.popSoftmenu();
        if (confirmedFunction) |func| {
            func(CONFIRMED);
        }
    }
}

fn applyConfirmationNo() void {
    if (calcMode == CM_CONFIRMATION) {
        calcMode = previousCalcMode;
        frontier_softmenus.popSoftmenu();
    }
}

fn applyGetRange() void {
    frontier_config.z47_frontier_push_u32_to_x(@bitCast(@as(i32, exponentLimit)));
}

// The limit is int16_t and can be negative -- the state file restores it raw and
// fnHide's clamp never removes a negative value. C sign-extends and converts
// modularly to uint32_t, so -100 pushes 4294967196.
fn applyGetHide() void {
    frontier_config.z47_frontier_push_u32_to_x(@bitCast(@as(i32, exponentHideLimit)));
}

fn applyGetLastError() void {
    frontier_config.z47_frontier_push_u32_to_x(@as(u32, previousErrorCode));
}

pub fn run(command: Command, value: u16) void {
    switch (command) {
        .set_gap_char => applySetGapChar(value),
        .set_group_left => applyGroupLeft(value),
        .set_group_1lo => applyGroup1Lo(value),
        .set_group_1l => applyGroup1L(value),
        .set_group_right => applyGroupRight(value),
        .set_group_hex => applyGroupHex(value),
        .set_group_bin => applyGroupBin(value),
        .menu_gap_l => applyMenuGapL(),
        .menu_gap_rx => applyMenuGapRx(),
        .menu_gap_r => applyMenuGapR(),
        .integer_mode => applyIntegerMode(value),
        .who => applyWho(),
        .version => applyVersion(),
        .set_rounding_mode => applyRounding(value),
        .set_significant_digits => applySignificantDigits(value),
        .set_base_nr => applyBaseNr(value),
        .set_fraction_digits => applyFractionDigits(value),
        .angular_mode => applyAngularMode(value),
        .fraction_type => applyFractionType(),
        .set_range => applyRange(value),
        .set_hide => applyHide(value),
        .confirmation_yes => applyConfirmationYes(),
        .confirmation_no => applyConfirmationNo(),
        .get_range => applyGetRange(),
        .get_hide => applyGetHide(),
        .get_last_error => applyGetLastError(),
    }
}

extern var gapItemLeft: u16;
extern var gapItemRight: u16;
extern var gapItemRadix: u16;
extern var grpGroupingLeft: u8;
extern var grpGroupingGr1LeftOverflow: u8;
extern var grpGroupingGr1Left: u8;
extern var grpGroupingRight: u8;
extern var grpGroupingHex: u8;
extern var grpGroupingBin: u8;
extern var shortIntegerMode: u8;
extern var temporaryInformation: u8;
extern var displayRoundingMode: u8;
extern var programRunStop: u8;
extern var significantDigits: u8;
extern var dispBase: u8;
extern var fractionDigits: u8;
extern var currentAngularMode: c_int;
extern var exponentLimit: i16;
extern var exponentHideLimit: i16;
extern var calcMode: u8;
extern var previousCalcMode: u8;
extern var previousErrorCode: u8;
extern var confirmedFunction: ?ConfirmedFunction;

extern fn clearSystemFlag(sf: c_uint) void;
extern fn setSystemFlag(sf: c_uint) void;
extern fn getSystemFlag(sf: c_int) bool;
extern fn flipSystemFlag(sf: c_uint) void;
extern fn setSystemFlagChanged(sf: c_int) void;

pub export fn fnAngularMode(am: u16) callconv(.c) void {
    run(.angular_mode, am);
}

pub export fn fnIntegerMode(mode: u16) callconv(.c) void {
    run(.integer_mode, mode);
}

pub export fn fnSetGapChar(char_param: u16) callconv(.c) void {
    run(.set_gap_char, char_param);
}
