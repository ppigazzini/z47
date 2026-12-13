// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/c47Extensions/usbcon.c: the simulator version of the
// serial console calls usb_serial_ioctl, usb_serial_read_line and
// usb_serial_write. They work over the pseudo-terminal and the TCP port of the
// host tport owner, and the screen rows come from the simulator screen. The byte
// stream is the same as on the DMCP5 3.58 serial console:
//   a byte 0x10 + n switches the stream to channel n (0 to 10), and a line ends in '\n';
//   channel 0 takes the commands V, L, KP, KR and K from the PC, and sends the V answer, the screen rows and the key reports;
//   channel 1 sends the printf output; channels 2 and 3 are for C47 programs, in both directions; channels 4 to 10 are output only.
// Screen rows: while SERIO_SEND_LCD is on, the changed rows are sent on channel 0
// (US_LCD_CHANNEL) as "L <yy> " followed by the 400 pixels, 7 bits per byte,
// least significant bit first, top bit set. yy is two lower case hexadecimal
// digits, ef (239) for the top screen row, and a space follows, as the DMCP5 3.58
// firmware sends. Pixel x is in byte 49 - x/8, bit 7 - x%8, and a dark pixel is a
// 0 bit. usbconPoll compares the rows every LCD_SCAN_MS and sends a row when it
// differs from the row last sent for that line. While no PC has the port open, a
// row is counted as sent. L from the PC marks every row unsent, and every row
// that is not blank is sent.
// Keys from the PC: KP presses a key and keeps it down, KR releases it, and K
// presses it and releases it at the next poll. KPhhhh uses only the first key. B
// is ignored.
// Key reports: while SERIO_SEND_KEYS is on, usbconPoll compares the keys returned
// by sys_last_scan with the last report, and sends each change on channel 0 as
// "K <k1> <k2> <tttttt>": the keys that are down, ff for an empty slot, and the
// hundredths of a second within the hour of the RTC, all in hexadecimal. A change
// that starts and ends between two polls is not reported, and there is no poll
// while the calculator is busy computing.
// printf: while SERIO_SEND_PRINTF is on, serialConsolePrintf of the
// serial_console owner sends printf on channel 1.
// usb_serial_write waits up to 300 ms for room in the send FIFO.
// The input FIFOs and the row hashes are allocated on the heap while the port is
// on, because the port must survive a RESET of the C47 memory pool.
// usbconPoll runs in the GTK thread and the other calls run in the calculator
// thread, so each call locks usbconMutex for its whole run.
//
// Only the simulator has these calls (SERIAL_CONSOLE_AVAILABLE and PC_BUILD); the
// DMCP5 firmware has its own, and other builds have no serial console.

const std = @import("std");
const build_options = @import("frontier_build_options");
const rom = @import("dmcp_rom");

const available: bool = build_options.serial_console and !build_options.dmcp_build;

const LCD_X: u32 = 400; // SCREEN_WIDTH
const LCD_Y: usize = 240; // SCREEN_HEIGHT
const SERCON_PORT_NAME = "Simulator";

// The serial console names and values, as in dmcp.h of DMCP5 3.58
const US_CHAN0_CHAR: u8 = 0x10;
const US_LINEEND_CHAR: u8 = '\n';
const US_OVERFLOW_CHAR: u8 = 0x0f;
const USIN_CHAN_SIZE: usize = 256;
const USIN_MAX_READLINES: usize = 16;
const SER_IOCTL_READ: c_int = std.math.minInt(c_int);
const SER_IOCTL_INVALID: c_int = std.math.minInt(c_int);
const SERIO_IS_ENABLED: c_int = 0x01;
const SERIO_IS_ACTIVE: c_int = 0x02;
const SERIO_IS_CONNECTED: c_int = 0x03;
const SERIO_LINE_READY: c_int = 0x08;
const SERIO_LINE_LENGTH: c_int = 0x09;
const SERIO_SEND_PRINTF: c_int = 0x10;
const SERIO_SEND_LCD: c_int = 0x11;
const SERIO_SEND_KEYS: c_int = 0x12;
const SERIO_SEND_IR: c_int = 0x13;
const US_LCD_CHANNEL: u8 = 0;

const NUMBER_OF_INPUT_CHANNELS: usize = 4; // Channels 0 to 3; channels 2 and 3 are for C47 programs
const NUMBER_OF_OUTPUT_CHANNELS: usize = 11; // Channels 0 to 10
const WRITE_WAIT_MS: u32 = 300;
const KEY_RELEASE: c_int = 0;
const ROW_BYTES: usize = LCD_X / 8; // 50 bytes per row before packing
const PACKED_ROW_BYTES: usize = 58; // 400 bits, 7 bits per byte
const LCD_SCAN_MS: u32 = 50;

// USER_* model ids for the isR47FAM macro.
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
extern var calcModel: u8;
fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}

// The simulator's port (tport.h), screen and keys.
extern fn tport_start() c_int;
extern fn tport_stop() void;
extern fn tport_mounted() c_int;
extern fn tport_connected() c_int;
extern fn tport_task() void;
extern fn tport_rx(p: [*]u8, max: c_int) c_int;
extern fn tport_tx_room() c_int;
extern fn tport_tx(p: [*]const u8, n: c_int) c_int;
extern fn lcd_buffer_pixel_on(x: u32, y: u32) u8;
extern fn key_push(k1: c_int) c_int;
extern fn sys_last_scan(k1: *c_int, k2: *c_int) void;
extern fn calloc(count: usize, size: usize) ?*ConsoleState;
extern fn free(p: ?*ConsoleState) void;

// GLib's GRecMutex: a pointer and two words, zero before first use.
const GRecMutex = extern struct { p: ?*anyopaque = null, i: [2]c_uint = .{ 0, 0 } };
const GDateTime = opaque {};
extern fn g_rec_mutex_lock(mutex: *GRecMutex) void;
extern fn g_rec_mutex_unlock(mutex: *GRecMutex) void;
extern fn g_date_time_new_now_local() *GDateTime;
extern fn g_date_time_get_minute(datetime: *GDateTime) c_int;
extern fn g_date_time_get_second(datetime: *GDateTime) c_int;
extern fn g_date_time_get_microsecond(datetime: *GDateTime) c_int;
extern fn g_date_time_unref(datetime: *GDateTime) void;

const InputFifo = extern struct {
    data: [USIN_CHAN_SIZE]u8,
    length: u16, // Bytes in data: the complete lines and the partial line
    partialLength: u16, // Bytes of the partial line
    lines: u8, // Complete lines in data
    dropping: u8, // Set while bytes are dropped until the next '\n'
    lineLength: [USIN_MAX_READLINES]u16, // Length of each complete line, its final '\n' or 0x0f included
    lineOverflow: [USIN_MAX_READLINES]u8, // Set when the line was cut by an overflow
};

const ConsoleState = extern struct {
    fifo: [NUMBER_OF_INPUT_CHANNELS]InputFifo,
    rowHash: [LCD_Y]u32, // FNV-1a hash of the 50 bytes of the row last sent, per wire row
    rowSent: [(LCD_Y + 7) / 8]u8, // One bit per wire row: set when the row was sent, or counted as sent
};

var console: ?*ConsoleState = null; // Allocated while the port is on, null otherwise
var portEnabled: c_int = 0;
var sendPrintf: c_int = 0;
var sendLcd: c_int = 0;
var sendKeys: c_int = 0;
var inputChannel: u8 = 0;
var scanRow: i32 = -1; // Next screen row to compare, -1 between two scans
var lastScanStart: u32 = 0;
var releasePending: bool = false; // Set after K: the release goes to the key buffer at the next poll, so the key report of this poll shows the press
var usbconMutex: GRecMutex = .{}; // Locked by usb_serial_write, usb_serial_read_line, usb_serial_ioctl and usbconPoll
var reportedKey1: c_int = -1; // Keys of the last key report, -1 before the first report
var reportedKey2: c_int = -1;

const hexDigit = "0123456789abcdef";

// Wire row 0 is the bottom screen row.
fn wireRow(wire: usize, row: *[ROW_BYTES]u8) void {
    @memset(row, 0xFF);
    var x: u32 = 0;
    while (x < LCD_X) : (x += 1) {
        if (lcd_buffer_pixel_on(x, @intCast(LCD_Y - 1 - wire)) != 0) {
            row[ROW_BYTES - 1 - (x >> 3)] &= ~(@as(u8, 0x80) >> @intCast(x & 7));
        }
    }
}

fn putOnChannel(channel: u8, data: []const u8, wait: bool) bool {
    const start = rom.sys_current_ms();
    const id: [1]u8 = .{US_CHAN0_CHAR + channel};

    while (tport_tx_room() < data.len + 1) {
        if (!wait or tport_connected() == 0 or rom.sys_current_ms() -% start > WRITE_WAIT_MS) {
            return false;
        }
        tport_task();
    }
    _ = tport_tx(&id, 1);
    _ = tport_tx(data.ptr, @intCast(data.len));
    return true;
}

fn serialWrite(chan_nr: u8, buf: [*]const u8, len: c_int) void {
    if (portEnabled == 0 or chan_nr >= NUMBER_OF_OUTPUT_CHANNELS or len <= 0 or tport_connected() == 0) {
        return;
    }
    _ = putOnChannel(chan_nr, buf[0..@intCast(@min(len, 255))], true); // At most 255 bytes are sent per call
}

fn inputByte(fifo: *InputFifo, byte: u8) void {
    if (fifo.dropping != 0) {
        if (byte == US_LINEEND_CHAR) {
            fifo.dropping = 0;
        }
        return;
    }
    if (fifo.partialLength == 0 and (fifo.lines >= USIN_MAX_READLINES or fifo.length >= USIN_CHAN_SIZE)) {
        if (byte != US_LINEEND_CHAR) {
            fifo.dropping = 1; // No room for another line, so the line is lost
        }
        return;
    }
    if (byte == US_LINEEND_CHAR or fifo.length >= USIN_CHAN_SIZE - 1) {
        const overflow: u8 = @intFromBool(byte != US_LINEEND_CHAR); // Only one byte left: the line ends in 0x0f
        fifo.data[fifo.length] = if (overflow != 0) US_OVERFLOW_CHAR else US_LINEEND_CHAR;
        fifo.length += 1;
        fifo.lineLength[fifo.lines] = fifo.partialLength + 1;
        fifo.lineOverflow[fifo.lines] = overflow;
        fifo.lines += 1;
        fifo.partialLength = 0;
        fifo.dropping = overflow;
        return;
    }
    fifo.data[fifo.length] = byte;
    fifo.length += 1;
    fifo.partialLength += 1;
}

fn serialReadLine(chan_nr: u8, buf: ?[*]u8, buflen: c_int, is_overflow: ?*u8) c_int {
    if (portEnabled == 0 or chan_nr >= NUMBER_OF_INPUT_CHANNELS) {
        return 0;
    }
    const fifo = &console.?.fifo[chan_nr];
    if (fifo.lines == 0) {
        return 0;
    }
    const n: usize = fifo.lineLength[0];
    if (buf) |b| {
        if (n > buflen) {
            return -1; // The line stays in the FIFO until a call with buf = null discards it
        }
        @memcpy(b[0..n], fifo.data[0..n]);
        b[n] = 0; // The caller's buffer has buflen + 1 bytes
        if (is_overflow) |o| {
            o.* = fifo.lineOverflow[0];
        }
    }
    std.mem.copyForwards(u8, fifo.data[0 .. fifo.length - n], fifo.data[n..fifo.length]);
    fifo.length -= @intCast(n);
    fifo.lines -= 1;
    std.mem.copyForwards(u16, fifo.lineLength[0..fifo.lines], fifo.lineLength[1 .. fifo.lines + 1]);
    std.mem.copyForwards(u8, fifo.lineOverflow[0..fifo.lines], fifo.lineOverflow[1 .. fifo.lines + 1]);
    return @intCast(n);
}

fn portOn() void {
    if (portEnabled != 0) {
        return;
    }
    const state = calloc(1, @sizeOf(ConsoleState)) orelse return;
    if (tport_start() != 0) {
        free(state);
        return;
    }
    console = state;
    portEnabled = 1;
    inputChannel = 0;
    scanRow = -1;
    reportedKey1 = -1;
    reportedKey2 = -1;
}

fn portOff() void {
    if (portEnabled == 0) {
        return;
    }
    tport_stop();
    free(console);
    console = null;
    portEnabled = 0;
    scanRow = -1;
}

fn serialIoctl(op: c_int, val: c_int) c_int {
    const isRead = val == SER_IOCTL_READ;
    const setting: *c_int = switch (op) {
        SERIO_IS_ENABLED => {
            if (!isRead) {
                if (val != 0) {
                    portOn();
                } else {
                    portOff();
                }
            }
            return portEnabled;
        },
        SERIO_IS_ACTIVE => return @intFromBool(portEnabled != 0 and tport_mounted() != 0),
        SERIO_IS_CONNECTED => return @intFromBool(portEnabled != 0 and tport_connected() != 0),
        SERIO_LINE_READY => return if (portEnabled != 0 and val >= 0 and val < NUMBER_OF_INPUT_CHANNELS) console.?.fifo[@intCast(val)].lines else 0,
        SERIO_LINE_LENGTH => return if (portEnabled != 0 and val >= 0 and val < NUMBER_OF_INPUT_CHANNELS and console.?.fifo[@intCast(val)].lines != 0) console.?.fifo[@intCast(val)].lineLength[0] else 0,
        SERIO_SEND_PRINTF => &sendPrintf,
        SERIO_SEND_LCD => &sendLcd,
        SERIO_SEND_KEYS => &sendKeys,
        SERIO_SEND_IR => return 0, // In the simulator the IR printer bytes reach the serial console through serialConsoleIrByte
        else => return SER_IOCTL_INVALID,
    };
    if (!isRead) {
        setting.* = @intFromBool(val != 0);
    }
    return setting.*;
}

fn rowChecksum(row: *const [ROW_BYTES]u8) u32 {
    var hash: u32 = 2166136261;

    for (row) |byte| {
        hash ^= byte;
        hash *%= 16777619;
    }
    return hash;
}

// Sends the changed rows, top screen row first, while the send FIFO has room.
fn sendLcdRows() void {
    const state = console.?;
    const connected = tport_connected() != 0;

    while (scanRow >= 0 and scanRow < LCD_Y) : (scanRow += 1) {
        const wire: usize = LCD_Y - 1 - @as(usize, @intCast(scanRow));
        var row: [ROW_BYTES]u8 = undefined;
        wireRow(wire, &row);
        const hash = rowChecksum(&row);
        const bit: u8 = @as(u8, 1) << @intCast(wire & 7);
        const wasSent = (state.rowSent[wire >> 3] & bit) != 0;
        if (wasSent and hash == state.rowHash[wire]) {
            continue;
        }
        const blank = std.mem.allEqual(u8, &row, 0xFF);
        if (connected and (wasSent or !blank)) { // After L, blank rows are not sent
            var line: [5 + PACKED_ROW_BYTES + 1]u8 = undefined;
            var accumulator: u32 = 0;
            var n: usize = 0;
            var bits: u5 = 0;
            line[0] = 'L';
            line[1] = ' ';
            line[2] = hexDigit[wire >> 4];
            line[3] = hexDigit[wire & 15];
            line[4] = ' ';
            n = 5;
            for (row) |byte| {
                accumulator |= @as(u32, byte) << bits;
                bits += 8;
                while (bits >= 7) : (bits -= 7) {
                    line[n] = @intCast(0x80 | (accumulator & 0x7F));
                    n += 1;
                    accumulator >>= 7;
                }
            }
            if (bits != 0) {
                line[n] = @intCast(0x80 | (accumulator & 0x7F));
                n += 1;
            }
            line[n] = US_LINEEND_CHAR;
            n += 1;
            if (!putOnChannel(US_LCD_CHANNEL, line[0..n], false)) {
                return; // The send FIFO is full: the scan continues at the next poll
            }
        }
        state.rowHash[wire] = hash;
        state.rowSent[wire >> 3] |= bit;
    }
    scanRow = -1;
}

// The hexadecimal number at the start of s, and in digits the number of its digits.
fn hexValue(s: [*:0]const u8, digits: *usize) c_int {
    var value: c_int = 0;
    var n: usize = 0;

    while (true) : (n += 1) {
        const d: c_int = switch (s[n]) {
            '0'...'9' => s[n] - '0',
            'a'...'f' => s[n] - 'a' + 10,
            'A'...'F' => s[n] - 'A' + 10,
            else => break,
        };
        value = value *% 16 +% d;
    }
    digits.* = n;
    return value;
}

fn channel0Command(s: [*:0]const u8) void {
    const command = std.mem.span(s);
    if (std.mem.eql(u8, command, "V")) {
        var answer: [96]u8 = undefined;
        const text = std.mem.print(&answer, "V|HW {s}|VER {s}|{s}|IFC -|SN -\n", .{ if (isR47FAM()) "R47" else "C47", build_options.version_short, SERCON_PORT_NAME }) catch blk: {
            answer[answer.len - 2] = '\n';
            break :blk answer[0 .. answer.len - 1];
        };
        _ = putOnChannel(0, text, true);
    } else if (std.mem.eql(u8, command, "L")) { // Resend the whole screen: every row is marked unsent, and a scan starts now
        @memset(&console.?.rowSent, 0);
        scanRow = 0;
    } else if (s[0] == 'K' and s[1] == 'R') {
        _ = key_push(KEY_RELEASE);
    } else if (s[0] == 'K') { // KPhh and KPhhhh press a key and keep it down, K hh presses and releases it
        const hold = s[1] == 'P';
        var p: [*:0]const u8 = s + 1 + @intFromBool(hold);
        while (p[0] == ' ') {
            p += 1;
        }
        var digits: usize = 0;
        const value = hexValue(p, &digits);
        const key = if (digits > 2) value & 0xFF else value; // KPhhhh: the first key is in the low byte
        if (digits == 0 or key <= 0) {
            return;
        }
        _ = key_push(key);
        releasePending = !hold;
    }
}

fn sendKeyReport() void {
    var k1: c_int = -1;
    var k2: c_int = -1;
    sys_last_scan(&k1, &k2); // Keys down at the last keyboard scan; a code below 1 means an empty slot
    const key1: c_int = if (k1 > 0) k1 & 0xFF else 0xFF;
    const key2: c_int = if (k2 > 0) k2 & 0xFF else 0xFF;
    var line: [20]u8 = undefined;

    if (key1 == reportedKey1 and key2 == reportedKey2) {
        return;
    }
    const now = g_date_time_new_now_local();
    const centiseconds: u32 = (@as(u32, @intCast(g_date_time_get_minute(now))) * 60 + @as(u32, @intCast(g_date_time_get_second(now)))) * 100 + @as(u32, @intCast(@divTrunc(g_date_time_get_microsecond(now), 10000)));
    g_date_time_unref(now);
    const text = std.mem.print(&line, "K {x:0>2} {x:0>2} {x:0>6}\n", .{ @as(u32, @intCast(key1)), @as(u32, @intCast(key2)), centiseconds }) catch unreachable;
    if (putOnChannel(0, text, false)) {
        reportedKey1 = key1;
        reportedKey2 = key2;
    }
}

fn pollPort() void {
    var received: [64]u8 = undefined;
    var line: [USIN_CHAN_SIZE + 1]u8 = undefined;
    var overflow: u8 = 0;

    if (portEnabled == 0) {
        return;
    }
    const state = console.?;
    if (releasePending) {
        releasePending = false;
        _ = key_push(KEY_RELEASE);
    }
    tport_task();
    while (true) {
        const n = tport_rx(&received, received.len);
        if (n <= 0) {
            break;
        }
        for (received[0..@intCast(n)]) |byte| {
            if (byte >= US_CHAN0_CHAR and byte < US_CHAN0_CHAR + NUMBER_OF_OUTPUT_CHANNELS) {
                inputChannel = byte - US_CHAN0_CHAR;
            } else if (inputChannel < NUMBER_OF_INPUT_CHANNELS) { // Channels 4 to 10 have no input FIFO
                inputByte(&state.fifo[inputChannel], byte);
            }
        }
    }
    while (true) {
        const n = serialReadLine(0, &line, USIN_CHAN_SIZE, &overflow);
        if (n == 0) {
            break;
        }
        if (n < 0) {
            _ = serialReadLine(0, null, USIN_CHAN_SIZE, null);
            continue;
        }
        if (overflow != 0 or line[@intCast(n - 1)] != US_LINEEND_CHAR) {
            continue;
        }
        line[@intCast(n - 1)] = 0;
        channel0Command(line[0..@intCast(n - 1) :0].ptr);
    }
    while (serialReadLine(1, null, USIN_CHAN_SIZE, null) != 0) { // Channel 1 is the DMCP5 system input, not used in the simulator
    }
    if (sendKeys != 0 and tport_connected() != 0) {
        sendKeyReport();
    }
    if (sendLcd != 0) {
        if (scanRow < 0 and rom.sys_current_ms() -% lastScanStart >= LCD_SCAN_MS) {
            scanRow = 0;
            lastScanStart = rom.sys_current_ms();
        }
        if (scanRow >= 0) {
            sendLcdRows();
        }
    }
}

fn usbSerialWrite(chan_nr: u8, buf: [*]const u8, len: c_int) callconv(.c) void {
    g_rec_mutex_lock(&usbconMutex);
    serialWrite(chan_nr, buf, len);
    g_rec_mutex_unlock(&usbconMutex);
}

fn usbSerialReadLine(chan_nr: u8, buf: ?[*]u8, buflen: c_int, is_overflow: ?*u8) callconv(.c) c_int {
    g_rec_mutex_lock(&usbconMutex);
    const n = serialReadLine(chan_nr, buf, buflen, is_overflow);
    g_rec_mutex_unlock(&usbconMutex);
    return n;
}

fn usbSerialIoctl(op: c_int, val: c_int) callconv(.c) c_int {
    g_rec_mutex_lock(&usbconMutex);
    const result = serialIoctl(op, val);
    g_rec_mutex_unlock(&usbconMutex);
    return result;
}

pub fn usbconPoll() callconv(.c) void {
    g_rec_mutex_lock(&usbconMutex);
    pollPort();
    g_rec_mutex_unlock(&usbconMutex);
}

comptime {
    if (available) {
        @export(&usbSerialWrite, .{ .name = "usb_serial_write" });
        @export(&usbSerialReadLine, .{ .name = "usb_serial_read_line" });
        @export(&usbSerialIoctl, .{ .name = "usb_serial_ioctl" });
        @export(&usbconPoll, .{ .name = "usbconPoll" });
    }
}
