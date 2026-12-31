// SPDX-License-Identifier: GPL-3.0-only
const abi = @import("abi");
const build_options = @import("flags_state_build_options");
const runtime = @import("flags/flags_runtime.zig");

// EXTRA_INFO_ON_CALC_ERROR: 0 on firmware and in the testSuite, where flags.c
// compiles its console hints, and the errorMessage formatting behind one of
// them, out entirely.
const extra_info: bool = build_options.extra_info_on_calc_error;
// SERIAL_CONSOLE_AVAILABLE: a console port for S.CON to switch, the one of the
// DMCP5 firmware or the one the simulator emulates. The DM42 firmware and the
// testSuite have none, and there S.CON only sets the flag.
const serial_console: bool = build_options.serial_console;
const ERROR_IO: u8 = 17;
extern fn serialConsoleApply() void;
extern fn serialConsoleIsOn() c_int;
const flag_classify = @import("flags/flag_classify.zig"); // std-only flag classification
const flag_bits = @import("flags/flag_bits.zig"); // std-only user-flag bit location
const SysFlagBit = struct { word: u1, shift: u6 };
fn systemFlagBitLocation(masked_flag: i32) SysFlagBit {
    if (masked_flag < 64) return .{ .word = 0, .shift = @intCast(masked_flag) };
    return .{ .word = 1, .shift = @intCast(masked_flag - 64) };
}

pub export var systemFlags0Changed: u64 = ~@as(u64, 0);
pub export var systemFlags1Changed: u64 = ~@as(u64, 0);
pub export var systemFlags2Changed: u64 = ~@as(u64, 0);

// flagAction_t (typeDefinitions.h)
const FlagAction = enum(u2) {
    clear = 0,
    set = 1,
    flip = 2,
};

const ClearSetPair = struct {
    clear_config: u16,
    set_config: u16,
    flag: u16,
};

const clear_set_pairs = [_]ClearSetPair{
    .{ .clear_config = runtime.TF_H12, .set_config = runtime.TF_H24, .flag = runtime.FLAG_TDM24 },
    .{ .clear_config = runtime.CU_I, .set_config = runtime.CU_J, .flag = runtime.FLAG_CPXj },
    .{ .clear_config = runtime.PS_DOT, .set_config = runtime.PS_CROSS, .flag = runtime.FLAG_MULTx },
    .{ .clear_config = runtime.SS_4, .set_config = runtime.SS_8, .flag = runtime.FLAG_SSIZE8 },
    .{ .clear_config = runtime.CM_RECTANGULAR, .set_config = runtime.CM_POLAR, .flag = runtime.FLAG_POLAR },
    .{ .clear_config = runtime.DO_SCI, .set_config = runtime.DO_ENG, .flag = runtime.FLAG_ENGOVR },
};

const flip_flags = [_]u16{
    runtime.FLAG_HPRP,
    runtime.FLAG_MNUp1,
    runtime.FLAG_HPBASE,
    runtime.FLAG_2TO10,
    runtime.FLAG_AMORT_HP12C,
    runtime.FLAG_PROPFR,
    runtime.FLAG_PRTACT,
    runtime.FLAG_LEAD0,
    runtime.FLAG_CPXRES,
    runtime.FLAG_SPCRES,
    runtime.FLAG_ERPN,
    runtime.FLAG_TOPFX,
    runtime.FLAG_SERCON,
    runtime.FLAG_T47,
    runtime.FLAG_M_ALL,
    runtime.FLAG_CARRY,
    runtime.FLAG_OVERFLOW,
    runtime.FLAG_FRCYC,
    runtime.FLAG_CPXMULT,
    runtime.FLAG_CPXPLOT,
    runtime.FLAG_IMPLOT,
    runtime.FLAG_SHOWX,
    runtime.FLAG_SHOWY,
    runtime.FLAG_PBOX,
    runtime.FLAG_PCURVE,
    runtime.FLAG_PCROS,
    runtime.FLAG_PPLUS,
    runtime.FLAG_PLINE,
    runtime.FLAG_SCALE,
    runtime.FLAG_VECT,
    runtime.FLAG_NVECT,
    runtime.FLAG_PRMS,
    runtime.FLAG_PINTG,
    runtime.FLAG_PDIFF,
    runtime.FLAG_PSHADE,
    runtime.FLAG_PL_2L,
    runtime.FLAG_TOPHEX,
    runtime.FLAG_BCD,
    runtime.FLAG_LARGELI,
    runtime.FLAG_FRACT,
    runtime.FLAG_IRFRAC,
    runtime.FLAG_G_DOUBLETAP,
    runtime.FLAG_SHFT_4s,
    runtime.FLAG_FGGR,
    runtime.FLAG_TRACE,
    runtime.FLAG_NORM,
    runtime.FLAG_AUTOVALID,
    runtime.FLAG_GRFRHS,
    runtime.FLAG_UCNST,
    runtime.FLAG_UCOMB,
    0x8069, // FLAG_BOLD
    0x806a, // FLAG_SIGZEROS
};

fn needsRefreshState(system_flag: u16) bool {
    return flag_classify.needsRefreshState(system_flag);
}

// clearStatusBarFlags: the flags that need the status bar cleared and drawn again.
const clear_status_bar_flags = [_]u16{
    runtime.FLAG_SBdate,
    0x802e, // FLAG_SBcr
    0x802f, // FLAG_SBcpx
    runtime.FLAG_SBang,
    0x8032, // FLAG_SBint
    0x8033, // FLAG_SBmx
    0x8034, // FLAG_SBtvm
    0x8035, // FLAG_SBoc
    0x8036, // FLAG_SBss
    0x8037, // FLAG_SBstpw
    0x8038, // FLAG_SBser
    0x8039, // FLAG_SBprn
    0x803a, // FLAG_SBbatV
    0x803b, // FLAG_SBshfR
    runtime.FLAG_SBfrac,
    runtime.FLAG_SBwoy,
    runtime.FLAG_SBtime,
    runtime.FLAG_FRACT,
    runtime.FLAG_IRFRAC,
    runtime.FLAG_IRFRQ,
    runtime.FLAG_SBadm,
};

fn needsClearStatusBar(system_flag: u16) bool {
    for (clear_status_bar_flags) |flag| {
        if (system_flag == flag) return true;
    }
    return false;
}

fn maskedFlagFromSigned(sf: i32) i32 {
    return flag_classify.maskedFlagFromSigned(sf);
}

fn maskedFlagFromUnsigned(sf: u16) i32 {
    return flag_classify.maskedFlagFromUnsigned(sf);
}

fn isWriteProtectedSystemFlag(flag: u16) bool {
    return flag_classify.isWriteProtectedSystemFlag(flag);
}

const c_moreInfoOnError = @extern(*const fn (m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) callconv(.c) void, .{ .name = "moreInfoOnError" });

/// Every moreInfoOnError call in flags.c sits inside
/// `#if (EXTRA_INFO_ON_CALC_ERROR == 1)`; the wrapper carries that guard so each
/// call site stays the single line it is in C. refuseWriteProtected needs the
/// test spelled out as well, because upstream's guard there also covers the
/// errorMessage formatting that builds the hint's third argument.
fn moreInfoOnError(m1: [*:0]const u8, m2: ?[*:0]const u8, m3: ?[*:0]const u8, m4: ?[*:0]const u8) void {
    if (comptime extra_info) c_moreInfoOnError(m1, m2, m3, m4);
}

// The bug-screen formats are the shared commonBugScreenMessages rows, indexed by
// commonBugScreenMessageCode_t; reading the row leaves the text with one owner.
// Row 7 is "In function %s: %s %hd is not defined! Must be from 0 to %hu".
const SIZE_OF_EACH_BUG_SCREEN_MESSAGE: usize = 100;
const bugMsgNotDefinedMustBe: usize = 7;
const commonBugScreenMessages = @extern([*c]const [SIZE_OF_EACH_BUG_SCREEN_MESSAGE]u8, .{ .name = "commonBugScreenMessages" });
const displayBugScreen = abi.host.showBugScreen; // routed through the host-callback boundary

/// A flag id inside the local band but past NUMBER_OF_LOCAL_FLAGS is a coding
/// error, not a calculator error, so the four flag accessors report it on the
/// bug screen rather than raising an error code.
fn reportLocalFlagNotDefined(who: [*:0]const u8, local_flag: u16) void {
    runtime.formatNotDefinedBugScreen(
        &commonBugScreenMessages[bugMsgNotDefinedMustBe],
        who,
        "local flag",
        @as(c_int, local_flag),
        @as(c_int, runtime.NUMBER_OF_LOCAL_FLAGS - 1),
    );
    displayBugScreen(runtime.errorMessage);
}

/// The refusal all three flag commands share, with the verb each one used.
fn refuseWriteProtected(comptime who: [*:0]const u8, comptime verb: [*:0]const u8, flag: u16) void {
    runtime.handleWriteProtectedFlag();
    if (comptime extra_info) {
        abi.fmtCStr(runtime.errorMessage, "protected system flag ({d})!", .{flag & 0x3fff});
        moreInfoOnError(who, verb, runtime.errorMessage, null);
    }
}

/// A flag id in no band at all -- past the local band but below FLAG_M, or above
/// FLAG_W. Not an error: the three flag commands only name the end of the range
/// the id fell off. Upstream builds the sentence in tmpString, so the shared
/// buffer stays untouched wherever the hints are compiled out.
fn reportNoSuchUserFlag(comptime who: [*:0]const u8, flag: u16) void {
    if (comptime !extra_info) return;
    if (flag < runtime.FLAG_M) {
        abi.fmtCStr(runtime.tmpString, "there is no local flag above .31 ({d})", .{flag});
    } else {
        abi.fmtCStr(runtime.tmpString, "there is no flag beyond FLAG_W ({d})", .{flag});
    }
    moreInfoOnError(who, runtime.tmpString, "", "");
}

fn setUserFlag(flag: u16) void {
    switch (flag_bits.flagLocation(flag, runtime.FLAG_K, runtime.LAST_LOCAL_FLAG, runtime.NUMBER_OF_GLOBAL_FLAGS, runtime.NUMBER_OF_LOCAL_FLAGS, runtime.FLAG_M, runtime.FLAG_W)) {
        .global, .extra => |g| runtime.globalFlags[g.index] |= @as(u16, 1) << g.shift,
        .local => |l| if (runtime.currentLocalFlags != null) {
            runtime.currentLocalFlags[0] |= @as(u32, 1) << l.shift;
        } else {
            moreInfoOnError("In function fnSetFlag:", "no local flags defined!", "", "");
        },
        .local_out_of_range => |l| if (runtime.currentLocalFlags != null) {
            reportLocalFlagNotDefined("fnSetFlag", l.local_flag);
        } else {
            moreInfoOnError("In function fnSetFlag:", "no local flags defined!", "", "");
        },
        .none => reportNoSuchUserFlag("In function fnSetFlag:", flag),
    }
}

fn clearUserFlag(flag: u16) void {
    switch (flag_bits.flagLocation(flag, runtime.FLAG_K, runtime.LAST_LOCAL_FLAG, runtime.NUMBER_OF_GLOBAL_FLAGS, runtime.NUMBER_OF_LOCAL_FLAGS, runtime.FLAG_M, runtime.FLAG_W)) {
        .global, .extra => |g| runtime.globalFlags[g.index] &= ~(@as(u16, 1) << g.shift),
        .local => |l| if (runtime.currentLocalFlags != null) {
            runtime.currentLocalFlags[0] &= ~(@as(u32, 1) << l.shift);
        } else {
            moreInfoOnError("In function fnClearFlag:", "no local flags defined!", "", "");
        },
        .local_out_of_range => |l| if (runtime.currentLocalFlags != null) {
            reportLocalFlagNotDefined("fnClearFlag", l.local_flag);
        } else {
            moreInfoOnError("In function fnClearFlag:", "no local flags defined!", "", "");
        },
        .none => reportNoSuchUserFlag("In function fnClearFlag:", flag),
    }
}

fn flipUserFlag(flag: u16) void {
    switch (flag_bits.flagLocation(flag, runtime.FLAG_K, runtime.LAST_LOCAL_FLAG, runtime.NUMBER_OF_GLOBAL_FLAGS, runtime.NUMBER_OF_LOCAL_FLAGS, runtime.FLAG_M, runtime.FLAG_W)) {
        .global, .extra => |g| runtime.globalFlags[g.index] ^= @as(u16, 1) << g.shift,
        .local => |l| if (runtime.currentLocalFlags != null) {
            runtime.currentLocalFlags[0] ^= @as(u32, 1) << l.shift;
        } else {
            moreInfoOnError("In function fnFlipFlag:", "no local flags defined!", "", "");
        },
        .local_out_of_range => |l| if (runtime.currentLocalFlags != null) {
            reportLocalFlagNotDefined("fnFlipFlag", l.local_flag);
        } else {
            moreInfoOnError("In function fnFlipFlag:", "no local flags defined!", "", "");
        },
        .none => reportNoSuchUserFlag("In function fnFlipFlag:", flag),
    }
}

fn setTemporaryInformationTrueFalse(condition: bool) void {
    runtime.temporaryInformation = runtime.TI_FALSE + @as(u8, @intFromBool(condition));
}

fn setSystemFlagBit(system_flag: u16) void {
    const loc = systemFlagBitLocation(maskedFlagFromUnsigned(system_flag));
    const bit = @as(u64, 1) << loc.shift;
    if (loc.word == 0) {
        systemFlags0Changed |= ~runtime.systemFlags0 & bit;
        runtime.systemFlags0 |= bit;
    } else {
        systemFlags1Changed |= ~runtime.systemFlags1 & bit;
        runtime.systemFlags1 |= bit;
    }
}

fn clearSystemFlagBit(system_flag: u16) void {
    const loc = systemFlagBitLocation(maskedFlagFromUnsigned(system_flag));
    const bit = @as(u64, 1) << loc.shift;
    if (loc.word == 0) {
        systemFlags0Changed |= runtime.systemFlags0 & bit;
        runtime.systemFlags0 &= ~bit;
    } else {
        systemFlags1Changed |= runtime.systemFlags1 & bit;
        runtime.systemFlags1 &= ~bit;
    }
}

fn flipSystemFlagBit(system_flag: u16) void {
    const loc = systemFlagBitLocation(maskedFlagFromUnsigned(system_flag));
    const bit = @as(u64, 1) << loc.shift;
    if (loc.word == 0) {
        systemFlags0Changed |= bit;
        runtime.systemFlags0 ^= bit;
    } else {
        systemFlags1Changed |= bit;
        runtime.systemFlags1 ^= bit;
    }
}

fn systemFlagAction(system_flag: u16, action: FlagAction) void {
    if (needsRefreshState(system_flag)) {
        runtime.fnRefreshState();
    }

    if (needsClearStatusBar(system_flag)) {
        runtime.reallyClearStatusBar(201);
        runtime.fnRefreshState();
        runtime.screenUpdatingMode &= ~@as(u8, runtime.SCRUPD_MANUAL_STATUSBAR);
    }

    if (system_flag == runtime.FLAG_BCD) {
        if (getSystemFlag(@intCast(system_flag)) and action != .clear and runtime.lastIntegerBase == 0) {
            runtime.fnChangeBaseJM(10);
        }
    }

    switch (system_flag) {
        runtime.FLAG_SBfrac => runtime.lastIntegerBase = 0,
        runtime.FLAG_SBadm, runtime.FLAG_SBang => {
            if (system_flag == runtime.FLAG_SBadm and !getSystemFlag(@intCast(runtime.FLAG_SBadm))) {
                // The basic angular-mode annunciator cannot remain without the
                // angular-mode display.
                clearSystemFlagBit(runtime.FLAG_SBang);
            } else if (system_flag == runtime.FLAG_SBang and getSystemFlag(@intCast(runtime.FLAG_SBang))) {
                // ... and the basic annunciator requires the angular-mode display.
                setSystemFlagBit(runtime.FLAG_SBadm);
            }
        },
        runtime.FLAG_SBdate => {
            if (getSystemFlag(@intCast(runtime.FLAG_SBdate)) and getSystemFlag(@intCast(runtime.FLAG_SBtime)) and getSystemFlag(@intCast(runtime.FLAG_SBwoy))) {
                // Date, time and WoY do not fit together; the default clears the time.
                clearSystemFlagBit(runtime.FLAG_SBtime);
            }
        },
        runtime.FLAG_SBwoy, runtime.FLAG_SBtime => {
            // Time and WoY are exclusive only while the date shows; with the date
            // off both fit, the time taking the date position.
            if (system_flag == runtime.FLAG_SBtime and getSystemFlag(@intCast(runtime.FLAG_SBtime)) and getSystemFlag(@intCast(runtime.FLAG_SBdate))) {
                clearSystemFlagBit(runtime.FLAG_SBwoy);
            } else if (system_flag == runtime.FLAG_SBwoy and getSystemFlag(@intCast(runtime.FLAG_SBwoy)) and getSystemFlag(@intCast(runtime.FLAG_SBdate))) {
                clearSystemFlagBit(runtime.FLAG_SBtime);
            }
        },
        runtime.FLAG_FRACT => {
            if (getSystemFlag(@intCast(runtime.FLAG_FRACT))) {
                clearSystemFlagBit(runtime.FLAG_IRFRAC);
                clearSystemFlagBit(runtime.FLAG_IRFRQ);
            }
        },
        runtime.FLAG_IRFRAC => {
            if (getSystemFlag(@intCast(runtime.FLAG_IRFRAC))) {
                clearSystemFlagBit(runtime.FLAG_FRACT);
                setSystemFlagBit(runtime.FLAG_IRFRQ);
            }
        },
        runtime.FLAG_IRFRQ => {
            if (getSystemFlag(@intCast(runtime.FLAG_FRACT))) {
                clearSystemFlagBit(runtime.FLAG_FRACT);
                setSystemFlagBit(runtime.FLAG_IRFRAC);
            }
        },

        // Graph plot marker interlocks: at least one of PLINE/PBOX/PCROS/PPLUS
        // stays on; PBOX/PCROS/PPLUS are mutually exclusive; PCURVE implies PLINE.
        runtime.FLAG_PLINE => {
            if (!getSystemFlag(@intCast(runtime.FLAG_PLINE)) and !getSystemFlag(@intCast(runtime.FLAG_PCROS)) and !getSystemFlag(@intCast(runtime.FLAG_PBOX)) and !getSystemFlag(@intCast(runtime.FLAG_PPLUS))) {
                setSystemFlagBit(runtime.FLAG_PBOX);
            }
            if (!getSystemFlag(@intCast(runtime.FLAG_PLINE))) {
                clearSystemFlagBit(runtime.FLAG_PCURVE);
            }
        },

        runtime.FLAG_PBOX => {
            if (getSystemFlag(@intCast(runtime.FLAG_PBOX))) {
                clearSystemFlagBit(runtime.FLAG_PCROS);
                clearSystemFlagBit(runtime.FLAG_PPLUS);
            }
            if (!getSystemFlag(@intCast(runtime.FLAG_PCROS)) and !getSystemFlag(@intCast(runtime.FLAG_PBOX)) and !getSystemFlag(@intCast(runtime.FLAG_PPLUS))) {
                setSystemFlagBit(runtime.FLAG_PLINE);
            }
        },

        runtime.FLAG_PCROS => {
            if (getSystemFlag(@intCast(runtime.FLAG_PCROS))) {
                clearSystemFlagBit(runtime.FLAG_PBOX);
                clearSystemFlagBit(runtime.FLAG_PPLUS);
            }
            if (!getSystemFlag(@intCast(runtime.FLAG_PCROS)) and !getSystemFlag(@intCast(runtime.FLAG_PBOX)) and !getSystemFlag(@intCast(runtime.FLAG_PPLUS))) {
                setSystemFlagBit(runtime.FLAG_PLINE);
            }
        },

        runtime.FLAG_PPLUS => {
            if (getSystemFlag(@intCast(runtime.FLAG_PPLUS))) {
                clearSystemFlagBit(runtime.FLAG_PBOX);
                clearSystemFlagBit(runtime.FLAG_PCROS);
            }
            if (!getSystemFlag(@intCast(runtime.FLAG_PCROS)) and !getSystemFlag(@intCast(runtime.FLAG_PBOX)) and !getSystemFlag(@intCast(runtime.FLAG_PPLUS))) {
                setSystemFlagBit(runtime.FLAG_PLINE);
            }
        },

        runtime.FLAG_PCURVE => {
            if (getSystemFlag(@intCast(runtime.FLAG_PCURVE))) {
                setSystemFlagBit(runtime.FLAG_PLINE);
            }
        },

        // Graph plot overlay interlocks: overlays and vectors are mutually
        // exclusive groups; PSHADE implies PINTG (nothing to shade without the
        // integral).
        runtime.FLAG_PINTG => {
            if (getSystemFlag(@intCast(runtime.FLAG_PINTG))) {
                clearSystemFlagBit(runtime.FLAG_VECT);
                clearSystemFlagBit(runtime.FLAG_NVECT);
            } else {
                clearSystemFlagBit(runtime.FLAG_PSHADE);
            }
        },

        runtime.FLAG_PDIFF, runtime.FLAG_PRMS => {
            if (getSystemFlag(@intCast(system_flag))) {
                clearSystemFlagBit(runtime.FLAG_VECT);
                clearSystemFlagBit(runtime.FLAG_NVECT);
            }
        },

        runtime.FLAG_PSHADE => {
            if (getSystemFlag(@intCast(runtime.FLAG_PSHADE))) {
                setSystemFlagBit(runtime.FLAG_PINTG);
                clearSystemFlagBit(runtime.FLAG_VECT);
                clearSystemFlagBit(runtime.FLAG_NVECT);
            }
        },

        runtime.FLAG_VECT => {
            if (getSystemFlag(@intCast(runtime.FLAG_VECT))) {
                clearSystemFlagBit(runtime.FLAG_NVECT);
                clearSystemFlagBit(runtime.FLAG_PINTG);
                clearSystemFlagBit(runtime.FLAG_PDIFF);
                clearSystemFlagBit(runtime.FLAG_PRMS);
                clearSystemFlagBit(runtime.FLAG_PSHADE);
            }
        },

        runtime.FLAG_NVECT => {
            if (getSystemFlag(@intCast(runtime.FLAG_NVECT))) {
                clearSystemFlagBit(runtime.FLAG_VECT);
                clearSystemFlagBit(runtime.FLAG_PINTG);
                clearSystemFlagBit(runtime.FLAG_PDIFF);
                clearSystemFlagBit(runtime.FLAG_PRMS);
                clearSystemFlagBit(runtime.FLAG_PSHADE);
            }
        },

        // Complex plot interlocks: CPXPLOT and IMPLOT are mutually exclusive.
        runtime.FLAG_CPXPLOT => {
            if (getSystemFlag(@intCast(runtime.FLAG_CPXPLOT))) {
                clearSystemFlagBit(runtime.FLAG_IMPLOT);
            }
        },

        runtime.FLAG_IMPLOT => {
            if (getSystemFlag(@intCast(runtime.FLAG_IMPLOT))) {
                clearSystemFlagBit(runtime.FLAG_CPXPLOT);
            }
        },

        runtime.FLAG_TDM24 => runtime.timeSetSystemTimeFormat(@backingInt(action)),
        runtime.FLAG_SERCON => {
            serialConsoleApply();
            if (comptime serial_console) {
                if (getSystemFlag(@intCast(runtime.FLAG_SERCON)) and serialConsoleIsOn() == 0) {
                    clearSystemFlagBit(runtime.FLAG_SERCON); // SERIO_IS_ENABLED is still 0: in the simulator the port could not be opened, or there is no free memory
                    runtime.displayCalcErrorMessage(ERROR_IO, runtime.ERR_REGISTER_LINE);
                    moreInfoOnError("In function systemFlagAction:", "the serial console port did not start.", null, null);
                }
            }
            if (!getSystemFlag(@intCast(runtime.FLAG_SERCON))) {
                clearSystemFlagBit(runtime.FLAG_T47); // T47 needs the serial console
            }
        },
        runtime.FLAG_T47 => {
            if (getSystemFlag(@intCast(runtime.FLAG_T47)) and !getSystemFlag(@intCast(runtime.FLAG_SERCON))) {
                clearSystemFlagBit(runtime.FLAG_T47); // the requests come on the serial console
                runtime.displayCalcErrorMessage(ERROR_IO, runtime.ERR_REGISTER_LINE);
                moreInfoOnError("In function systemFlagAction:", "T47 needs the serial console: set S.CON first.", null, null);
            }
        },
        else => {},
    }

    runtime.updateShiftOnTline(); // a status bar setting can have taken the room for the shift indicator, or given it back
}

pub export fn setSystemFlag(sf: u32) void {
    const system_flag: u16 = @intCast(sf & 0xffff);
    setSystemFlagBit(system_flag);
    systemFlagAction(system_flag, .set);
}

pub export fn clearSystemFlag(sf: u32) void {
    const system_flag: u16 = @intCast(sf & 0xffff);
    clearSystemFlagBit(system_flag);
    systemFlagAction(system_flag, .clear);
}

pub export fn flipSystemFlag(sf: u32) void {
    const system_flag: u16 = @intCast(sf & 0xffff);
    flipSystemFlagBit(system_flag);
    systemFlagAction(system_flag, .flip);
}

pub export fn getSystemFlag(sf: i32) bool {
    const flag = maskedFlagFromSigned(sf);

    if (flag < 64) {
        const shift: u6 = @intCast(flag);
        return (runtime.systemFlags0 & (@as(u64, 1) << shift)) != 0;
    }

    const shift: u6 = @intCast(flag - 64);
    return (runtime.systemFlags1 & (@as(u64, 1) << shift)) != 0;
}

pub export fn didSystemFlagChange(sf: i32) bool {
    const flag = maskedFlagFromSigned(sf);

    if (flag < 64) {
        const shift: u6 = @intCast(flag);
        const bit = @as(u64, 1) << shift;
        const changed = (systemFlags0Changed & bit) != 0;
        systemFlags0Changed &= ~bit;
        return changed;
    }

    if (flag < 128) {
        const shift: u6 = @intCast(flag - 64);
        const bit = @as(u64, 1) << shift;
        const changed = (systemFlags1Changed & bit) != 0;
        systemFlags1Changed &= ~bit;
        return changed;
    }

    const shift: u6 = @intCast(flag - 128);
    const bit = @as(u64, 1) << shift;
    const changed = (systemFlags2Changed & bit) != 0;
    systemFlags2Changed &= ~bit;
    return changed;
}

pub export fn setSystemFlagChanged(sf: i32) void {
    const flag = maskedFlagFromSigned(sf);

    if (flag < 64) {
        systemFlags0Changed |= @as(u64, 1) << @as(u6, @intCast(flag));
    } else if (flag < 128) {
        systemFlags1Changed |= @as(u64, 1) << @as(u6, @intCast(flag - 64));
    } else {
        systemFlags2Changed |= @as(u64, 1) << @as(u6, @intCast(flag - 128));
    }
}

pub export fn setAllSystemFlagChanged() void {
    systemFlags0Changed = ~@as(u64, 0);
    systemFlags1Changed = ~@as(u64, 0);
    systemFlags2Changed = ~@as(u64, 0);
}

/// Puts back system flags saved earlier, without the flag actions. The flags that
/// differ are marked changed for the status bar, and the status bar is cleared and
/// drawn again when one of them moves the fields on it.
pub export fn restoreSystemFlags(sf0: u64, sf1: u64) void {
    const changed0 = runtime.systemFlags0 ^ sf0;
    const changed1 = runtime.systemFlags1 ^ sf1;
    systemFlags0Changed |= changed0;
    systemFlags1Changed |= changed1;
    runtime.systemFlags0 = sf0;
    runtime.systemFlags1 = sf1;
    for (clear_status_bar_flags) |system_flag| {
        const flag = system_flag & 0x3fff;
        const changed = if (flag < 64) changed0 >> @as(u6, @intCast(flag)) else changed1 >> @as(u6, @intCast(flag - 64));
        if ((changed & 1) != 0) {
            runtime.reallyClearStatusBar(202);
            runtime.screenUpdatingMode &= ~@as(u8, runtime.SCRUPD_MANUAL_STATUSBAR);
            return;
        }
    }
}

pub export fn forceSystemFlag(sf: u32, set: c_int) void {
    if (set != 0) {
        setSystemFlag(sf);
    } else {
        clearSystemFlag(sf);
    }
}

/// Reads any flag id: system, global, local, or the extra M..W global bank. An
/// id in no band reads false.
pub export fn getFlag(flag: u16) bool {
    if ((flag & 0x8000) != 0) {
        return getSystemFlag(@as(i32, @intCast(flag)));
    }

    if (flag <= runtime.FLAG_K) {
        const index: usize = @intCast(flag / 16);
        const shift: u4 = @intCast(flag % 16);
        return (runtime.globalFlags[index] & (@as(u16, 1) << shift)) != 0;
    }

    if (flag <= runtime.LAST_LOCAL_FLAG) {
        if (runtime.currentLocalFlags != null) {
            const local_flag = flag - runtime.NUMBER_OF_GLOBAL_FLAGS;
            if (local_flag < runtime.NUMBER_OF_LOCAL_FLAGS) {
                const shift: u5 = @intCast(local_flag);
                return (runtime.currentLocalFlags[0] & (@as(u32, 1) << shift)) != 0;
            }
            reportLocalFlagNotDefined("getFlag", local_flag);
        } else {
            moreInfoOnError("In function getFlag:", "no local flags defined!", "", "");
        }

        return false;
    }

    if (flag >= runtime.FLAG_M and flag <= runtime.FLAG_W) {
        const extra_flag = flag - 99;
        const index: usize = @intCast(extra_flag / 16);
        const shift: u4 = @intCast(extra_flag % 16);
        return (runtime.globalFlags[index] & (@as(u16, 1) << shift)) != 0;
    }

    return false;
}

pub export fn fnGetSystemFlag(system_flag: u16) void {
    runtime.temporaryInformation = if (getSystemFlag(@as(i32, @intCast(system_flag))))
        runtime.TI_TRUE
    else
        runtime.TI_FALSE;
}

pub export fn fnSetFlag(flag: u16) void {
    if ((flag & 0x8000) != 0) {
        if (isWriteProtectedSystemFlag(flag)) {
            refuseWriteProtected("In function fnSetFlag:", "Tying to set a write", flag);
        } else if (flag == runtime.FLAG_ALPHA) {
            runtime.leaveTamModeIfEnabled();
            runtime.enterAlphaMode();
        } else {
            setSystemFlag(flag);
        }
        return;
    }

    setUserFlag(flag);
}

pub export fn fnClearFlag(flag: u16) void {
    if ((flag & 0x8000) != 0) {
        if (isWriteProtectedSystemFlag(flag)) {
            refuseWriteProtected("In function fnClearFlag:", "Tying to clear a write", flag);
        } else if (flag == runtime.FLAG_ALPHA) {
            runtime.leaveTamModeIfEnabled();
            runtime.leaveAlphaMode();
        } else {
            clearSystemFlag(flag);
        }
        return;
    }

    clearUserFlag(flag);
}

pub export fn fnFlipFlag(flag: u16) void {
    if ((flag & 0x8000) != 0) {
        if (isWriteProtectedSystemFlag(flag)) {
            refuseWriteProtected("In function fnFlipFlag:", "Tying to flip a write", flag);
        } else if (flag == runtime.FLAG_ALPHA) {
            runtime.leaveTamModeIfEnabled();
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_ALPHA)))) {
                runtime.leaveAlphaMode();
            } else {
                runtime.enterAlphaMode();
            }
        } else {
            flipSystemFlag(flag);
        }
        return;
    }

    flipUserFlag(flag);
}

pub export fn fnClFAll(confirmation: u16) void {
    if (confirmation == runtime.NOT_CONFIRMED and runtime.programRunStop != runtime.PGM_RUNNING) {
        runtime.requestClFAllConfirmation();
        return;
    }

    for (&runtime.globalFlags) |*entry| {
        entry.* = 0;
    }

    if (runtime.currentLocalFlags != null) {
        runtime.currentLocalFlags[0] = 0;
    }

    runtime.temporaryInformation = if (runtime.programRunStop != runtime.PGM_RUNNING)
        runtime.TI_CLEAR_ALL_FLAGS
    else
        runtime.TI_NO_INFO;
    runtime.screenUpdatingMode = runtime.SCRUPD_AUTO;
}

pub export fn fnIsFlagClear(flag: u16) void {
    setTemporaryInformationTrueFalse(!getFlag(flag));
}

pub export fn fnIsFlagSet(flag: u16) void {
    setTemporaryInformationTrueFalse(getFlag(flag));
}

pub export fn fnIsFlagClearClear(flag: u16) void {
    setTemporaryInformationTrueFalse(!getFlag(flag));
    fnClearFlag(flag);
}

pub export fn fnIsFlagSetClear(flag: u16) void {
    setTemporaryInformationTrueFalse(getFlag(flag));
    fnClearFlag(flag);
}

pub export fn fnIsFlagClearSet(flag: u16) void {
    setTemporaryInformationTrueFalse(!getFlag(flag));
    fnSetFlag(flag);
}

pub export fn fnIsFlagSetSet(flag: u16) void {
    setTemporaryInformationTrueFalse(getFlag(flag));
    fnSetFlag(flag);
}

pub export fn fnIsFlagClearFlip(flag: u16) void {
    setTemporaryInformationTrueFalse(!getFlag(flag));
    fnFlipFlag(flag);
}

pub export fn fnIsFlagSetFlip(flag: u16) void {
    setTemporaryInformationTrueFalse(getFlag(flag));
    fnFlipFlag(flag);
}

pub export fn SetSetting(jm_config: u16) void {
    for (clear_set_pairs) |pair| {
        if (jm_config == pair.clear_config) {
            fnClearFlag(pair.flag);
            runtime.fnRefreshState();
            return;
        }

        if (jm_config == pair.set_config) {
            fnSetFlag(pair.flag);
            runtime.fnRefreshState();
            return;
        }
    }

    for (flip_flags) |flag| {
        if (jm_config == flag) {
            fnFlipFlag(jm_config);
            runtime.fnRefreshState();
            return;
        }
    }

    switch (jm_config) {
        runtime.JC_NL => {
            fnFlipFlag(runtime.FLAG_NUMLOCK);
            runtime.showAlphaModeonGui();
        },
        runtime.FLAG_DENANY => {
            fnFlipFlag(jm_config);
            clearSystemFlag(runtime.FLAG_DENFIX);
        },
        runtime.FLAG_DENFIX => {
            fnFlipFlag(jm_config);
            clearSystemFlag(runtime.FLAG_DENANY);
        },
        runtime.FLAG_HOME_TRIPLE => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_HOME_TRIPLE)))) {
                clearSystemFlag(runtime.FLAG_MYM_TRIPLE);
            }
        },
        runtime.FLAG_MYM_TRIPLE => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_MYM_TRIPLE)))) {
                clearSystemFlag(runtime.FLAG_HOME_TRIPLE);
            }
        },
        runtime.FLAG_BASE_MYM => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_BASE_MYM)))) {
                clearSystemFlag(runtime.FLAG_BASE_HOME);
            }
        },
        runtime.FLAG_BASE_HOME => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_BASE_HOME)))) {
                clearSystemFlag(runtime.FLAG_BASE_MYM);
            }
        },
        runtime.FLAG_FGLNFUL => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_FGLNFUL)))) {
                clearSystemFlag(runtime.FLAG_FGLNLIM);
            }
        },
        runtime.FLAG_FGLNLIM => {
            fnFlipFlag(jm_config);
            if (getSystemFlag(@as(i32, @intCast(runtime.FLAG_FGLNLIM)))) {
                clearSystemFlag(runtime.FLAG_FGLNFUL);
            }
        },
        runtime.ITM_DREAL => fnFlipFlag(runtime.FLAG_DREAL),
        runtime.JC_UC => {
            runtime.alphaCase = if (runtime.alphaCase == runtime.AC_LOWER)
                runtime.AC_UPPER
            else
                runtime.AC_LOWER;
        },
        runtime.JC_SS => {
            runtime.scrLock = switch (runtime.scrLock) {
                runtime.NC_NORMAL => runtime.NC_SUBSCRIPT,
                runtime.NC_SUBSCRIPT => runtime.NC_SUPERSCRIPT,
                runtime.NC_SUPERSCRIPT => runtime.NC_NORMAL,
                else => runtime.NC_NORMAL,
            };
            runtime.nextChar = runtime.scrLock;
            runtime.showAlphaModeonGui();
        },
        else => {},
    }

    runtime.fnRefreshState();
}
