// SPDX-License-Identifier: GPL-3.0-only
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi");
const load_owned = @import("calc_state_load.zig");
const runtime = @import("calc_state_runtime.zig");
const rom = @import("dmcp_rom");
const calc_state_build_options = @import("calc_state_build_options");
const save_owned = @import("calc_state_save.zig");
const restore_owned = @import("calc_state_restore.zig");

const is_dmcp_build = builtin.target.os.tag == .freestanding;

// This object parses the state file, so its restore functions raise
// `@setRuntimeSafety(true)` -- see calc_state_restore.zig. On the firmware that
// would otherwise drag in Zig's message-formatting panic handler; here a safety
// failure traps directly instead. Hosted targets keep the default handler, so the
// testSuite still reports the message and the stack trace. Must be declared in
// this ROOT file: `std.lang` reads `root.panic` and nowhere else.
pub const panic = abi.trap_panic.namespace;

var compat_saved_calc_model: u16 = 0;
var compat_loaded_version: u32 = 0;

fn saveCalcBackupHost() callconv(.c) void {
    runtime.saveCalcBackup();
}

fn restoreCalcBackupHost() callconv(.c) void {
    runtime.restoreCalcBackup();
}

comptime {
    // The scalar-state owners live in their own module (core/state/state.zig).
    // Imported by NAME so this owner is not their compilation carrier.
    _ = @import("core_state");
    if (!is_dmcp_build) {
        @export(&saveCalcBackupHost, .{ .name = "saveCalc" });
        @export(&restoreCalcBackupHost, .{ .name = "restoreCalc" });
    }
}

pub export fn doLoad(load_mode: u16, s: u16, n: u16, d: u16, load_type: u16) void {
    load_owned.doLoad(load_mode, s, n, d, load_type);
}

pub export fn fnLoad(load_mode: u16) void {
    load_owned.load(load_mode);
}

pub export fn fnLoadAuto() void {
    load_owned.loadAuto();
}

pub export fn fnSaveAuto(unused_but_mandatory_parameter: u16) void {
    load_owned.saveAuto(unused_but_mandatory_parameter);
}

pub export fn fnSave(save_mode: u16) void {
    load_owned.save(save_mode);
}

pub export fn z47_calc_state_reset_load_context() void {
    compat_saved_calc_model = 0;
    compat_loaded_version = 0;
}

pub export fn z47_calc_state_set_saved_calc_model(saved_calc_model: u16) void {
    compat_saved_calc_model = saved_calc_model;
}

pub export fn z47_calc_state_get_saved_calc_model() u16 {
    return compat_saved_calc_model;
}

pub export fn z47_calc_state_set_loaded_version(version: u32) void {
    compat_loaded_version = version;
}

pub export fn z47_calc_state_get_loaded_version() u32 {
    return compat_loaded_version;
}

pub export fn z47_calc_state_get_version_allowed() u32 {
    return runtime.VERSION_ALLOWED;
}

pub export fn z47_calc_state_get_config_file_version() u32 {
    return runtime.CONFIG_FILE_VERSION;
}

pub export fn z47_calc_state_restore_one_section(load_mode: u16, s: u16, n: u16, d: u16, allow_user_keys: bool) bool {
    // Host-only: DMCP firmware loads via the C retained path, so this symbol is
    // never called there. `comptime` forces the host branch out of firmware.
    return restore_owned.restoreOneSection(load_mode, s, n, d, allow_user_keys);
}

pub export fn z47_calc_state_save_sections() void {
    // Host-only: the DMCP firmware saves via the C retained path, so this symbol
    // is never called there. Gating it keeps the Zig section writer out of
    // firmware (byte-identical flash) while
    // still resolving the io_owned extern.
    save_owned.writeSaveSections();
}

// Upstream generates six of these from two macros (saveRestoreCalcState.c:1056):
//   #define stringToIntFunc(name, type)  type name(const char *s) { return (type)strtol (s, NULL, 0); }
//   #define stringToUintFunc(name, type) type name(const char *s) { return (type)strtoul(s, NULL, 0); }
// One macro, so one behaviour: base 0 (so `0x` is hex and a leading `0` octal),
// and an out-of-range result NARROWS rather than being replaced.
//
// Porting the six one at a time is how four of them drifted to
// `std.fmt.parseInt(.., 10) catch 0` -- a different base AND a different answer on
// overflow -- while stringToInt8 and stringToUint16 below kept the macro's shape.
// Nothing could see it: the twin scan pairs functions ACROSS the two load
// families and all six live here, and the parity oracles only ever feed them
// plain decimal. report-twin-divergence.py --macro-families is the detector built
// for this class; it reports zero for this family only while all six
// bodies agree, so keep them identical to their siblings below.
//
// Do NOT confuse these with calc_state_text.zig's toUint8/toUint16/toUint32/
// toInt16, which are a DIFFERENT upstream family: file-static helpers that pass
// base 10 explicitly. The section parsers use those, which is why zero-padded
// register names like "R.08" are unaffected by the base here.
// WIDTH-CONTRACT: accepted -- the result is truncated to u8, so both targets
// return an in-range byte and only WHICH byte differs. Reached from the .p47
// loader's program bytes, where a window value is a corrupt file either way.
pub export fn stringToUint8(str: [*:0]const u8) u8 {
    return @truncate(strtoul(str, null, 0));
}

// WIDTH-CONTRACT: accepted -- the widest of the family and the one that matters.
// A window value gives the host the true low bits and the firmware 0xFFFFFFFF, so
// `pgmSizeInByte` differs: the host may see a small size and load a degenerate
// program, the firmware sees a huge one and its `+2 > UINT16_MAX` guard refuses.
// Both are safe outcomes; upstream has the same split and z47 reproduces it.
pub export fn stringToUint32(str: [*:0]const u8) u32 {
    return @truncate(strtoul(str, null, 0));
}

// WIDTH-CONTRACT: accepted -- signed, so the divergence opens at 2**31 and never
// closes. Reached from bufferize's exponent, which the entry path bounds long
// before that magnitude; truncation to i16 keeps the result in range regardless.
pub export fn stringToInt16(str: [*:0]const u8) i16 {
    return @truncate(strtol(str, null, 0));
}

// WIDTH-CONTRACT: accepted -- as stringToInt16, and full-width, so a window value
// is the host's low bits against the firmware's 2**31-1. Consumers are the AIM
// base/exponent and backup fields; none indexes memory with the result.
pub export fn stringToInt32(str: [*:0]const u8) i32 {
    return @truncate(strtol(str, null, 0));
}

// NOT a member of the stringTo* macro family above, despite the resemblance.
// c43 writes it out by hand next to the file-static toUint8/toUint16/toUint32:
//
//   int32_t toInt32(const char *str) { return strtol(str, NULL, 10); }
//
// Base TEN, explicitly. z47 had aliased it to stringToInt32, which is base 0 --
// so a zero-padded field read "010" as 8 and refused "08" and "09" outright,
// while c43 read 10, 8 and 9. Found by the differential against
// c43's own saveRestoreCalcState.c, which the previous hand-written oracle could
// not see because it only ever fed the parsers plain unpadded decimal.
//
// Keep it OUT of the macro family: report-twin-divergence.py --macro-families
// pairs the six siblings above and this is deliberately not one of them.
//
// WIDTH-CONTRACT: accepted -- identical to stringToInt32's window, and upstream
// has the same split: `strtol` returns a 64-bit `long` on the Linux/macOS hosts
// and a 32-bit one on the firmware and on Windows, so a value past 2**31 gives
// the host its low bits after the @truncate and the firmware LONG_MAX. Consumers
// are OTHER_CONFIGURATION_STUFF's signed scalar fields, none of which indexes
// memory with the result, and a file carrying such a value is corrupt either way.
pub export fn toInt32(str: [*:0]const u8) i32 {
    return @truncate(strtol(str, null, 10));
}

// True when a short integer of the file has a base outside 2 to 16: the entry is
// skipped. The error is displayed at the end of the load, because a new named
// variable clears lastErrorCode.
pub var shortIntegerRefused: bool = false;

// True when a matrix of the file has a dimension outside 1 to 4095: the entry is
// skipped, and the error is displayed at the end of the load as for a short
// integer.
pub var matrixRefused: bool = false;

// EXTRA_INFO_ON_CALC_ERROR: the line of the file the last restored byte is on,
// and that byte.
pub var restoredLine: u32 = 0;
var restoredByte: u8 = 0;

pub fn restore(buffer: [*c]u8, size: u32) u32 {
    const restoredBytes = runtime.ioFileRead(buffer, size);

    if (comptime calc_state_build_options.extra_info_on_calc_error) {
        if (restoredBytes != 0) {
            if (restoredByte == '\n') {
                restoredLine +%= 1;
            }
            restoredByte = buffer[0];
        }
    }
    return restoredBytes;
}

pub fn startRestore() void {
    shortIntegerRefused = false;
    matrixRefused = false;
    if (comptime calc_state_build_options.extra_info_on_calc_error) {
        restoredLine = 1;
        restoredByte = 0;
    }
}

pub export fn readLine(line: [*c]u8, maxLen: usize) void {
    const out = line orelse return;
    if (maxLen == 0) {
        return;
    }
    const end = maxLen - 1; // last writable slot; reserve one byte for '\0'
    var idx: usize = 0;

    if (runtime.ioEof() == 0) {
        _ = restore(&out[idx], 1);
        while ((out[idx] == '\n' or out[idx] == '\r') and runtime.ioEof() == 0) {
            _ = restore(&out[idx], 1);
        }

        while (idx < end and out[idx] != '\n' and out[idx] != '\r' and runtime.ioEof() == 0) {
            idx += 1;
            _ = restore(&out[idx], 1);
        }
        // line longer than buffer: drain to EOL so the next read resyncs
        while (out[idx] != '\n' and out[idx] != '\r' and runtime.ioEof() == 0) {
            _ = restore(&out[idx], 1);
        }
    }

    out[idx] = 0;
}

// read2Lines (saveRestoreCalcState.c): like readLine but reads two lines,
// preserving an empty line between registers saved as empty strings — it has to
// disambiguate CRLF/LFCR pairs from a genuine blank line.
pub export fn read2Lines(line1: [*c]u8, maxLen1: usize, line2: [*c]u8, maxLen2: usize) void {
    const l1 = line1 orelse return;
    const l2 = line2 orelse return;
    // last writable slot in each buffer (one byte reserved for '\0')
    const end1: usize = if (maxLen1 == 0) 0 else maxLen1 - 1;
    const end2: usize = if (maxLen2 == 0) 0 else maxLen2 - 1;
    var idx1: usize = 0;
    if (runtime.ioEof() == 0) {
        _ = restore(&l1[idx1], 1);
        while ((l1[idx1] == '\n' or l1[idx1] == '\r') and runtime.ioEof() == 0) {
            _ = restore(&l1[idx1], 1);
        }
        while (idx1 < end1 and l1[idx1] != '\n' and l1[idx1] != '\r' and runtime.ioEof() == 0) {
            idx1 += 1;
            _ = restore(&l1[idx1], 1);
        }
        // overflow: drain to EOL so eol1 and the file position stay correct
        while (l1[idx1] != '\n' and l1[idx1] != '\r' and runtime.ioEof() == 0) {
            _ = restore(&l1[idx1], 1);
        }
    }
    const eol1 = l1[idx1];
    l1[idx1] = 0;

    var idx2: usize = 0;
    if (runtime.ioEof() == 0) {
        _ = restore(&l2[idx2], 1);
        const eol2 = l2[idx2];
        if ((((eol1 == '\n') and (eol2 == '\n')) or ((eol1 == '\r') and (eol2 == '\r'))) and runtime.ioEof() == 0) {
            l2[idx2] = 0;
            return;
        }
        if ((((eol1 == '\r') and (eol2 == '\n')) or ((eol1 == '\n') and (eol2 == '\r'))) and runtime.ioEof() == 0) {
            _ = restore(&l2[idx2], 1);
            if (((l2[idx2] == '\n') or (l2[idx2] == '\r')) and runtime.ioEof() == 0) {
                l2[idx2] = 0;
                return;
            }
        }
        while (idx2 < end2 and l2[idx2] != '\n' and l2[idx2] != '\r' and runtime.ioEof() == 0) {
            idx2 += 1;
            _ = restore(&l2[idx2], 1);
        }
        // overflow: drain to EOL so the next read resyncs
        while (l2[idx2] != '\n' and l2[idx2] != '\r' and runtime.ioEof() == 0) {
            _ = restore(&l2[idx2], 1);
        }
    }
    l2[idx2] = 0;
}

// Canonical string→number leaf helpers (saveRestoreCalcState.c), base 0 like the
// C strtol/strtoul/strtoll/strtoull originals. The int16/int32/uint8/
// uint32 members of the same two macro families are exported above; until
// this comment once claimed base 0 for them while they parsed base 10.
extern fn strtoll(s: [*c]const u8, endptr: ?*[*c]u8, base: c_int) c_longlong;
extern fn strtoull(s: [*c]const u8, endptr: ?*[*c]u8, base: c_int) c_ulonglong;
extern fn strtol(s: [*c]const u8, endptr: ?*[*c]u8, base: c_int) c_long;
extern fn strtoul(s: [*c]const u8, endptr: ?*[*c]u8, base: c_int) c_ulong;
// WIDTH-CONTRACT: no-width-question -- `long long` is 64-bit on every target.
pub export fn stringToInt64(str: [*:0]const u8) i64 {
    return @intCast(strtoll(str, null, 0));
}
// WIDTH-CONTRACT: no-width-question -- `long long` is 64-bit on every target.
pub export fn stringToUint64(str: [*:0]const u8) u64 {
    return @intCast(strtoull(str, null, 0));
}
// WIDTH-CONTRACT: accepted -- truncated to i8; only the backup path reads it, and
// that path is a reduced port with no consumer that indexes memory.
pub export fn stringToInt8(str: [*:0]const u8) i8 {
    return @truncate(strtol(str, null, 0));
}
// WIDTH-CONTRACT: accepted -- truncated to u16; backup path only, as stringToInt8.
pub export fn stringToUint16(str: [*:0]const u8) u16 {
    return @truncate(strtoul(str, null, 0));
}
// Pre-001090500 reverse-blue-key parameter migration (saveRestoreCalcState.c).
pub export fn convert001090400T001090500(parameter: u8, offset: u8) u8 {
    return if (parameter < 20) parameter +% offset else parameter;
}

// Holds a register's 4 character type tag plus the ":MULTPI" and "p" markers
// textTag() appends, so 13 bytes at most. A unit register's tag takes its whole
// expression, "Real:U{kg*m/s^2}", so with the unit algebra the unit spelling sets
// the size. File-static in saveRestoreCalcState.c; here it stays a symbol because
// z47 splits that file across the register codec and save owners.
pub const AIM_BUFFER_1_LENGTH = if (calc_state_build_options.option_unit_algebra) 124 else 16;
comptime {
    std.debug.assert(AIM_BUFFER_1_LENGTH >= "Cplx".len + ":MULTPI".len + "p".len + 1);
    std.debug.assert(!calc_state_build_options.option_unit_algebra or AIM_BUFFER_1_LENGTH >= "Real:U{".len + 1 + abi.units.UNIT_ASCII_MAX + "}".len + 1);
}
pub export var aimBuffer1: [AIM_BUFFER_1_LENGTH]u8 = @splat(0);

// hal/io.h: the state file and its autosave twin, by model, under SAVFILES.
const USER_R47: u16 = 66;
const SAVE_DIR = "SAVFILES";
const SAVE_FILE = if (calc_state_build_options.calc_model_user_id == USER_R47) "R47.sav" else "C47.sav";
const AUTO_SAVE_FILE = if (calc_state_build_options.calc_model_user_id == USER_R47) "R47auto.sav" else "C47auto.sav";
const NOT_CONFIRMED: u16 = 9878; // items.h
const ERROR_IO: u8 = 17;
const REGISTER_X: i16 = 100;
const ERR_REGISTER_LINE: i16 = 102; // REGISTER_Z
// FatFs FRESULT: a file or a path that is not there is not an error for a delete.
const FR_OK: c_uint = 0;
const FR_NO_FILE: c_uint = 4;
const FR_NO_PATH: c_uint = 5;
extern fn setConfirmationMode(handler: *const fn (u16) callconv(.c) void) void;
extern fn displayCalcErrorMessage(error_code: u8, err_message_register_line: i16) void;
extern fn moreInfoOnError(msg1: [*:0]const u8, msg2: ?[*:0]const u8, msg3: ?[*:0]const u8, msg4: ?[*:0]const u8) void;
extern var errorMessage: [*:0]u8;
extern fn remove(pathname: [*:0]const u8) c_int;
// errno, by the libc's own accessor: this object is compiled without a libc
// dependency of its own, so std.c's accessor is out of reach, while the plain
// extern resolves in the executable that links it.
const errnoLocation = switch (builtin.target.os.tag) {
    .windows => struct {
        extern fn _errno() *c_int;
    }._errno,
    .macos, .ios, .tvos, .watchos, .visionos => struct {
        extern fn __error() *c_int;
    }.__error,
    else => struct {
        extern fn __errno_location() *c_int;
    }.__errno_location,
};

pub export fn fnDeleteBackup(confirmation: u16) void {
    if (confirmation == NOT_CONFIRMED) {
        setConfirmationMode(&fnDeleteBackup);
    } else if (comptime is_dmcp_build) {
        _ = rom.sys_disk_write_enable(1);
        var result = rom.f_unlink(SAVE_DIR ++ "\\" ++ SAVE_FILE);
        if (result != FR_OK and result != FR_NO_FILE and result != FR_NO_PATH) {
            displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
        }
        result = rom.f_unlink(SAVE_DIR ++ "\\" ++ AUTO_SAVE_FILE);
        if (result != FR_OK and result != FR_NO_FILE and result != FR_NO_PATH) {
            displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
        }
        _ = rom.sys_disk_write_enable(0);
    } else {
        const result = remove(SAVE_DIR ++ "/" ++ SAVE_FILE);
        if (result == -1) {
            const e: c_int = errnoLocation().*;
            if (e != @backingInt(std.c.E.NOENT)) {
                displayCalcErrorMessage(ERROR_IO, ERR_REGISTER_LINE);
                if (comptime calc_state_build_options.extra_info_on_calc_error) {
                    abi.fmtCStr(errorMessage, "removing the backup failed with error code {d}", .{e});
                    moreInfoOnError("In function fnDeleteBackup:", errorMessage, null, null);
                }
            }
        }
    }
}

pub export fn fnLoadedFile(unused_but_mandatory_parameter: u16) void {
    _ = unused_but_mandatory_parameter;
}
