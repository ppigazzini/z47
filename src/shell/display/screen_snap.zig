// SPDX-License-Identifier: GPL-3.0-only
//
// Frontier screen helpers. Ports, verbatim:
//
//  1. versionStr / versionStr2 — the two version strings shown by the
//     TI_VERSION / TI_BACKUP_RESTORED render branches in frontier_screen_owned.
//     Upstream assembles them from the generated VERSION_STRING (VCS id), the C
//     preprocessor __DATE__ and VERSION1. We reproduce them faithfully from
//     build options that frontier.zig computes the SAME way generated.zig builds
//     version.h (git describe + date), so no C preprocessor stamp is needed.
//     versionToRegisterX leaves a third, shorter string in X.
//
//  2. fnSNAP backup helpers (z47_frontier_snap_*) — the message-buffer xcopy
//     dance around frontier_screen.fnScreenDump() on host / standardScreenDump() on firmware,
//     plus the TAM-buffer save/restore.
//
//  3. copyRegisterToClipboardString (+ the file-local angularUnitToString) —
//     the ~200-line register-to-text formatter called by print.c and
//     textfiles.c. Compiled for both host (PC_BUILD) and firmware (DMCP_BUILD),
//     so it is unconditional here.
//
//  4. letteredRegisterName — the trivial registerFlagLetters[] lookup, externed
//     by the print / textfiles / solver owners and upstream C.
//
//  5. The host-only (PC_BUILD) text clipboard helpers:
//     copy{RegisterX,StackRegisters,AllRegisters}ToClipboard and the
//     copyStackRegistersToClipboardString builder. They hand the text to the GUI
//     HAL's guiSetClipboardText and are dead on firmware (gated by comptime
//     !dmcp_build). The screen image copies belong to the simulator's LCD HAL.

const std = @import("std");
const frontier_build_options = @import("frontier_build_options");
const dmcp_build: bool = frontier_build_options.dmcp_build;
const option_unit_algebra: bool = frontier_build_options.option_unit_algebra;

// ---------------------------------------------------------------------------
// Types (typeDefinitions.h ABI)
// ---------------------------------------------------------------------------
const bool_t = u8;
const calcRegister_t = i16;
const angularMode_t = c_int;
const real34_t = abi.Real34;
const complex34_t = abi.Complex34;
const abi = @import("abi"); // shared ABI bindings
const frontier_char_string = @import("text/char_string.zig");
const frontier_display = @import("display.zig");
const frontier_register_value_conversions = @import("../register_value_conversions.zig");
const frontier_screen = @import("screen.zig");
const real_t = abi.Real;
const realContext_t = abi.RealContext;
const mp_limb_t = usize;
const mpz_struct = abi.Mpz;
const longInteger_t = [1]mpz_struct;
// matrixHeader_t: rows:12, cols:12, mtag:6, notUsed:2 (only rows/cols read).
const matrixHeader_t = abi.MatrixHeader;

// ---------------------------------------------------------------------------
// Constants (defines.h / registers.h / fonts.h)
// ---------------------------------------------------------------------------
const REAL34_SIZE_IN_BYTES: usize = 16;
const MATRIX_HEADER_SIZE: usize = 4;
const STR_LGINT_HEADER_SIZE: usize = 4;

const ERROR_MESSAGE_LENGTH: i32 = 512;
const AIM_BUFFER_LENGTH: u32 = 1024;
const NIM_BUFFER_LENGTH: u32 = 200;
const TAM_BUFFER_LENGTH: u32 = 80;

const SCREEN_WIDTH: c_int = 400;
const SCREEN_HEIGHT: c_int = 240;
const SOFTMENU_HEIGHT: c_int = 23;
const Y_POSITION_OF_REGISTER_X_LINE: c_int = 132;
const Y_POSITION_OF_MENU_TOP: c_int = SCREEN_HEIGHT - SOFTMENU_HEIGHT * 3;
const SCRUPD_AUTO: u8 = 0;

const FIRST_LETTERED_REGISTER: calcRegister_t = 100;
const FIRST_LOCAL_REGISTER: calcRegister_t = 7000;
const REGISTER_X: calcRegister_t = 100;
const REGISTER_K: calcRegister_t = 111;
const LAST_SPARE_REGISTER: calcRegister_t = 125;
const NUMBER_OF_STATISTICAL_SUMS: i32 = 28;

const dtLongInteger: u32 = 0;
const dtReal34: u32 = 1;
const dtComplex34: u32 = 2;
const dtTime: u32 = 3;
const dtDate: u32 = 4;
const dtString: u32 = 5;
const dtReal34Matrix: u32 = 6;
const dtComplex34Matrix: u32 = 7;
const dtShortInteger: u32 = 8;
const dtConfig: u32 = 9;

// typeDefinitions.h:223-227 — Grad=1, Degree=2, DMS=3, MultPi=4 (was mis-valued:
// amMultPi=1/amGrad=2/amDegree=3/amDMS=4, which scrambled the angle annunciator strings).
const amRadian: angularMode_t = 0;
const amGrad: angularMode_t = 1;
const amDegree: angularMode_t = 2;
const amDMS: angularMode_t = 3;
const amMultPi: angularMode_t = 4;
const amNone: angularMode_t = 5;
const amAngleMask: u32 = 15;

const FLAG_CPXj: c_int = 0x8005;
const FLAG_BOLD: c_int = 0x8069;

// STD_* glyph byte sequences (fonts.h).
const STD_pi = "\x83\xc0";
const STD_DEGREE = "\x80\xb0";
const STD_op_i = "\xa1\x48";
const STD_op_j = "\xa1\x49";
const STD_SIGMA = "\x83\xa3";
const STD_SUP_2 = "\xa1\x62";
const STD_SUP_3 = "\xa1\x63";
const STD_SUP_4 = "\xa1\x64";
const STD_CROSS = "\x80\xd7";

// LINEBREAK: defines.h picks the separator per host OS -- "\n" on Linux, "\n\r"
// on Windows, "\r\n" on macOS -- and "\n\r" on firmware. The clipboard and CSV
// text this owner builds is read by a host text editor, so the host's own
// convention is the whole point of the macro; collapsing it to "\n" would hand
// Windows and macOS users a single-line file.
const LINEBREAK = if (dmcp_build)
    "\n\r"
else switch (@import("builtin").target.os.tag) {
    .windows => "\n\r",
    .macos => "\r\n",
    else => "\n",
};
// CLIPBOARD_LINEBREAK: the value-string line break for the clipboard and TSV
// builders. GTK adds the host CR on paste, so the host form stays LF-only; the
// hardware keeps its existing break at the shared matrix sites.
const CLIPBOARD_LINEBREAK = if (dmcp_build) LINEBREAK else "\n";

// CLIPSTR: 30000 on host (PC_BUILD), TMP_STR_LENGTH (2560) on firmware.
const CLIPSTR: usize = if (dmcp_build) 2560 else 30000;

// The bytes copyRegisterToClipboardString needs for a register, terminator
// included. On the host a matrix adds the element sizes the matrix writer takes:
// 46 bytes a real element, 92 a complex one. The firmware writes into CLIPSTR.
fn clipboardBytes(regist: calcRegister_t) usize {
    if (comptime dmcp_build) return CLIPSTR;
    const dataType = getRegisterDataType(regist);
    if (dataType == dtReal34Matrix or dataType == dtComplex34Matrix) {
        const matrixHeader = regMatrixHeader(regist);
        const elementBytes: usize = if (dataType == dtReal34Matrix) 46 else 92;
        return CLIPSTR + @as(usize, matrixHeader.matrixRows) * matrixHeader.matrixColumns * elementBytes;
    }
    return CLIPSTR;
}
extern fn malloc(size: usize) ?[*]u8;
extern fn free(ptr: ?*anyopaque) void;

// ---------------------------------------------------------------------------
// Version strings (build-stamp, assembled in frontier.zig)
// ---------------------------------------------------------------------------
fn nullTerm(comptime s: []const u8) [s.len + 1:0]u8 {
    var arr: [s.len + 1:0]u8 = undefined;
    @memcpy(arr[0..s.len], s);
    arr[s.len] = 0;
    return arr;
}
const version_str_bytes = frontier_build_options.version_str;
const version_str2_bytes = frontier_build_options.version_str2;
pub export const versionStr: [version_str_bytes.len + 1:0]u8 = nullTerm(version_str_bytes);
pub export const versionStr2: [version_str2_bytes.len + 1:0]u8 = nullTerm(version_str2_bytes);

// versionDateStr closes versionStr2's trailing ", dd ". __DATE__ pads a
// single-digit day to two columns; the single-digit arm shifts every later
// column one place left so one space separates day from month and from year,
// and the '.' lands one place early with the spare byte left NUL. The twelve
// bytes plus the sentinel are the thirteen __DATE__ derives.
fn versionDate(comptime d: []const u8) [12:0]u8 {
    const padded = d[4] == ' ';
    return .{
        d[0],                       d[1],                        d[2],                       ' ',
        if (padded) d[5] else d[4], if (padded) ' ' else d[5],   if (padded) d[7] else ' ',  if (padded) d[8] else d[7],
        if (padded) d[9] else d[8], if (padded) d[10] else d[9], if (padded) '.' else d[10], if (padded) 0 else '.',
    };
}
pub export const versionDateStr: [12:0]u8 = versionDate(frontier_build_options.compile_date);

const version_str_x_bytes = frontier_build_options.version_str_x;
const versionStrX = nullTerm(version_str_x_bytes);

// Writes the model, release number and commit id as a string to register X, lifting
// the stack.
pub export fn versionToRegisterX() callconv(.c) void {
    const size = version_str_x_bytes.len + 1;
    liftStack();
    _ = reallocateRegister(REGISTER_X, dtString, abi.block_math.toBlocks(u16, size), amNone);
    @memcpy(regStringData(REGISTER_X)[0..size], versionStrX[0..size]);
}

// ---------------------------------------------------------------------------
// Globals / runtime / libc externs
// ---------------------------------------------------------------------------
extern var tmpString: [*c]u8;
extern var errorMessage: [*c]u8;
extern var tamBuffer: [*c]u8;
extern var statisticalSumsPointer: [*c]real_t;
extern var shortIntegerWordSize: u8;
extern var ctxtReal34: realContext_t;

const baseDigits = @extern([*c]const u8, .{ .name = "baseDigits" });
const registerFlagLetters = @extern([*c]const u8, .{ .name = "registerFlagLetters" });

extern fn strlen(s: [*c]const u8) usize;
extern fn strcpy(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strcat(dst: [*c]u8, src: [*c]const u8) [*c]u8;
extern fn strchr(s: [*c]const u8, c: c_int) [*c]u8;

extern fn getSystemFlag(sf: c_int) bool_t;
extern fn setSystemFlag(sf: u32) void;
extern fn clearSystemFlag(sf: u32) void;
extern var screenUpdatingMode: u8;
extern fn getRegisterDataType(regist: calcRegister_t) u32;
extern fn getRegisterDataPointer(regist: calcRegister_t) [*c]align(4) u8;
extern fn getRegisterTag(regist: calcRegister_t) u32;
extern fn liftStack() void;
extern fn reallocateRegister(regist: calcRegister_t, dataType: u32, dataSizeWithoutDataLenBlocks: u16, tag: u32) bool;
extern fn unitToAsciiString(blob: *const abi.units.UnitBlob, out: [*]u8) void; // reached only under option_unit_algebra

extern fn __gmpz_clear(p: *mpz_struct) void;

extern fn standardScreenDump() void;

// decimal helpers (decQuad/decNumber macros in C).
extern fn decQuadReduce(r: *real34_t, op: *const real34_t, ctx: *realContext_t) *real34_t;
extern fn decQuadToString(dq: *const real34_t, str: [*c]u8) [*c]u8;
extern fn decNumberToString(r: *const real_t, str: [*c]u8) [*c]u8;

fn real34Reduce(operand: *const real34_t, res: *real34_t) void {
    _ = decQuadReduce(res, operand, &ctxtReal34);
}
fn real34ToString(source: *const real34_t, destination: [*c]u8) void {
    _ = decQuadToString(source, destination);
}
// real34IsNegative / real34SetPositiveSign are byte-level macros on bytes[15].
fn real34IsNegative(source: *const real34_t) bool {
    return (source.bytes[15] & 0x80) == 0x80;
}
fn real34SetPositiveSign(operand: *real34_t) void {
    operand.bytes[15] &= 0x7F;
}
fn realToString(source: *const real_t, destination: [*c]u8) void {
    _ = decNumberToString(source, destination);
}
fn getRegisterAngularMode(reg: calcRegister_t) u32 {
    return getRegisterTag(reg) & amAngleMask;
}
fn getRegisterShortIntegerBase(reg: calcRegister_t) u32 {
    return getRegisterTag(reg);
}
fn longIntegerFree(op: *mpz_struct) void {
    __gmpz_clear(op);
}
fn stringByteLength(s: [*c]const u8) i32 {
    return @intCast(strlen(s));
}
// COMPLEX_UNIT: STD_op_j when FLAG_CPXj is set, else STD_op_i.
fn complexUnit() [*:0]const u8 {
    return if (getSystemFlag(FLAG_CPXj) != 0) STD_op_j else STD_op_i;
}

// REGISTER_* data accessors.
const regReal34 = abi.registerReal34Aligned;
const regImag34 = abi.registerImag34Aligned;
const regMatrixHeader = abi.registerMatrixHeaderAligned;
fn regReal34MatrixElems(reg: calcRegister_t) [*]real34_t {
    return abi.registerReal34MatrixElements(reg);
}
fn regComplex34MatrixElems(reg: calcRegister_t) [*]complex34_t {
    return abi.registerComplex34MatrixElements(reg);
}
const regStringData = abi.registerString;

// ---------------------------------------------------------------------------
// fnSNAP backup helpers
// ---------------------------------------------------------------------------
pub fn z47_frontier_snap_screenshot_with_message_backup() void {
    if (comptime dmcp_build) {
        standardScreenDump();
    } else {
        const len = AIM_BUFFER_LENGTH + NIM_BUFFER_LENGTH + TAM_BUFFER_LENGTH + @as(u32, @intCast(ERROR_MESSAGE_LENGTH));
        _ = frontier_char_string.xcopy(tmpString, errorMessage, len);
        frontier_screen.fnScreenDump(0);
        _ = frontier_char_string.xcopy(errorMessage, tmpString, len);
    }
}

pub fn z47_frontier_snap_backup_tam(dst: [*c]u8) void {
    _ = frontier_char_string.xcopy(dst, tamBuffer, TAM_BUFFER_LENGTH);
}

pub fn z47_frontier_snap_restore_tam(src: [*c]const u8) void {
    _ = frontier_char_string.xcopy(tamBuffer, src, TAM_BUFFER_LENGTH);
}

// ---------------------------------------------------------------------------
// letteredRegisterName
// ---------------------------------------------------------------------------
pub export fn letteredRegisterName(regist: calcRegister_t) callconv(.c) u8 {
    return registerFlagLetters[@intCast(regist - FIRST_LETTERED_REGISTER)];
}

// ---------------------------------------------------------------------------
// angularUnitToString (file-local)
// ---------------------------------------------------------------------------
fn angularUnitToString(angularMode: angularMode_t, string: [*c]u8) void {
    switch (angularMode) {
        amRadian => _ = strcpy(string, "r"),
        amMultPi => _ = strcpy(string, STD_pi),
        amGrad => _ = strcpy(string, "g"),
        amDegree => _ = strcpy(string, STD_DEGREE),
        amDMS => _ = strcpy(string, "d.ms"),
        amNone => {},
        else => _ = strcpy(string, "?"),
    }
}

// ---------------------------------------------------------------------------
// copyRegisterToClipboardString (PC_BUILD || DMCP_BUILD => always)
// ---------------------------------------------------------------------------
pub export fn copyRegisterToClipboardString(regist: calcRegister_t, clipboardString: [*c]u8, forPrinter: bool_t) callconv(.c) void {
    // Off the stack: this runs under stackregister_csv_out, and the pair overran
    // the DM42 stack grant.
    const buf: [*c]u8 = malloc(clipboardBytes(regist)) orelse {
        clipboardString[0] = 0;
        return;
    };
    defer free(buf);

    switch (getRegisterDataType(regist)) {
        dtLongInteger => {
            var lgInt: longInteger_t = undefined;
            frontier_register_value_conversions.convertLongIntegerRegisterToLongInteger(regist, &lgInt[0]);
            frontier_display.longIntegerToAllocatedString(&lgInt[0], buf, @intCast(CLIPSTR));
            longIntegerFree(&lgInt[0]);
        },

        dtTime => {
            frontier_display.timeToDisplayString(regist, buf, 0);
        },

        dtDate => {
            frontier_display.dateToDisplayString(regist, buf);
        },

        dtString => {
            const regData = getRegisterDataPointer(regist);
            if (regData != null) {
                const regStr = regStringData(regist);
                _ = frontier_char_string.xcopy(buf, regStr, @intCast(stringByteLength(regStr) + 1));
            }
        },

        dtReal34Matrix => {
            const matrixHeader = regMatrixHeader(regist);
            var real34 = regReal34MatrixElems(regist);
            var reduced: real34_t = undefined;
            const rows: u32 = matrixHeader.matrixRows;
            const columns: u32 = matrixHeader.matrixColumns;
            abi.fmtCStr(buf, "{d}x{d}", .{ rows, columns });

            var i: u32 = 0;
            while (i < rows * columns) : (i += 1) {
                _ = strcat(buf, CLIPBOARD_LINEBREAK);
                const len = strlen(buf);

                real34Reduce(&real34[0], &reduced);
                real34 += 1;
                real34ToString(&reduced, buf + len);

                if (strchr(buf + len, '.') == null and strchr(buf + len, 'E') == null) {
                    _ = strcat(buf + len, ".");
                }
            }
        },

        dtComplex34Matrix => {
            const matrixHeader = regMatrixHeader(regist);
            var complex34 = regComplex34MatrixElems(regist);
            var reduced: real34_t = undefined;
            const rows: u32 = matrixHeader.matrixRows;
            const columns: u32 = matrixHeader.matrixColumns;
            abi.fmtCStr(buf, "{d}x{d}", .{ rows, columns });

            var i: u32 = 0;
            while (i < rows * columns) : (i += 1) {
                _ = strcat(buf, CLIPBOARD_LINEBREAK);
                var len = strlen(buf);

                // Real part
                real34Reduce(&complex34[0].real, &reduced);
                real34ToString(&reduced, buf + len);
                if (strchr(buf + len, '.') == null and strchr(buf + len, 'E') == null) {
                    _ = strcat(buf + len, ".");
                }
                len = strlen(buf);

                // Imaginary part
                const imagPart: *const real34_t = &complex34[0].imag;
                real34Reduce(imagPart, &reduced);
                if (real34IsNegative(&reduced)) {
                    abi.fmtCStr(buf + len, " - {s}x", .{@as([*:0]const u8, complexUnit())});
                    len += 5;
                    real34SetPositiveSign(&reduced);
                    real34ToString(&reduced, buf + len);
                } else {
                    abi.fmtCStr(buf + len + strlen(buf + len), " + {s}x", .{@as([*:0]const u8, complexUnit())});
                    len += 5;
                    real34ToString(&reduced, buf + len);
                }
                if (strchr(buf + len, '.') == null and strchr(buf + len, 'E') == null) {
                    _ = strcat(buf + len, ".");
                }
                complex34 += 1;
            }
        },

        dtShortInteger => {
            var sign: i16 = undefined;
            var shortInt: u64 = undefined;
            frontier_register_value_conversions.convertShortIntegerRegisterToUInt64(regist, &sign, &shortInt);
            const base: u64 = getRegisterShortIntegerBase(regist);

            var n: i32 = ERROR_MESSAGE_LENGTH - 100;
            if (forPrinter != 0) {
                abi.fmtCStr(errorMessage + @as(usize, @intCast(n)), "#{d}", .{@as(c_int, @intCast(base))});
            } else {
                abi.fmtCStr(errorMessage + @as(usize, @intCast(n)), "#{d} (word size = {d})", .{ @as(c_int, @intCast(base)), @as(c_uint, shortIntegerWordSize) });
            }
            n -= 1;

            if (shortInt == 0) {
                errorMessage[@intCast(n)] = '0';
                n -= 1;
            } else {
                while (shortInt != 0) {
                    errorMessage[@intCast(n)] = baseDigits[@intCast(shortInt % base)];
                    n -= 1;
                    shortInt /= base;
                }
                if (sign != 0) {
                    errorMessage[@intCast(n)] = '-';
                    n -= 1;
                }
            }
            n += 1;

            _ = strcpy(buf, errorMessage + @as(usize, @intCast(n)));
        },

        dtReal34 => {
            var reduced: real34_t = undefined;
            real34Reduce(regReal34(regist), &reduced);
            real34ToString(&reduced, buf);
            if (strchr(buf, '.') == null and strchr(buf, 'E') == null) {
                _ = strcat(buf, ".");
            }
            angularUnitToString(@intCast(getRegisterAngularMode(regist)), buf + strlen(buf));
        },

        dtComplex34 => {
            var reduced: real34_t = undefined;
            var tmpStr: [100]u8 = undefined;
            const tmp: [*c]u8 = &tmpStr;

            // Real part
            real34Reduce(regReal34(regist), &reduced);
            real34ToString(&reduced, tmp);
            if (strchr(tmp, '.') == null and strchr(tmp, 'E') == null) {
                _ = strcat(tmp, ".");
            }
            var len = strlen(tmp);

            // Imaginary part
            real34Reduce(regImag34(regist), &reduced);
            if (real34IsNegative(&reduced)) {
                abi.fmtCStr(buf, "{s} - {s}x", .{ @as([*:0]const u8, tmp), @as([*:0]const u8, complexUnit()) });
                len += 5;
                real34SetPositiveSign(&reduced);
                real34ToString(&reduced, buf + len);
            } else {
                abi.fmtCStr(buf, "{s} + {s}x", .{ @as([*:0]const u8, tmp), @as([*:0]const u8, complexUnit()) });
                len += 5;
                real34ToString(&reduced, buf + len);
            }
            if (strchr(buf + len, '.') == null and strchr(buf + len, 'E') == null) {
                _ = strcat(buf + len, ".");
            }
        },

        dtConfig => {
            if (forPrinter != 0) {
                _ = frontier_char_string.xcopy(buf, "Config. data", 13);
            } else {
                _ = frontier_char_string.xcopy(buf, "Configuration data", 19);
            }
        },

        else => |dataType| if (option_unit_algebra and dataType == abi.units.dtUnitReal34) {
            var reduced: real34_t = undefined;
            real34Reduce(regReal34(regist), &reduced);
            real34ToString(&reduced, buf);
            if (strchr(buf, '.') == null and strchr(buf, 'E') == null) {
                _ = strcat(buf, ".");
            }
            _ = strcat(buf, "_");
            unitToAsciiString(abi.registerUnitBlob(regist), buf + strlen(buf)); // the plain-letter form travels best on a clipboard
        } else {
            abi.fmtCStr(buf, "In function copyRegisterXToClipboard, the data type {d} is unknown! Please try to reproduce and submit a bug.", .{dataType});
        },
    }

    if (forPrinter != 0) {
        _ = strcpy(clipboardString, buf);
    } else {
        frontier_char_string.stringToUtf8(buf, clipboardString);
    }
}

// ===========================================================================
// Host-only clipboard helpers (PC_BUILD). Dead on firmware. The text goes to the
// PC clipboard through the GUI HAL, which owns GTK.
// ===========================================================================
const guiSetClipboardText = if (!dmcp_build) @extern(*const fn (text: [*c]const u8) callconv(.c) void, .{ .name = "guiSetClipboardText" }) else {};

pub export fn copyRegisterXToClipboard() callconv(.c) void {
    if (comptime dmcp_build) return;
    const clipboardString: [*c]u8 = malloc(clipboardBytes(REGISTER_X)) orelse return;
    defer free(clipboardString);
    copyRegisterToClipboardString(REGISTER_X, clipboardString, 0);
    guiSetClipboardText(clipboardString);
}

// CLIPSTR for the register names and the statistical sums, and each stack
// register's own share.
fn stackClipboardBytes() usize {
    var bytes: usize = CLIPSTR;
    var r: calcRegister_t = LAST_SPARE_REGISTER;
    while (r >= REGISTER_X) : (r -= 1) {
        bytes += clipboardBytes(r);
    }
    return bytes;
}

fn copyStackRegistersToClipboardString(clipboardString: [*c]u8, lastRegist: calcRegister_t) void {
    var ptr: [*c]u8 = clipboardString;
    var sep: [*:0]const u8 = "";
    var r: calcRegister_t = lastRegist;
    while (r >= REGISTER_X) : (r -= 1) {
        ptr += abi.fmtCStrN(ptr, "{s}{c} = ", .{ sep, @as(u8, @intCast(letteredRegisterName(r))) });
        copyRegisterToClipboardString(r, ptr, 0);
        ptr = strchr(ptr, 0);
        sep = CLIPBOARD_LINEBREAK;
    }
}

pub export fn copyStackRegistersToClipboard() callconv(.c) void {
    if (comptime dmcp_build) return;
    const clipboardString: [*c]u8 = malloc(stackClipboardBytes()) orelse return;
    defer free(clipboardString);
    copyStackRegistersToClipboardString(clipboardString, LAST_SPARE_REGISTER);
    guiSetClipboardText(clipboardString);
}

// StatSumNames[NUMBER_OF_STATISTICAL_SUMS]: fixed-width 14-glyph-column labels,
// one per SUM_* index, so SRnn is labelled with the name of the sum it prints.
// The 28 rows and their order match summationRegisterName in the print owner.
const StatSumNames = [_][]const u8{
    "n             ",
    STD_SIGMA ++ "(x)          ",
    STD_SIGMA ++ "(y)          ",
    STD_SIGMA ++ "(x" ++ STD_SUP_2 ++ ")         ",
    STD_SIGMA ++ "(x" ++ STD_SUP_2 ++ "y)        ",
    STD_SIGMA ++ "(y" ++ STD_SUP_2 ++ ")         ",
    STD_SIGMA ++ "(xy)         ",
    STD_SIGMA ++ "(ln(x)" ++ STD_CROSS ++ "ln(y))",
    STD_SIGMA ++ "(ln(x))      ",
    STD_SIGMA ++ "(ln" ++ STD_SUP_2 ++ "(x))     ",
    STD_SIGMA ++ "(y ln(x))    ",
    STD_SIGMA ++ "(ln(y))      ",
    STD_SIGMA ++ "(ln" ++ STD_SUP_2 ++ "(y))     ",
    STD_SIGMA ++ "(x ln(y))    ",
    STD_SIGMA ++ "(x" ++ STD_SUP_2 ++ "ln(y))    ",
    STD_SIGMA ++ "(ln(y)/x)    ",
    STD_SIGMA ++ "(x" ++ STD_SUP_2 ++ "/y)       ",
    STD_SIGMA ++ "(1/x)        ",
    STD_SIGMA ++ "(1/x" ++ STD_SUP_2 ++ ")       ",
    STD_SIGMA ++ "(x/y)        ",
    STD_SIGMA ++ "(1/y)        ",
    STD_SIGMA ++ "(1/y" ++ STD_SUP_2 ++ ")       ",
    STD_SIGMA ++ "(x" ++ STD_SUP_3 ++ ")         ",
    STD_SIGMA ++ "(x" ++ STD_SUP_4 ++ ")         ",
    "x min         ",
    "x max         ",
    "y min         ",
    "y max         ",
};

comptime {
    std.debug.assert(StatSumNames.len == NUMBER_OF_STATISTICAL_SUMS);
}

pub export fn copyAllRegistersToClipboard() callconv(.c) void {
    if (comptime dmcp_build) return;
    var bytes: usize = stackClipboardBytes();
    var r: i32 = 99;
    while (r >= 0) : (r -= 1) {
        bytes += clipboardBytes(@intCast(r));
    }
    r = @as(i32, currentNumberOfLocalRegisters()) - 1;
    while (r >= 0) : (r -= 1) {
        bytes += clipboardBytes(@intCast(FIRST_LOCAL_REGISTER + r));
    }
    const clipboardString: [*c]u8 = malloc(bytes) orelse return;
    defer free(clipboardString);
    var ptr: [*c]u8 = clipboardString;

    copyStackRegistersToClipboardString(ptr, LAST_SPARE_REGISTER);

    var regist: i32 = 99;
    while (regist >= 0) : (regist -= 1) {
        ptr += strlen(ptr);
        abi.fmtCStr(ptr, CLIPBOARD_LINEBREAK ++ "R{d:0>2} = ", .{@as(u32, @intCast(regist))});
        ptr += strlen(ptr);
        copyRegisterToClipboardString(@intCast(regist), ptr, 0);
    }

    const numLocal: i32 = currentNumberOfLocalRegisters();
    regist = numLocal - 1;
    while (regist >= 0) : (regist -= 1) {
        ptr += strlen(ptr);
        abi.fmtCStr(ptr, CLIPBOARD_LINEBREAK ++ "R.{d:0>2} = ", .{@as(u32, @intCast(regist))});
        ptr += strlen(ptr);
        copyRegisterToClipboardString(@intCast(FIRST_LOCAL_REGISTER + regist), ptr, 0);
    }

    if (statisticalSumsPointer != null) {
        const ssp: [*]real_t = statisticalSumsPointer;
        var sumName: [40]u8 = undefined;
        var sum: i32 = 0;
        while (sum < NUMBER_OF_STATISTICAL_SUMS) : (sum += 1) {
            ptr += strlen(ptr);
            _ = strcpy(&sumName, StatSumNames[@intCast(sum)].ptr);

            abi.fmtCStr(ptr, CLIPBOARD_LINEBREAK ++ "SR{d:0>2} = ", .{@as(u32, @intCast(sum))});
            ptr += strlen(ptr);
            frontier_char_string.stringToUtf8(&sumName, ptr);
            ptr += strlen(ptr);
            _ = strcpy(ptr, " = ");
            ptr += strlen(ptr);
            realToString(&ssp[@intCast(sum)], tmpString);
            if (strchr(tmpString, '.') == null and strchr(tmpString, 'E') == null) {
                _ = strcat(tmpString, ".");
            }
            _ = strcpy(ptr, tmpString);
        }
    }

    guiSetClipboardText(clipboardString);
}

// currentNumberOfLocalRegisters: currentSubroutineLevelData->numberOfLocalRegisters.
const subroutineLevelHeader_t = abi.SubroutineLevelHeader;
extern var currentSubroutineLevelData: [*c]subroutineLevelHeader_t;
fn currentNumberOfLocalRegisters() u8 {
    return currentSubroutineLevelData[0].numberOfLocalRegisters;
}
