// SPDX-License-Identifier: GPL-3.0-only
//! t47 --remote: upstream's src/t47/remote.c. The link to a calculator or a
//! simulator whose system flags S.CON and T47 are set: the port, the requests on
//! channel 3 and their answers. The stream is the one of the serial console: a
//! byte 0x10 + n switches it to channel n, a line ends in '\n'; the answers begin
//! with SERCON_REQUEST_CHAR and the lines of a value with SERCON_TYPED_CHAR.
//! Lines of other channels, such as the screen rows on channel 0, are dropped.
//!
//! The port is a terminal device, so the link exists on Linux and macOS. On
//! Windows remoteOpen says so and nothing else is reached.
//!
//! The C fills a caller's buffer and returns whether a line came. Here the line
//! itself is returned, a slice of that buffer, or null.
const std = @import("std");
const builtin = @import("builtin");
const version_short = @import("t47_options").version_short; // VERSION_SHORT (version.h)
const printTruncated = @import("t47_dsl.zig").printTruncated;

const has_terminals = builtin.target.os.tag != .windows;

pub const REMOTE_ANSWER_MS: u32 = 10000; // The wait for an answer, except for a program
pub const REMOTE_PROGRAM_MS: u32 = 600000; // The wait for the answer of XEQ of a program: it comes when the program stops

pub const REMOTE_LINE_MAX = 2048; // takes a recalled value line whole, up to the XFN composites of about 1040 digits
const REMOTE_LINES = 64;

// serialConsole.h
const SERCON_BYTES_CHAR: u8 = 0x02;
const SERCON_TYPED_CHAR: u8 = 0x03;
const SERCON_REQUEST_CHAR: u8 = 0x05;
const SERCON_REQUEST_CHANNEL: u8 = 3;

// items.h and the isR47FAM macro (c47.h).
const LAST_ITEM = 3616;
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
extern var calcModel: u8;
fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}

extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn strerror(errnum: c_int) [*:0]const u8;
// The C library's struct termios: 60 bytes with glibc, 72 on macOS. std.c.termios
// is the kernel's, which is shorter, so the settings are storage wide enough for
// either, handed from tcgetattr through cfmakeraw to tcsetattr.
const Termios = extern struct { bytes: [128]u8 align(8) };
const TCSANOW: c_int = 0;
extern fn tcgetattr(fd: c_int, termios_p: *Termios) c_int;
extern fn cfmakeraw(termios_p: *Termios) void;
extern fn tcsetattr(fd: c_int, optional_actions: c_int, termios_p: *const Termios) c_int;
extern fn g_get_monotonic_time() i64;

pub export var remotePort: ?[*:0]const u8 = null; // The port of --remote, or null

/// A line received on channel 3.
const Line = struct {
    bytes: [REMOTE_LINE_MAX]u8 = undefined,
    length: usize = 0,

    fn text(line: *const Line) []const u8 {
        return line.bytes[0..line.length];
    }
};

var remoteFd: c_int = -1;
var streamChannel: u8 = 0;
var partial: Line = .{};
var lines: [REMOTE_LINES]Line = @splat(.{}); // The whole lines received on channel 3 and not taken yet
var lineCount: usize = 0;
var requestNumber: i32 = 0;

fn nowMs() u64 {
    return @intCast(@divTrunc(g_get_monotonic_time(), 1000));
}

/// Takes what the port has, waiting up to waitMs for the first byte, and keeps
/// the whole lines of channel 3.
fn receive(waitMs: u64) void {
    var port = [1]std.c.pollfd{.{ .fd = remoteFd, .events = std.c.POLL.IN, .revents = 0 }};
    var data: [4096]u8 = undefined;

    if (std.c.poll(&port, port.len, @intCast(waitMs)) <= 0) {
        return;
    }
    const n = std.c.read(remoteFd, &data, data.len);
    if (n <= 0) {
        return;
    }
    for (data[0..@intCast(n)]) |byte| {
        if (byte >= 0x10 and byte <= 0x1a) {
            streamChannel = byte - 0x10;
        } else if (byte == '\n') {
            if (streamChannel == SERCON_REQUEST_CHANNEL and lineCount < REMOTE_LINES) {
                lines[lineCount] = partial;
                lineCount += 1;
            }
            partial.length = 0;
        } else if (partial.length < REMOTE_LINE_MAX - 1) {
            partial.bytes[partial.length] = byte;
            partial.length += 1;
        }
    }
}

/// Takes the first line received on channel 3 that begins with first, and drops
/// the lines before it. The text is returned without that byte.
fn takeLine(first: u8, buffer: []u8, timeoutMs: u64) ?[:0]u8 {
    if (comptime !has_terminals) return null;
    const end = nowMs() + timeoutMs;
    while (true) {
        while (lineCount > 0) {
            const text = lines[0].text();
            const taken: ?[:0]u8 = if (text.len > 0 and text[0] == first)
                printTruncated(buffer, "{s}", .{std.mem.sliceTo(text[1..], 0)})
            else
                null;
            std.mem.copyForwards(Line, lines[0 .. lineCount - 1], lines[1..lineCount]);
            lineCount -= 1;
            if (taken) |line| {
                return line;
            }
        }
        const now = nowMs();
        if (now >= end) {
            return null;
        }
        receive(@min(end - now, 50));
    }
}

fn sendLine(first: u8, text: []const u8) void {
    if (comptime !has_terminals) return;
    var buffer: [REMOTE_LINE_MAX + 4]u8 = undefined;
    const line = printTruncated(&buffer, "{c}{c}{s}\n", .{ 0x10 + SERCON_REQUEST_CHANNEL, first, text });
    if (std.c.write(remoteFd, line.ptr, line.len) != line.len) {
        _ = printf("remote: the port took only part of a line: %s\n", strerror(std.c._errno().*));
    }
}

/// True while t47 drives a calculator or a simulator through --remote.
pub fn remoteActive() bool {
    return remoteFd >= 0;
}

/// Sends a request, the verb and its arguments, and returns its number, for
/// remoteAnswer().
pub fn remoteSendRequest(request: []const u8) i32 {
    var text: [REMOTE_LINE_MAX]u8 = undefined;

    requestNumber += 1;
    sendLine(SERCON_REQUEST_CHAR, printTruncated(&text, "{d} {s}", .{ requestNumber, request }));
    return requestNumber;
}

/// Sends one request and waits up to timeoutMs for its answer, which is returned
/// without the number; null when no answer came.
pub fn remoteRequest(request: []const u8, answer: []u8, timeoutMs: u32) ?[:0]u8 {
    return remoteAnswer(remoteSendRequest(request), answer, timeoutMs);
}

/// Waits up to timeoutMs for the answer of the request of that number; null when
/// it did not come.
pub fn remoteAnswer(number: i32, answer: []u8, timeoutMs: u32) ?[:0]u8 {
    if (comptime !has_terminals) return null;
    var text: [32]u8 = undefined;
    var buffer: [REMOTE_LINE_MAX]u8 = undefined;
    const prefix = printTruncated(&text, "{d} ", .{number});
    const end = nowMs() + timeoutMs;
    while (true) {
        const now = nowMs();
        if (now >= end) {
            return null;
        }
        const line = takeLine(SERCON_REQUEST_CHAR, &buffer, end - now) orelse return null;
        if (std.mem.cutPrefix(u8, line, prefix)) |rest| { // An answer of an earlier request that came too late is dropped
            return printTruncated(answer, "{s}", .{rest});
        }
    }
}

/// Waits for the next line of a value on channel 3, and returns it without its
/// first byte; null when none came in time.
pub fn remoteTypedLine(line: []u8, timeoutMs: u32) ?[:0]u8 {
    return takeLine(SERCON_TYPED_CHAR, line, timeoutMs);
}

/// Waits for the next line of bytes on channel 3, and returns it without its
/// first byte; null when none came in time.
pub fn remoteBytesLine(line: []u8, timeoutMs: u32) ?[:0]u8 {
    return takeLine(SERCON_BYTES_CHAR, line, timeoutMs);
}

/// Sends a line of a value on channel 3: the first byte of a value line, the text
/// and the end of the line.
pub fn remoteSendTypedLine(text: []const u8) void {
    sendLine(SERCON_TYPED_CHAR, text);
}

/// Sends a line of bytes on channel 3: the first byte of a line of bytes, the text
/// and the end of the line.
pub fn remoteSendBytesLine(text: []const u8) void {
    sendLine(SERCON_BYTES_CHAR, text);
}

/// Closes a port that answered wrong or not at all, and returns the reason.
fn refusePort(errorBuffer: []u8, comptime format: []const u8, args: anytype) [:0]const u8 {
    _ = std.c.close(remoteFd);
    remoteFd = -1;
    return printTruncated(errorBuffer, format, args);
}

/// Opens the port of --remote and checks with V that the other side runs this
/// build: its name, version and item count. Returns null, or the reason why it
/// cannot.
pub fn remoteOpen(port: [*:0]const u8, errorBuffer: []u8) ?[:0]const u8 {
    if (comptime !has_terminals) return "--remote needs Linux or macOS";
    const portName = std.mem.span(port);
    var settings: Termios = undefined;
    var buffer: [REMOTE_LINE_MAX]u8 = undefined;
    var expectedBuffer: [REMOTE_LINE_MAX]u8 = undefined;

    remoteFd = std.c.open(port, .{ .ACCMODE = .RDWR, .NOCTTY = true });
    if (remoteFd < 0) {
        return printTruncated(errorBuffer, "cannot open {s}: {s}", .{ portName, std.mem.span(strerror(std.c._errno().*)) });
    }
    if (tcgetattr(remoteFd, &settings) == 0) {
        cfmakeraw(&settings);
        _ = tcsetattr(remoteFd, TCSANOW, &settings);
    }
    const answer = remoteRequest("V", &buffer, 3000) orelse
        return refusePort(errorBuffer, "no answer on {s}: set S.CON and T47 on the calculator or the simulator", .{portName});
    const model = if (isR47FAM()) "R47" else "C47";
    const expected = printTruncated(&expectedBuffer, "{s} {s} {d}", .{ model, version_short, LAST_ITEM });
    _ = printf("Remote: %s answers %s\n", port, answer.ptr);
    const build = std.mem.cutPrefix(u8, answer, "OK ");
    if (build == null or !std.mem.eql(u8, build.?, expected)) {
        return refusePort(errorBuffer, "{s} runs another build: it answers {s}, this t47 is {s}", .{ portName, answer, expected });
    }
    const ready = remoteRequest("T", &buffer, 3000);
    if (ready == null or !std.mem.startsWith(u8, ready.?, "OK ")) {
        // V is answered with S.CON alone. Without T47 the other requests are refused, and the lines sent after one of them, such as the program lines of
        // readp, are kept for S.RCV and stop the requests: no request goes out until T answers.
        return refusePort(errorBuffer, "{s} answers V but T47 is not set there: set T47 on the calculator or the simulator", .{portName});
    }
    return null;
}
