// SPDX-License-Identifier: GPL-3.0-only
//
// The serial console port of the simulator (c47-gtk/hal/tport.c). It provides the
// calls of src/c47/hal/tport.h for the usbcon owner, over a pseudo-terminal and a
// TCP port.
// While the port is on, the pseudo-terminal (Linux and macOS) has a link named
// c47-sercon or r47-sercon in the temporary folder, and TCP port SERCON_TCP_PORT
// on 127.0.0.1 accepts one client at a time. Both names are printed on stdout.
// 47view.py opens the link, for example /tmp/c47-sercon, or the TCP port as
// socket://localhost:4047.
// A client is connected while it has the pseudo-terminal open or its TCP
// connection open. Bytes received from both go to usbcon in the order they
// arrive, and bytes sent go to every connected client, each through a separate
// send buffer.
// TCP port SERCON_WS_PORT on 127.0.0.1 accepts one WebSocket client at a time:
// 47view.html in a web browser, as ws://localhost:4048. The byte stream is the
// same, in binary frames. A request is refused when its Origin is a web site:
// only a page opened from a file, or served from localhost or 127.0.0.1, is
// accepted, so that a web site open in the browser cannot control the simulator.
// serconTimer polls the port every SERCON_TIMER_MS in the GTK thread, in the same
// way as the firmware runs the port next to the calculator code. Keys from the PC
// go to the key buffer of the keys runtime through key_push, and the calculator
// thread takes them from there.
// The build adds this object only where the simulator has a serial console.

const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi");

const is_windows = builtin.os.tag == .windows;
const is_macos = builtin.os.tag.isDarwin();

const SERCON_TCP_PORT: u16 = 4047;
const SERCON_WS_PORT: u16 = 4048;
const SEND_BUFFER_BYTES: usize = 16384;
const WS_IN_BYTES: usize = 4096; // Buffer for the opening request, then for frames received but not yet decoded
const WS_DATA_BYTES: usize = 4096; // Bytes of decoded frames not yet taken by tport_rx
const WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"; // RFC 6455, section 1.3

// USER_* model ids for the isR47FAM macro.
const USER_R47f_g: u8 = 61;
const USER_R47bk_fg: u8 = 62;
const USER_R47fg_bk: u8 = 63;
const USER_R47fg_g: u8 = 64;
extern var calcModel: u8;
fn isR47FAM() bool {
    return calcModel == USER_R47f_g or calcModel == USER_R47bk_fg or calcModel == USER_R47fg_bk or calcModel == USER_R47fg_g;
}

extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn snprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, ...) c_int;
extern fn usbconPoll() void;

// GLib: the WebSocket handshake digest, the temporary folder, and header names
// compared without regard to case.
const G_CHECKSUM_SHA1: c_int = 1;
const GChecksum = opaque {};
extern fn g_checksum_new(checksum_type: c_int) ?*GChecksum;
extern fn g_checksum_update(checksum: *GChecksum, data: [*]const u8, length: isize) void;
extern fn g_checksum_get_digest(checksum: *GChecksum, buffer: [*]u8, digest_len: *usize) void;
extern fn g_checksum_free(checksum: *GChecksum) void;
extern fn g_base64_encode(data: [*]const u8, len: usize) [*:0]u8;
extern fn g_free(mem: ?*anyopaque) void;
extern fn g_get_tmp_dir() [*:0]const u8;
extern fn g_ascii_strncasecmp(s1: [*]const u8, s2: [*]const u8, n: usize) c_int;

// The sockets: Winsock on Windows, BSD sockets elsewhere.
const socket_t = if (is_windows) usize else c_int;
const NO_SOCKET: socket_t = if (is_windows) std.math.maxInt(usize) else -1;

const AF_INET: c_int = 2;
const SOCK_STREAM: c_int = 1;
const IPPROTO_TCP: c_int = 6;
const TCP_NODELAY: c_int = 1;
const SOL_SOCKET: c_int = if (builtin.os.tag == .linux) 1 else 0xffff;
const SO_REUSEADDR: c_int = if (is_macos) 4 else 2;
const SO_NOSIGPIPE: c_int = 0x1022; // macOS uses it on the socket instead of MSG_NOSIGNAL
const MSG_NOSIGNAL: c_int = if (builtin.os.tag == .linux) 0x4000 else 0; // Windows has no SIGPIPE
const INADDR_LOOPBACK: u32 = 0x7f000001;

const SockaddrIn = if (is_macos) extern struct {
    len: u8 = 16,
    family: u8,
    port: u16,
    addr: u32,
    zero: [8]u8 = @splat(0),
} else extern struct {
    family: u16,
    port: u16,
    addr: u32,
    zero: [8]u8 = @splat(0),
};

const net = if (is_windows) struct {
    const FIONBIO: i32 = @bitCast(@as(u32, 0x8004667e));
    const WSAEWOULDBLOCK: c_int = 10035;
    extern fn WSAStartup(version: u16, data: *[512]u8) c_int;
    extern fn WSACleanup() c_int;
    extern fn WSAGetLastError() c_int;
    extern fn ioctlsocket(s: usize, cmd: i32, argp: *u32) c_int;
    extern fn closesocket(s: usize) c_int;
    extern fn socket(af: c_int, kind: c_int, protocol: c_int) usize;
    extern fn setsockopt(s: usize, level: c_int, name: c_int, value: *const anyopaque, len: c_int) c_int;
    extern fn bind(s: usize, name: *const anyopaque, len: c_int) c_int;
    extern fn listen(s: usize, backlog: c_int) c_int;
    extern fn accept(s: usize, addr: ?*anyopaque, len: ?*c_int) usize;
    extern fn send(s: usize, buf: [*]const u8, len: c_int, flags: c_int) c_int;
    extern fn recv(s: usize, buf: [*]u8, len: c_int, flags: c_int) c_int;
} else struct {
    const F_GETFL: c_int = 3;
    const F_SETFL: c_int = 4;
    const O_NONBLOCK: c_int = if (is_macos) 0x4 else 0x800;
    const EAGAIN: c_int = if (is_macos) 35 else 11; // EWOULDBLOCK is the same code
    extern fn socket(domain: c_int, kind: c_int, protocol: c_int) c_int;
    extern fn setsockopt(s: c_int, level: c_int, name: c_int, value: *const anyopaque, len: u32) c_int;
    extern fn bind(s: c_int, addr: *const anyopaque, len: u32) c_int;
    extern fn listen(s: c_int, backlog: c_int) c_int;
    extern fn accept(s: c_int, addr: ?*anyopaque, len: ?*u32) c_int;
    extern fn send(s: c_int, buf: [*]const u8, len: usize, flags: c_int) isize;
    extern fn recv(s: c_int, buf: [*]u8, len: usize, flags: c_int) isize;
    extern fn close(fd: c_int) c_int;
    extern fn fcntl(fd: c_int, cmd: c_int, ...) c_int;
    const errnoLocation = if (is_macos) struct {
        extern fn __error() *c_int;
    }.__error else struct {
        extern fn __errno_location() *c_int;
    }.__errno_location;
};

fn closeSocket(s: socket_t) void {
    if (comptime is_windows) {
        _ = net.closesocket(s);
    } else {
        _ = net.close(s);
    }
}

fn socketWouldBlock() bool {
    if (comptime is_windows) return net.WSAGetLastError() == net.WSAEWOULDBLOCK;
    return net.errnoLocation().* == net.EAGAIN;
}

fn sendBytes(s: socket_t, buf: [*]const u8, len: usize) isize {
    if (comptime is_windows) return net.send(s, buf, @intCast(len), MSG_NOSIGNAL);
    return net.send(s, buf, len, MSG_NOSIGNAL);
}

fn recvBytes(s: socket_t, buf: [*]u8, len: usize) isize {
    if (comptime is_windows) return net.recv(s, buf, @intCast(len), 0);
    return net.recv(s, buf, len, 0);
}

fn setOption(s: socket_t, level: c_int, name: c_int, value: c_int) void {
    _ = net.setsockopt(s, level, name, &value, @sizeOf(c_int));
}

// The pseudo-terminal, on Linux and macOS.
const pty_api = struct {
    const O_RDWR: c_int = 2;
    const O_NOCTTY: c_int = if (is_macos) 0x20000 else 0x100;
    const TCSANOW: c_int = 0;
    const POLLIN: i16 = 0x1;
    const POLLHUP: i16 = 0x10;
    const nfds_t = if (is_macos) c_uint else c_ulong;
    const PollFd = extern struct { fd: c_int, events: i16, revents: i16 };
    // struct termios is 60 bytes with glibc and 72 on macOS; it is only handed
    // from tcgetattr through cfmakeraw to tcsetattr.
    const Termios = extern struct { bytes: [128]u8 align(8) };
    extern fn posix_openpt(flags: c_int) c_int;
    extern fn grantpt(fd: c_int) c_int;
    extern fn unlockpt(fd: c_int) c_int;
    extern fn ptsname(fd: c_int) ?[*:0]const u8;
    extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern fn read(fd: c_int, buf: [*]u8, n: usize) isize;
    extern fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
    extern fn tcgetattr(fd: c_int, termios: *Termios) c_int;
    extern fn tcsetattr(fd: c_int, action: c_int, termios: *const Termios) c_int;
    extern fn cfmakeraw(termios: *Termios) void;
    extern fn symlink(target: [*:0]const u8, link: [*:0]const u8) c_int;
    extern fn unlink(path: [*:0]const u8) c_int;
    extern fn atexit(function: *const fn () callconv(.c) void) c_int;
    extern fn poll(fds: *PollFd, n: nfds_t, timeout: c_int) c_int;
};

const SendBuffer = struct {
    data: [SEND_BUFFER_BYTES]u8 = undefined,
    length: usize = 0,

    fn append(buffer: *SendBuffer, bytes: []const u8) void {
        @memcpy(buffer.data[buffer.length..][0..bytes.len], bytes);
        buffer.length += bytes.len;
    }

    // Removes the first n bytes, which were sent.
    fn consume(buffer: *SendBuffer, n: usize) void {
        std.mem.copyForwards(u8, buffer.data[0 .. buffer.length - n], buffer.data[n..buffer.length]);
        buffer.length -= n;
    }

    fn room(buffer: *const SendBuffer) usize {
        return SEND_BUFFER_BYTES - buffer.length;
    }
};

var portOn: bool = false;
var listener: socket_t = NO_SOCKET;
var client: socket_t = NO_SOCKET;
var clientBuffer: SendBuffer = .{};
var wsListener: socket_t = NO_SOCKET;
var wsClient: socket_t = NO_SOCKET;
var wsUpgraded: bool = false; // Set when the WebSocket client got its 101 answer; from then on, data comes in frames
var wsBuffer: SendBuffer = .{}; // Bytes for the WebSocket client, before they are put in a frame
var wsFrame: [SEND_BUFFER_BYTES + 4]u8 = undefined;
var wsIn: [WS_IN_BYTES + 1]u8 = undefined;
var wsData: [WS_DATA_BYTES]u8 = undefined;
var wsFrameLength: usize = 0;
var wsFrameSent: usize = 0;
var wsInLength: usize = 0;
var wsDataLength: usize = 0;
var pty: c_int = -1;
var ptyBuffer: SendBuffer = .{};
var ptyName: [127:0]u8 = @splat(0);
var ptyLink: [abi.C47_PATH_MAX - 1:0]u8 = @splat(0);

fn setNonBlocking(s: socket_t) void {
    if (comptime is_windows) {
        var on: u32 = 1;
        _ = net.ioctlsocket(s, net.FIONBIO, &on);
    } else {
        _ = net.fcntl(s, net.F_SETFL, net.fcntl(s, net.F_GETFL) | net.O_NONBLOCK);
    }
}

fn dropClient() void {
    if (client != NO_SOCKET) {
        closeSocket(client);
        client = NO_SOCKET;
    }
    clientBuffer.length = 0;
}

fn listenOn(port: u16) socket_t {
    const s = net.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == NO_SOCKET) {
        return NO_SOCKET;
    }
    if (comptime !is_windows) {
        setOption(s, SOL_SOCKET, SO_REUSEADDR, 1); // Lets a new run reuse a port left in TIME_WAIT. On Windows this option can also take a port bound by another program
    }
    const address: SockaddrIn = .{
        .family = AF_INET,
        .port = std.mem.nativeToBig(u16, port),
        .addr = std.mem.nativeToBig(u32, INADDR_LOOPBACK),
    };
    if (net.bind(s, &address, @sizeOf(SockaddrIn)) != 0 or net.listen(s, 1) != 0) {
        closeSocket(s);
        return NO_SOCKET;
    }
    setNonBlocking(s);
    return s;
}

var wsaData: [512]u8 align(8) = undefined;

fn openListener() void {
    if (comptime is_windows) {
        if (net.WSAStartup(0x0202, &wsaData) != 0) {
            return;
        }
    }
    listener = listenOn(SERCON_TCP_PORT);
    wsListener = listenOn(SERCON_WS_PORT);
}

// A new client socket: non-blocking, without the Nagle delay, and on macOS
// without SIGPIPE on a closed connection.
fn setUpClient(s: socket_t) void {
    setNonBlocking(s);
    setOption(s, IPPROTO_TCP, TCP_NODELAY, 1);
    if (comptime is_macos) {
        setOption(s, SOL_SOCKET, SO_NOSIGPIPE, 1);
    }
}

fn acceptClient() void {
    if (listener == NO_SOCKET or client != NO_SOCKET) {
        return;
    }
    client = net.accept(listener, null, null);
    if (client == NO_SOCKET) {
        return;
    }
    setUpClient(client);
    clientBuffer.length = 0;
}

fn dropWebSocket() void {
    if (wsClient != NO_SOCKET) {
        closeSocket(wsClient);
        wsClient = NO_SOCKET;
    }
    wsUpgraded = false;
    wsBuffer.length = 0;
    wsFrameLength = 0;
    wsFrameSent = 0;
    wsInLength = 0;
    wsDataLength = 0;
}

fn acceptWebSocket() void {
    if (wsListener == NO_SOCKET or wsClient != NO_SOCKET) {
        return;
    }
    const s = net.accept(wsListener, null, null);
    if (s == NO_SOCKET) {
        return;
    }
    dropWebSocket(); // Empties the buffers of the previous client
    wsClient = s;
    setUpClient(wsClient);
}

// The value of a header line of the opening request, without the spaces around
// it; the header name is compared without regard to case. request's last header
// line ends with "\r\n". Null when the header is not in the request or its value
// does not fit in value.
fn headerValue(request: []const u8, name: []const u8, value: []u8) ?[]const u8 {
    var at = std.mem.find(u8, request, "\r\n");
    while (at) |line| : (at = std.mem.findPos(u8, request, line + 2, "\r\n")) {
        const start = line + 2;
        if (request.len < start + name.len + 1 or g_ascii_strncasecmp(request[start..].ptr, name.ptr, name.len) != 0 or request[start + name.len] != ':') {
            continue;
        }
        const rest = request[start + name.len + 1 ..];
        const end = std.mem.find(u8, rest, "\r\n") orelse rest.len;
        const trimmed = std.mem.trim(u8, rest[0..end], " \t");
        if (trimmed.len >= value.len) {
            return null;
        }
        @memcpy(value[0..trimmed.len], trimmed);
        return value[0..trimmed.len];
    }
    return null;
}

// True for a page opened from a file, or served from this computer.
fn localOrigin(origin: []const u8) bool {
    const local = [_][]const u8{ "http://localhost", "https://localhost", "http://127.0.0.1", "https://127.0.0.1" };

    if (std.mem.eql(u8, origin, "null") or std.mem.startsWith(u8, origin, "file://")) {
        return true;
    }
    for (local) |prefix| {
        if (std.mem.startsWith(u8, origin, prefix) and (origin.len == prefix.len or origin[prefix.len] == ':')) {
            return true;
        }
    }
    return false;
}

// Answers the opening request of the WebSocket client with 101 once the request
// is complete in wsIn, and drops the client when the request is refused.
fn upgradeWebSocket() void {
    var key: [64]u8 = undefined;
    var origin: [256]u8 = undefined;
    var answer: [256]u8 = undefined;
    const refused = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n";

    const text = wsIn[0 .. std.mem.findScalar(u8, wsIn[0..wsInLength], 0) orelse wsInLength]; // The request is text: it ends at a 0 byte
    const end = std.mem.find(u8, text, "\r\n\r\n") orelse {
        if (wsInLength >= WS_IN_BYTES) {
            dropWebSocket(); // A request longer than the buffer is not a valid WebSocket request
        }
        return;
    };
    const used = end + 4;
    const request = wsIn[0 .. end + 2]; // The last header line keeps its "\r\n", as headerValue needs it
    const keyValue = headerValue(request, "Sec-WebSocket-Key", &key);
    const originValue = headerValue(request, "Origin", &origin);
    if (keyValue == null or (originValue != null and !localOrigin(originValue.?))) {
        _ = sendBytes(wsClient, refused, refused.len);
        dropWebSocket();
        return;
    }
    var digest: [20]u8 = undefined;
    var digestLength: usize = digest.len;
    const sha1 = g_checksum_new(G_CHECKSUM_SHA1) orelse {
        dropWebSocket();
        return;
    };
    g_checksum_update(sha1, keyValue.?.ptr, @intCast(keyValue.?.len));
    g_checksum_update(sha1, WS_GUID, WS_GUID.len);
    g_checksum_get_digest(sha1, &digest, &digestLength);
    g_checksum_free(sha1);
    const accepted = g_base64_encode(&digest, digestLength);
    const n = snprintf(&answer, answer.len, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n", accepted);
    g_free(accepted);
    if (n < 0 or sendBytes(wsClient, &answer, @intCast(n)) != n) { // The send buffer of a new connection has room for the whole answer
        dropWebSocket();
        return;
    }
    std.mem.copyForwards(u8, wsIn[0 .. wsInLength - used], wsIn[used..wsInLength]);
    wsInLength -= used;
    wsUpgraded = true;
}

// Decodes the complete frames in wsIn: data frame bytes go to wsData, a close
// frame drops the client, and ping and pong frames are ignored. A browser masks
// every frame it sends, so an unmasked frame, or a frame longer than wsIn, drops
// the client. A frame stays in wsIn while wsData has no room for it.
fn readWebSocketFrames() void {
    while (wsUpgraded and wsInLength >= 2) {
        const opcode = wsIn[0] & 0x0f;
        var length: usize = wsIn[1] & 0x7f;
        var header: usize = 2;
        if (length == 126) {
            if (wsInLength < 4) {
                return;
            }
            length = (@as(usize, wsIn[2]) << 8) | wsIn[3];
            header = 4;
        } else if (length == 127) {
            dropWebSocket(); // 64 KiB or more in one frame: 47view.html sends much shorter frames
            return;
        }
        if ((wsIn[1] & 0x80) == 0 or length > WS_IN_BYTES - 8) {
            dropWebSocket();
            return;
        }
        header += 4;
        if (wsInLength < header + length) {
            return;
        }
        if (opcode == 0x8) {
            dropWebSocket();
            return;
        }
        if (opcode <= 0x2) { // Continuation, text or binary frame
            if (wsDataLength + length > WS_DATA_BYTES) {
                return;
            }
            const mask = wsIn[header - 4 .. header];
            for (0..length) |i| {
                wsData[wsDataLength] = wsIn[header + i] ^ mask[i & 3];
                wsDataLength += 1;
            }
        }
        std.mem.copyForwards(u8, wsIn[0 .. wsInLength - header - length], wsIn[header + length .. wsInLength]);
        wsInLength -= header + length;
    }
}

// Sends one binary frame at a time: the next frame is built only after the last
// byte of the previous one is sent.
fn flushWebSocket() void {
    if (!wsUpgraded) {
        return;
    }
    if (wsFrameLength == 0 and wsBuffer.length > 0) {
        const n = wsBuffer.length;
        var header: usize = 2;
        wsFrame[0] = 0x82;
        if (n < 126) {
            wsFrame[1] = @intCast(n);
        } else {
            wsFrame[1] = 126;
            wsFrame[2] = @intCast(n >> 8);
            wsFrame[3] = @intCast(n & 0xff);
            header = 4;
        }
        @memcpy(wsFrame[header..][0..n], wsBuffer.data[0..n]);
        wsFrameLength = header + n;
        wsFrameSent = 0;
        wsBuffer.length = 0;
    }
    if (wsFrameSent < wsFrameLength) {
        const n = sendBytes(wsClient, wsFrame[wsFrameSent..].ptr, wsFrameLength - wsFrameSent);
        if (n > 0) {
            wsFrameSent += @intCast(n);
            if (wsFrameSent == wsFrameLength) {
                wsFrameLength = 0;
                wsFrameSent = 0;
            }
        } else if (n < 0 and !socketWouldBlock()) {
            dropWebSocket();
        }
    }
}

// Also called at exit: a link left behind would point to a device that another
// terminal may get next.
fn removePtyLink() callconv(.c) void {
    if (ptyLink[0] != 0) {
        _ = pty_api.unlink(&ptyLink);
        ptyLink[0] = 0;
    }
}

var atExitSet: bool = false;

fn openPty() void {
    pty = pty_api.posix_openpt(pty_api.O_RDWR | pty_api.O_NOCTTY);
    if (pty < 0) {
        return;
    }
    const name = if (pty_api.grantpt(pty) != 0 or pty_api.unlockpt(pty) != 0) null else pty_api.ptsname(pty);
    if (name == null) {
        _ = net.close(pty);
        pty = -1;
        return;
    }
    _ = snprintf(&ptyName, @sizeOf(@TypeOf(ptyName)), "%s", name.?);
    // The device is opened once and then closed. The raw mode set here stays for
    // the client, and after the close POLLHUP is set on the master side while no
    // client has the device open.
    const device = pty_api.open(&ptyName, pty_api.O_RDWR | pty_api.O_NOCTTY);
    if (device >= 0) {
        var mode: pty_api.Termios = undefined;
        if (pty_api.tcgetattr(device, &mode) == 0) {
            pty_api.cfmakeraw(&mode);
            _ = pty_api.tcsetattr(device, pty_api.TCSANOW, &mode);
        }
        _ = net.close(device);
    }
    _ = net.fcntl(pty, net.F_SETFL, net.fcntl(pty, net.F_GETFL) | net.O_NONBLOCK);
    _ = snprintf(&ptyLink, @sizeOf(@TypeOf(ptyLink)), "%s/%s-sercon", g_get_tmp_dir(), @as([*:0]const u8, if (isR47FAM()) "r47" else "c47"));
    _ = pty_api.unlink(&ptyLink);
    if (pty_api.symlink(&ptyName, &ptyLink) != 0) {
        ptyLink[0] = 0;
    }
    if (!atExitSet) {
        _ = pty_api.atexit(&removePtyLink);
        atExitSet = true;
    }
    ptyBuffer.length = 0;
}

fn ptyConnected() bool {
    if (comptime is_windows) return false;
    if (pty < 0) {
        return false;
    }
    var state: pty_api.PollFd = .{ .fd = pty, .events = pty_api.POLLIN, .revents = 0 };
    _ = pty_api.poll(&state, 1, 0);
    if ((state.revents & pty_api.POLLHUP) != 0) {
        ptyBuffer.length = 0; // No client: the bytes not yet sent are dropped
        return false;
    }
    return true;
}

fn flushBuffers() void {
    if (comptime !is_windows) {
        if (ptyBuffer.length > 0 and ptyConnected()) {
            const n = pty_api.write(pty, &ptyBuffer.data, ptyBuffer.length);
            if (n > 0) {
                ptyBuffer.consume(@intCast(n));
            }
        }
    }
    if (clientBuffer.length > 0 and client != NO_SOCKET) {
        const n = sendBytes(client, &clientBuffer.data, clientBuffer.length);
        if (n > 0) {
            clientBuffer.consume(@intCast(n));
        } else if (n < 0 and !socketWouldBlock()) {
            dropClient();
        }
    }
    flushWebSocket();
}

/// 0 when started, -1 when neither the pseudo-terminal nor the TCP port can be opened.
pub export fn tport_start() callconv(.c) c_int {
    if (portOn) {
        return 0;
    }
    if (comptime !is_windows) {
        openPty();
    }
    openListener();
    if (comptime is_windows) {
        if (listener == NO_SOCKET and wsListener == NO_SOCKET) {
            _ = net.WSACleanup();
            _ = printf("S.CON: TCP ports 127.0.0.1:%d and %d are not available\n", @as(c_int, SERCON_TCP_PORT), @as(c_int, SERCON_WS_PORT));
            return -1;
        }
    } else {
        if (pty < 0 and listener == NO_SOCKET and wsListener == NO_SOCKET) {
            _ = printf("S.CON: neither a pseudo-terminal nor TCP port 127.0.0.1:%d is available\n", @as(c_int, SERCON_TCP_PORT));
            return -1;
        }
        if (pty >= 0) {
            _ = printf("S.CON: serial console on pseudo-terminal %s%s%s\n", @as([*:0]const u8, &ptyName), @as([*:0]const u8, if (ptyLink[0] != 0) ", linked from " else ""), @as([*:0]const u8, &ptyLink));
        }
    }
    if (listener != NO_SOCKET) {
        _ = printf("S.CON: serial console on TCP port 127.0.0.1:%d\n", @as(c_int, SERCON_TCP_PORT));
    } else {
        _ = printf("S.CON: TCP port 127.0.0.1:%d is not available\n", @as(c_int, SERCON_TCP_PORT));
    }
    if (wsListener != NO_SOCKET) {
        _ = printf("S.CON: serial console on WebSocket ws://127.0.0.1:%d, for 47view.html\n", @as(c_int, SERCON_WS_PORT));
    } else {
        _ = printf("S.CON: TCP port 127.0.0.1:%d for the WebSocket is not available\n", @as(c_int, SERCON_WS_PORT));
    }
    portOn = true;
    return 0;
}

pub export fn tport_stop() callconv(.c) void {
    if (!portOn) {
        return;
    }
    dropClient();
    if (listener != NO_SOCKET) {
        closeSocket(listener);
        listener = NO_SOCKET;
    }
    dropWebSocket();
    if (wsListener != NO_SOCKET) {
        closeSocket(wsListener);
        wsListener = NO_SOCKET;
    }
    if (comptime is_windows) {
        _ = net.WSACleanup();
    } else {
        if (pty >= 0) {
            _ = net.close(pty);
            pty = -1;
        }
        removePtyLink();
        ptyBuffer.length = 0;
    }
    portOn = false;
    _ = printf("S.CON: serial console closed\n");
}

/// 1 while the port is on; the simulator treats this as the USB device being
/// enumerated by the PC.
pub export fn tport_mounted() callconv(.c) c_int {
    return @intFromBool(portOn);
}

/// 1 when the PC has the port open (DTR).
pub export fn tport_connected() callconv(.c) c_int {
    if (!portOn) {
        return 0;
    }
    if (ptyConnected()) {
        return 1;
    }
    return @intFromBool(client != NO_SOCKET or wsUpgraded);
}

/// Accepts a TCP connection and sends the bytes waiting in the send buffers.
pub export fn tport_task() callconv(.c) void {
    if (!portOn) {
        return;
    }
    acceptClient();
    acceptWebSocket();
    flushBuffers();
}

/// Copies up to max received bytes; their number, 0 when there are none.
pub export fn tport_rx(p: [*]u8, max: c_int) callconv(.c) c_int {
    const limit: usize = @intCast(@max(max, 0));
    var n: usize = 0;

    if (!portOn) {
        return 0;
    }
    if (comptime !is_windows) {
        if (pty >= 0) {
            const r = pty_api.read(pty, p, limit); // EIO while no client has the device open
            if (r > 0) {
                n = @intCast(r);
            }
        }
    }
    if (n < limit and client != NO_SOCKET) {
        const r = recvBytes(client, p + n, limit - n);
        if (r > 0) {
            n += @intCast(r);
        } else if (r == 0 or !socketWouldBlock()) {
            dropClient(); // The client closed the connection
        }
    }
    if (wsClient != NO_SOCKET and wsInLength < WS_IN_BYTES) {
        const r = recvBytes(wsClient, wsIn[wsInLength..].ptr, WS_IN_BYTES - wsInLength);
        if (r > 0) {
            wsInLength += @intCast(r);
        } else if (r == 0 or !socketWouldBlock()) {
            dropWebSocket();
        }
    }
    if (wsClient != NO_SOCKET and !wsUpgraded) {
        upgradeWebSocket();
    }
    readWebSocketFrames();
    if (n < limit and wsDataLength > 0) {
        const taken = @min(limit - n, wsDataLength);
        @memcpy(p[n..][0..taken], wsData[0..taken]);
        std.mem.copyForwards(u8, wsData[0 .. wsDataLength - taken], wsData[taken..wsDataLength]);
        wsDataLength -= taken;
        n += taken;
    }
    return @intCast(n);
}

/// Number of bytes that fit in the send FIFO now.
pub export fn tport_tx_room() callconv(.c) c_int {
    var room: usize = SEND_BUFFER_BYTES; // With no client connected, every byte fits and is dropped

    if (ptyConnected()) {
        room = @min(room, ptyBuffer.room());
    }
    if (client != NO_SOCKET) {
        room = @min(room, clientBuffer.room());
    }
    if (wsUpgraded) {
        room = @min(room, wsBuffer.room());
    }
    return @intCast(room);
}

/// Writes n <= tport_tx_room() bytes to the send FIFO and flushes it.
pub export fn tport_tx(p: [*]const u8, n: c_int) callconv(.c) c_int {
    if (n <= 0 or n > tport_tx_room()) {
        return 0;
    }
    const bytes = p[0..@intCast(n)];
    if (ptyConnected()) {
        ptyBuffer.append(bytes);
    }
    if (client != NO_SOCKET) {
        clientBuffer.append(bytes);
    }
    if (wsUpgraded) {
        wsBuffer.append(bytes);
    }
    flushBuffers();
    return n;
}

/// Polls the serial console port. TRUE, so the GTK timer keeps running.
pub export fn serconTimer(unusedData: ?*anyopaque) callconv(.c) c_int {
    _ = unusedData;
    usbconPoll();
    return 1;
}
