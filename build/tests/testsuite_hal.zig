// SPDX-License-Identifier: GPL-3.0-only
//
// Zig replacement for the testSuite HAL (src/testSuite/hal/*): the small
// platform-abstraction shims the headless test runner links instead of the real
// GTK/firmware hardware layers. Ported verbatim from gui.c / audio.c / lcd.c /
// io.c / print_ir.c. Linked as an object ONLY into the testSuite executables
// (the main testSuite + the math-oracle mini-suites) where those .c files used
// to be compiled; the product sim and DM42/DMCP5 firmware keep their own real
// HAL under src/c47-gtk/hal and src/c47-dmcp*/hal, so this object is
// testSuite-only and cannot clash with them. keys.c is ported here too: the
// shared code reaches the DMCP key buffer, sleep and timer functions on every
// build, and the testSuite has no keyboard to feed them.

const std = @import("std");

const NOVAL_U16: u16 = @bitCast(@as(i16, -126)); // NOVAL = -126 returned as uint16_t

// ---------------------------------------------------------------------------
// gui.c — calc-mode GUI transitions are inert in the headless testSuite.
// ---------------------------------------------------------------------------
pub export fn calcModeNormalGui() callconv(.c) void {}
pub export fn calcModeAimGui() callconv(.c) void {}
pub export fn calcModeTamGui() callconv(.c) void {}
pub export fn guiSetClipboardText(text: [*c]const u8) callconv(.c) void {
    _ = text;
}

// ---------------------------------------------------------------------------
// audio.c — no audio hardware in the testSuite.
// ---------------------------------------------------------------------------
pub export fn audioTone(frequency: u32) callconv(.c) void {
    _ = frequency;
}
pub export fn fnSetVolume(volume: u16) callconv(.c) void {
    _ = volume;
}
pub export fn getBeepVolume() callconv(.c) u16 {
    return NOVAL_U16;
}
pub export fn fnGetVolume(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}
pub export fn fnVolumeUp(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}
pub export fn fnVolumeDown(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}
pub export fn fnBuzz(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}
pub export fn _Buzz(frequency: u32, ms_delay: u32) callconv(.c) void {
    _ = .{ frequency, ms_delay };
}
pub export fn fnPlay(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}

// ---------------------------------------------------------------------------
// lcd.c — a real 1bpp frame buffer so plot/display output can be snapshotted
// and hashed (ported from src/testSuite/hal/lcd.c, the c47-gtk software
// blitter). lcd_buffer keeps the same 52-byte row stride (a two-byte prefix
// plus 50 data bytes) as the simulator, so screen.c/fnScreenDump address it
// identically. Defined (as null) in shell/c47.zig; allocated lazily here.
// The bits carry the DMCP polarity: a set bit is a white pixel, a clear bit a
// black one, so BLT_OR draws black by clearing bits and BLT_ANDN draws white
// by setting them; lcd_fill_rect's val is a flag, 0 (LCD_SET_VALUE) filling
// white through BLT_ANDN and anything else filling black through BLT_OR.
// ---------------------------------------------------------------------------
const SCREEN_WIDTH: u32 = 400;
const SCREEN_HEIGHT: u32 = 240;
const LCD_LINE_SIZE: u32 = 50;
const BLT_OR: c_int = 0;
const BLT_ANDN: c_int = 1;
const BLT_XOR: c_int = 2;
const BLT_NONE: c_int = 0;
const BLT_SET: c_int = 1;
extern var lcd_buffer: [*c]u8;
extern fn calloc(nmemb: usize, size: usize) [*c]u8;
extern fn abort() noreturn;

fn ensureLcdBuffer() void {
    if (lcd_buffer == null) {
        lcd_buffer = calloc(SCREEN_HEIGHT * (SCREEN_WIDTH / 8 + 2) + 16, 1) + 2;
    }
}

pub export fn bitblt24(x_in: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) callconv(.c) void {
    ensureLcdBuffer();
    if (dx < 1 or dx > 24) return;
    if (x_in >= SCREEN_WIDTH or x_in + dx > SCREEN_WIDTH) return;
    const x = SCREEN_WIDTH - dx - x_in;
    const byte_i = x >> 3;
    const bit_off: u5 = @intCast(x & 7);
    const lowmask = (@as(u32, 1) << @as(u5, @intCast(dx))) -% 1;
    const bytes_needed = (@as(u32, bit_off) + dx + 7) / 8;
    const srcbits: u32 = (val & lowmask) << bit_off;
    // BLT_SET: the dx columns are written white before BLT_OR and black before BLT_ANDN
    const fillbits: u32 = if (fill == BLT_SET) lowmask << bit_off else 0;
    const srcbytes = [4]u8{ @truncate(srcbits), @truncate(srcbits >> 8), @truncate(srcbits >> 16), @truncate(srcbits >> 24) };
    const fillbytes = [4]u8{ @truncate(fillbits), @truncate(fillbits >> 8), @truncate(fillbits >> 16), @truncate(fillbits >> 24) };
    const base = y * (LCD_LINE_SIZE + 2) + byte_i + 2;
    var i: u32 = 0;
    switch (blt_op) {
        BLT_OR => while (i < bytes_needed) : (i += 1) {
            lcd_buffer[base + i] = (lcd_buffer[base + i] | fillbytes[i]) & ~srcbytes[i];
        },
        BLT_XOR => while (i < bytes_needed) : (i += 1) {
            lcd_buffer[base + i] ^= srcbytes[i];
        },
        BLT_ANDN => while (i < bytes_needed) : (i += 1) {
            lcd_buffer[base + i] = (lcd_buffer[base + i] & ~fillbytes[i]) | srcbytes[i];
        },
        else => return,
    }
    lcd_buffer[y * (LCD_LINE_SIZE + 2)] = 1; // mark line dirty
}

pub export fn lcd_fill_rect(x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void {
    // C computes endX/endY with unsigned wraparound and rejects anything past
    // the screen; mirror the wrap so an off-screen rect is dropped, not panicked.
    const endX = x +% dx;
    const endY = y +% dy;
    if (endX > SCREEN_WIDTH or endY > SCREEN_HEIGHT) return;
    // val is a flag: 0 fills white through BLT_ANDN, anything else fills black
    // through BLT_OR.
    const blt_op: c_int = if (val != 0) BLT_OR else BLT_ANDN;
    var col = x;
    while (col < endX) : (col += 24) {
        const cols = if (24 < endX - col) @as(u32, 24) else endX - col;
        var line = y;
        while (line < endY) : (line += 1) {
            bitblt24(col, cols, line, 0xFFFFFF, blt_op, BLT_NONE);
        }
    }
}

pub export fn lcd_buffer_pixel_on(x: u32, y: u32) callconv(.c) u8 {
    ensureLcdBuffer();
    if (x >= SCREEN_WIDTH or y >= SCREEN_HEIGHT) return 0;
    const bitIndex = SCREEN_WIDTH - 1 - x;
    const byte_i = bitIndex >> 3;
    const bit_j: u3 = @intCast(bitIndex & 7);
    return ((lcd_buffer[52 * y + 2 + byte_i] >> bit_j) & 1) ^ 1; // a clear bit is a black pixel
}

// The same refusal as the c47-gtk twin, so an out of range row cannot differ
// between the two builds. Marks the line dirty, as DMCP does.
pub export fn lcd_line_addr(row: c_int) callconv(.c) [*c]u8 {
    ensureLcdBuffer();
    if (row < 0 or row >= SCREEN_HEIGHT) {
        _ = printf("row = %d, it should be >= 0 and < %d!\n", row, @as(c_int, SCREEN_HEIGHT));
        abort();
    }
    const r: u32 = @intCast(row);
    lcd_buffer[52 * r] = 1;
    return lcd_buffer + 52 * r + 2;
}
// The test HAL touches no filesystem, so every directory is treated as already
// present. softmenus.c's menu dump is the caller that makes hal/io.h:93's
// create_dir a symbol this lane has to publish.
pub export fn create_dir(dir: [*c]u8) callconv(.c) c_int {
    _ = dir;
    return 0;
}

pub export fn lcd_refresh_lines(ln: u8, cnt: u8) callconv(.c) void {
    _ = .{ ln, cnt };
}
pub export fn LCD_write_line(line_buf: [*c]u8) callconv(.c) void {
    _ = line_buf;
}
pub export fn lcd_refresh() callconv(.c) void {}
pub export fn create_screenshot(report_error: c_int) callconv(.c) c_int {
    _ = report_error;
    return 0;
}
pub export fn lcd_refresh_dma() callconv(.c) void {}
pub export fn lcd_refresh_wait() callconv(.c) void {}
pub export fn lcd_forced_refresh() callconv(.c) void {}
pub export fn LCD_power_on() callconv(.c) void {}
pub export fn LCD_power_off(clear: c_int) callconv(.c) void {
    _ = clear;
}
pub export fn draw_power_off_image(allow_errors: c_int) callconv(.c) void {
    _ = allow_errors;
}
pub export fn lcd_set_buf_cleared(val: c_int) callconv(.c) void {
    _ = val;
}
pub export fn lcd_get_buf_cleared() callconv(.c) c_int {
    return 0;
}

// ---------------------------------------------------------------------------
// keys.c -- the headless testSuite has no keyboard: the key buffer stays empty,
// and a sleep, a delay and a wait for a key release return at once.
// ---------------------------------------------------------------------------
extern fn g_get_monotonic_time() i64;

pub export var calc_state: u32 = 0;

pub export fn key_empty() callconv(.c) c_int {
    return 1;
}
pub export fn key_push(k1: c_int) callconv(.c) c_int {
    _ = k1;
    return 0;
}
pub export fn key_tail() callconv(.c) c_int {
    return -1;
}
pub export fn key_pop() callconv(.c) c_int {
    return -1;
}
pub export fn key_pop_all() callconv(.c) void {}
pub export fn wait_for_key_release(tout: c_int) callconv(.c) void {
    _ = tout;
}
pub export fn sys_sleep() callconv(.c) void {}
pub export fn sys_delay(ms_delay: u32) callconv(.c) void {
    _ = ms_delay;
}
pub export fn sys_current_ms() callconv(.c) u32 {
    // The conversion to uint32_t keeps the low 32 bits of the millisecond count.
    return @truncate(@as(u64, @bitCast(@divTrunc(g_get_monotonic_time(), 1000))));
}
pub export fn sys_timer_start(timer_ix: c_int, ms_value: u32) callconv(.c) void {
    _ = .{ timer_ix, ms_value };
}
pub export fn sys_timer_disable(timer_ix: c_int) callconv(.c) void {
    _ = timer_ix;
}
pub export fn reset_auto_off() callconv(.c) void {}
pub export fn get_vbat() callconv(.c) c_int {
    return 3100;
}
pub export fn rtc_wakeup_delay() callconv(.c) void {}
pub export fn keyPopForMainLoop() callconv(.c) c_int {
    return -1;
}
pub export fn keyIsHostEvent(key: c_int) callconv(.c) bool {
    _ = key;
    return false;
}
pub export fn keyDispatchHostEvent(key: c_int) callconv(.c) void {
    _ = key;
}
pub export fn keyPushKey(data: [*c]const u8, press: bool, button: u8) callconv(.c) void {
    _ = .{ data, press, button };
}
pub export fn keyPushClick(data: [*c]const u8, button: u8) callconv(.c) void {
    _ = .{ data, button };
}
pub export fn keyPushPcEvent(event: ?*const anyopaque, press: bool) callconv(.c) void {
    _ = .{ event, press };
}
pub export fn keyDispatchNow() callconv(.c) void {}

// ---------------------------------------------------------------------------
// print_ir.c — no infrared printer in the testSuite; the bytes the printer
// route sends are kept for the corpus's PRX= check.
// ---------------------------------------------------------------------------
pub export fn getLineDelay() callconv(.c) u32 {
    return 0;
}
pub export fn setLineDelay(delay: u16) callconv(.c) void {
    _ = delay;
}

// The bytes the printer route sent since the corpus last cleared them, for the PRX= check.
pub export var printedBytes: [4096]u8 = @splat(0);
pub export var printedLength: i32 = 0;

// The test suite has no print-out window to show for the selected model.
pub export fn printerModelSelected(model: u16) callconv(.c) void {
    _ = model;
}

pub export fn sendByteIR(byte: u8) callconv(.c) void {
    if (printedLength < printedBytes.len - 1) {
        printedBytes[@intCast(printedLength)] = byte;
        printedLength += 1;
        printedBytes[@intCast(printedLength)] = 0;
    }
}

// ---------------------------------------------------------------------------
// io.c — real file I/O against the host filesystem (libc stdio).
// ---------------------------------------------------------------------------
const FILE = anyopaque;
extern fn fopen(filename: [*:0]const u8, mode: [*:0]const u8) ?*FILE;
extern fn fwrite(ptr: ?*const anyopaque, size: usize, n: usize, stream: ?*FILE) usize;
extern fn fread(ptr: ?*anyopaque, size: usize, n: usize, stream: ?*FILE) usize;
extern fn fseek(stream: ?*FILE, offset: c_long, whence: c_int) c_int;
extern fn fclose(stream: ?*FILE) c_int;
extern fn feof(stream: ?*FILE) c_int;
extern fn remove(path: [*:0]const u8) c_int;
extern fn printf(fmt: [*:0]const u8, ...) c_int;

const ioPathManualSave: c_int = 0;
const ioPathAutoSave: c_int = 1;
const ioPathPgmFile: c_int = 2;
const ioPathTestPgms: c_int = 3;
const ioPathBackup: c_int = 4;
const ioPathRegDump: c_int = 5;
// State-file paths (SAVEST / LOADST), used by the serialize-state coverage suite
// to round-trip the whole calculator state. io.h: SaveStateFile=6, LoadStateFile=7.
const ioPathSaveStateFile: c_int = 6;
const ioPathLoadStateFile: c_int = 7;
// Program write/export paths (WRITEP / EXPORTP / write-all), added upstream with
// the save/restore coverage suites. io.h: SaveProgram=8, ExportRTFProgram=10,
// SaveAllPrograms=12, ExportRTFAllPrograms=13.
const ioPathSaveProgram: c_int = 8;
const ioPathExportRTFProgram: c_int = 10;
const ioPathLoadProgram: c_int = 11;
const ioPathSaveAllPrograms: c_int = 12;
const ioPathExportRTFAllPrograms: c_int = 13;
const ioPathRegImport: c_int = 14;
const ioPathRegExport: c_int = 15;

// Settable load-file path for the headless .p47 runner (pgm_run_harness.c).
// Null in every other harness, so ioPathLoadProgram keeps returning null there.
pub export var z47_pgm_run_file: ?[*:0]const u8 = null;
const ioModeRead: c_int = 0;
const ioModeWrite: c_int = 1;
const ioModeUpdate: c_int = 2;
const FILE_OK: c_int = 1;
const FILE_ERROR: c_int = 0;
const SEEK_SET: c_int = 0;

var _ioFileHandle: ?*FILE = null;

// _ioFileNameOverride: the graph coverage suite's covBmpName() sprintf's the next
// SNAP capture's bitmap path here; the screen SNAP writer consumes and clears it.
// Storage-only in the headless HAL, matching io.c's definition (the SNAP path in
// screen reads it). io.c defines it C47_PATH_MAX wide, which screen.c and the
// backup tests fill to.
pub export var _ioFileNameOverride: [@import("abi").C47_PATH_MAX]u8 = @splat(0);

// The suite runs in the imported tree, so every writable path gets a Test name to
// keep it clear of the simulator's live files (backup.cfg, c47.sav, ...); the
// corpus writes some of these files by hand and loads them. The testSuite is the
// C47 model (-DCALCMODEL=USER_C47), so the backup file is "backupTest.cfg".
// Returns null for an unknown path (C returned `false`/NULL).
fn ioFileNameFromFilePath(path: c_int) ?[*:0]const u8 {
    return switch (path) {
        ioPathManualSave => "c47Test.sav",
        ioPathAutoSave => "c47autoTest.sav",
        ioPathPgmFile => "c47Test.dat",
        ioPathTestPgms => "res/testPgms/testPgms.bin", // read-only fixture
        ioPathBackup => "backupTest.cfg",
        ioPathRegDump => "c47regdumpTest.txt",
        ioPathSaveStateFile, ioPathLoadStateFile => "c47stateTest.bin",
        ioPathSaveProgram => "c47programTest.bin",
        ioPathExportRTFProgram => "c47programTest.rtf",
        // The headless .p47 runner sets z47_pgm_run_file.
        ioPathLoadProgram => z47_pgm_run_file orelse "c47programTest.bin",
        ioPathSaveAllPrograms => "c47programsTest.bin",
        ioPathExportRTFAllPrograms => "c47programsTest.rtf",
        ioPathRegImport, ioPathRegExport => "c47regsTest.txt",
        else => null,
    };
}

// Exported under the real HAL's name (no public header declares it; testSuite.c
// forward-declares it itself) so covShadowBackupLine can read the path ioFileOpen
// would use for a given ioFilePath_t, same mapping as the private helper above.
pub export fn _ioFileNameFromFilePath(path: c_int) callconv(.c) ?[*:0]const u8 {
    return ioFileNameFromFilePath(path);
}

pub export fn ioFileOpen(path: c_int, mode: c_int) callconv(.c) c_int {
    const filename = ioFileNameFromFilePath(path) orelse return FILE_ERROR;
    const filemode: [*:0]const u8 = switch (mode) {
        ioModeRead => "rb",
        ioModeWrite => "wb",
        ioModeUpdate => "r+b",
        else => return FILE_ERROR,
    };
    _ioFileHandle = fopen(filename, filemode);
    return if (_ioFileHandle != null) FILE_OK else FILE_ERROR;
}

pub export fn ioFileWrite(buffer: ?*const anyopaque, size: u32) callconv(.c) void {
    _ = fwrite(buffer, 1, size, _ioFileHandle);
}

pub export fn ioFileRead(buffer: ?*anyopaque, size: u32) callconv(.c) u32 {
    return @intCast(fread(buffer, 1, size, _ioFileHandle));
}

pub export fn ioFileSeek(position: u32) callconv(.c) void {
    _ = fseek(_ioFileHandle, @intCast(position), SEEK_SET);
}

pub export fn ioFileClose() callconv(.c) void {
    _ = fclose(_ioFileHandle);
    _ioFileHandle = null;
}

pub export fn ioEof() callconv(.c) c_int {
    return feof(_ioFileHandle);
}

pub export fn show_warning(str: [*:0]const u8) callconv(.c) void {
    _ = printf("Warning: %s\n", str);
}

pub export fn fnDiskInfo(unusedButMandatoryParameter: u16) callconv(.c) void {
    _ = unusedButMandatoryParameter;
}
