// SPDX-License-Identifier: GPL-3.0-only
//
// The simulator's key buffer, sleep, delay and timers (c47-gtk/hal/keys.c). The
// calculator code runs in a thread of its own and GTK in the main thread, as the
// firmware and the keyboard interrupt do on the calculator: the GTK thread pushes
// a key to the buffer as it arrives, and the calculator thread pops it in the main
// loop or in a long operation, and waits in sys_sleep for a key, a timer or the
// minute wake.
const std = @import("std");
const GdkEventKey = @import("gtk_gui_host_decls.zig").GdkEventKey;

const KEY_BUFFER_SIZE = 64;
const HOST_EVENT_SLOTS = 100;
const SYS_TIMERS = 4;
const KEY_HOST_EVENT_FIRST: c_int = 100; // hal/keys.h
const G_USEC_PER_SEC: i64 = 1000000;

// hal/keys.h's calc_state bits, at their DMCP positions.
const STAT_CLK_WKUP_ENABLE: u32 = 0x00000400;
const STAT_CLK_WKUP_FLAG: u32 = 0x00001000;

const HostEventKind = enum(u8) {
    pc_key_press,
    pc_key_release,
    shift_f,
    shift_g,
    quit,
};

const HostEvent = struct {
    kind: HostEventKind = .pc_key_press,
    keyval: c_uint = 0,
    state: c_uint = 0,
};

// GLib's GMutex and GCond: a pointer or two words, zero before first use.
const GMutex = extern union { p: ?*anyopaque, i: [2]c_uint };
const GCond = extern union { p: ?*anyopaque, i: [2]c_uint };
const GThread = opaque {};

extern fn g_mutex_lock(mutex: *GMutex) void;
extern fn g_mutex_unlock(mutex: *GMutex) void;
extern fn g_cond_broadcast(cond: *GCond) void;
extern fn g_cond_wait(cond: *GCond, mutex: *GMutex) void;
extern fn g_cond_wait_until(cond: *GCond, mutex: *GMutex, end_time: i64) c_int;
extern fn g_get_monotonic_time() i64;
extern fn g_get_real_time() i64;
extern fn g_usleep(microseconds: c_ulong) void;
extern fn g_thread_self() *GThread;

extern var shiftF: bool;
extern var shiftG: bool;
extern fn fnOff(unusedButMandatoryParameter: u16) void;
extern fn inKeyBuffer(byte: u8) u8;
extern fn keyBuffer_pop() void;
extern fn outKeyBuffer(pByte: *u8) u8;
extern fn processKeyCode(key: c_int) void;
extern fn pcKeyHandle(event: *const GdkEventKey, press: bool, busy: bool) void;
extern fn pcKeyInTextEntry() bool;

const BUFFER_SUCCESS: u8 = 1;
const NOPARAM: u16 = 9876;

var keyMutex: GMutex = .{ .p = null }; // guards the buffer, the host events, the key state and the timers
var keyCond: GCond = .{ .p = null }; // signalled on every push
var keyBuffer: [KEY_BUFFER_SIZE]c_int = @splat(0);
var keyCount: usize = 0;
var hostEvents: [HOST_EVENT_SLOTS]HostEvent = @splat(.{});
var nextHostEvent: usize = 0;
var pushedKeyDown: bool = false; // a press was pushed and its release not yet
var scanKey: c_int = 0; // Returned by sys_last_scan: the key of the last press, 0 after a release
var keysFromGui: bool = false; // the main loop runs and the GTK thread pushes the keys; otherwise a script pushes them itself
var quitPending: bool = false; // the window was closed, and the main loop has not yet switched the calculator off
var timerDeadline: [SYS_TIMERS]i64 = @splat(0); // monotonic time in µs, 0 while the timer does not run
var lastMinute: i64 = 0; // the real time minute of the last minute wake
var insertAt: ?usize = null; // while key_pop translates a host event: where the keys it gives go in the buffer
var insertThread: ?*GThread = null;
pub export var calc_state: u32 = 0;

fn st(x: u32) bool {
    return (calc_state & x) != 0;
}

pub export fn keyFromGui(fromGui: bool) callconv(.c) void {
    g_mutex_lock(&keyMutex);
    keysFromGui = fromGui;
    g_mutex_unlock(&keyMutex);
}

fn pushLocked(key: c_int) void {
    if (keyCount == KEY_BUFFER_SIZE) { // a full buffer drops the key, as DMCP does
        return;
    }
    if (insertAt) |at| {
        if (g_thread_self() == insertThread) {
            var i = keyCount;
            while (i > at) : (i -= 1) {
                keyBuffer[i] = keyBuffer[i - 1];
            }
            keyBuffer[at] = key;
            insertAt = at + 1;
        } else {
            keyBuffer[keyCount] = key;
        }
    } else {
        keyBuffer[keyCount] = key;
    }
    keyCount += 1;
    g_cond_broadcast(&keyCond);
}

fn pushHostLocked(kind: HostEventKind, keyval: c_uint, state: c_uint) void {
    hostEvents[nextHostEvent] = .{ .kind = kind, .keyval = keyval, .state = state };
    pushLocked(KEY_HOST_EVENT_FIRST + @as(c_int, @intCast(nextHostEvent)));
    nextHostEvent = (nextHostEvent + 1) % HOST_EVENT_SLOTS;
}

fn popLocked() c_int {
    if (keyCount == 0) {
        return -1;
    }
    const key = keyBuffer[0];
    for (0..keyCount - 1) |i| {
        keyBuffer[i] = keyBuffer[i + 1];
    }
    keyCount -= 1;
    return key;
}

pub export fn keyIsHostEvent(key: c_int) callconv(.c) bool {
    return key >= KEY_HOST_EVENT_FIRST and key < KEY_HOST_EVENT_FIRST + HOST_EVENT_SLOTS;
}

// "00" to "36" is a key and "1" to "6" a softkey, the strings btnPressed and
// btnFnPressed take.
fn keyCodeOf(data: [*:0]const u8) c_int {
    if (data[1] == 0) {
        return @as(c_int, data[0]) - '1' + 38;
    }
    return (@as(c_int, data[0]) - '0') * 10 + @as(c_int, data[1]) - '0' + 1;
}

pub export fn keyPushKey(data: [*:0]const u8, press: bool, button: u8) callconv(.c) void {
    g_mutex_lock(&keyMutex);
    if (press and button == 2) {
        pushHostLocked(.shift_f, 0, 0);
    } else if (press and button == 3) {
        pushHostLocked(.shift_g, 0, 0);
    }
    pushLocked(if (press) keyCodeOf(data) else 0);
    pushedKeyDown = press;
    scanKey = if (press) keyCodeOf(data) else 0;
    g_mutex_unlock(&keyMutex);
}

pub export fn keyPushClick(data: [*:0]const u8, button: u8) callconv(.c) void {
    keyPushKey(data, true, button);
    keyPushKey(data, false, button);
}

pub export fn keyPushPcEvent(event: *const GdkEventKey, press: bool) callconv(.c) void {
    g_mutex_lock(&keyMutex);
    pushHostLocked(if (press) .pc_key_press else .pc_key_release, event.keyval, event.state);
    g_mutex_unlock(&keyMutex);
}

pub export fn keyPushQuit() callconv(.c) void {
    g_mutex_lock(&keyMutex);
    quitPending = true;
    pushHostLocked(.quit, 0, 0);
    g_mutex_unlock(&keyMutex);
}

fn hostEventOf(key: c_int) HostEvent {
    g_mutex_lock(&keyMutex);
    const event = hostEvents[@intCast(key - KEY_HOST_EVENT_FIRST)];
    g_mutex_unlock(&keyMutex);
    return event;
}

fn keyEventOf(event: HostEvent) GdkEventKey {
    var keyEvent = std.mem.zeroes(GdkEventKey);
    keyEvent.keyval = event.keyval;
    keyEvent.state = event.state;
    return keyEvent;
}

// The keys a host event maps to, for the code that pops it while the calculator
// is busy, go in its place at the head of the buffer. A PC key in text entry
// waits whole in the ring buffer for the main loop instead. A quit gives an EXIT,
// which stops the operation, and the main loop takes the quit from quitPending
// once it pops keys again.
fn translateHostEvent(key: c_int) void {
    const event = hostEventOf(key);

    switch (event.kind) {
        .shift_f, .shift_g => {},
        .quit => {
            g_mutex_lock(&keyMutex);
            insertAt = 0;
            insertThread = g_thread_self();
            pushLocked(33);
            pushLocked(0);
            insertAt = null;
            g_mutex_unlock(&keyMutex);
        },
        .pc_key_press, .pc_key_release => {
            if (pcKeyInTextEntry()) {
                _ = inKeyBuffer(@intCast(key));
                return;
            }
            const keyEvent = keyEventOf(event);
            g_mutex_lock(&keyMutex);
            insertAt = 0;
            insertThread = g_thread_self();
            g_mutex_unlock(&keyMutex);
            pcKeyHandle(&keyEvent, event.kind == .pc_key_press, true);
            g_mutex_lock(&keyMutex);
            insertAt = null;
            g_mutex_unlock(&keyMutex);
        },
    }
}

pub export fn keyDispatchHostEvent(key: c_int) callconv(.c) void {
    const event = hostEventOf(key);

    switch (event.kind) {
        .shift_f => {
            shiftF = true;
            shiftG = false;
        },
        .shift_g => {
            shiftF = false;
            shiftG = true;
        },
        .quit => {
            g_mutex_lock(&keyMutex);
            quitPending = false;
            g_mutex_unlock(&keyMutex);
            fnOff(NOPARAM);
        },
        .pc_key_press, .pc_key_release => {
            const keyEvent = keyEventOf(event);
            pcKeyHandle(&keyEvent, event.kind == .pc_key_press, false);
        },
    }
}

pub export fn key_empty() callconv(.c) c_int {
    g_mutex_lock(&keyMutex);
    const empty = keyCount == 0;
    g_mutex_unlock(&keyMutex);
    return @intFromBool(empty);
}

pub export fn key_push(k1: c_int) callconv(.c) c_int {
    g_mutex_lock(&keyMutex);
    pushLocked(k1);
    pushedKeyDown = k1 > 0;
    scanKey = if (k1 > 0 and !keyIsHostEvent(k1)) k1 else 0;
    g_mutex_unlock(&keyMutex);
    return 1;
}

/// The key of the last press in k1, 0 after a release, and 0 in k2, because the
/// simulator keyboard has only one key down at a time.
pub export fn sys_last_scan(k1: *c_int, k2: *c_int) callconv(.c) void {
    g_mutex_lock(&keyMutex);
    k1.* = scanKey;
    g_mutex_unlock(&keyMutex);
    k2.* = 0;
}

pub export fn key_tail() callconv(.c) c_int {
    g_mutex_lock(&keyMutex);
    const key = if (keyCount == 0) -1 else keyBuffer[0];
    g_mutex_unlock(&keyMutex);
    return key;
}

// A quit that an operation took as an EXIT comes back here with a slot of its
// own, so that the ring buffer's refusal of a repeated byte cannot drop it.
pub export fn keyPopForMainLoop() callconv(.c) c_int {
    g_mutex_lock(&keyMutex);
    if (keyCount == 0 and quitPending) {
        pushHostLocked(.quit, 0, 0);
    }
    const key = popLocked();
    g_mutex_unlock(&keyMutex);
    return key;
}

pub export fn key_pop() callconv(.c) c_int {
    while (true) {
        const key = keyPopForMainLoop();
        if (!keyIsHostEvent(key)) {
            return key;
        }
        translateHostEvent(key);
    }
}

pub export fn key_pop_all() callconv(.c) void {
    g_mutex_lock(&keyMutex);
    keyCount = 0;
    g_mutex_unlock(&keyMutex);
}

pub export fn keyDispatchNow() callconv(.c) void {
    var key: u8 = undefined;
    while (true) {
        keyBuffer_pop();
        if (outKeyBuffer(&key) != BUFFER_SUCCESS) {
            return;
        }
        processKeyCode(key);
    }
}

pub export fn wait_for_key_release(tout: c_int) callconv(.c) void {
    g_mutex_lock(&keyMutex);
    const deadline: i64 = if (tout > 0) g_get_monotonic_time() + @as(i64, tout) * 1000 else 0;
    while (keysFromGui and pushedKeyDown) { // a script pushes the release itself, after the press is processed
        if (deadline == 0) {
            g_cond_wait(&keyCond, &keyMutex);
        } else if (g_cond_wait_until(&keyCond, &keyMutex, deadline) == 0) {
            break;
        }
    }
    g_mutex_unlock(&keyMutex);
}

fn realMinute() i64 {
    return @divTrunc(@divTrunc(g_get_real_time(), G_USEC_PER_SEC), 60);
}

pub export fn sys_sleep() callconv(.c) void {
    g_mutex_lock(&keyMutex);
    if (keyCount == 0 and !quitPending) {
        const now = g_get_monotonic_time();
        var until: i64 = 0;
        for (timerDeadline) |deadline| {
            if (deadline != 0 and (until == 0 or deadline < until)) {
                until = deadline;
            }
        }
        if (st(STAT_CLK_WKUP_ENABLE)) {
            const toNextMinute = (realMinute() + 1) * 60 * G_USEC_PER_SEC - g_get_real_time();
            if (until == 0 or now + toNextMinute < until) {
                until = now + toNextMinute;
            }
        }
        if (until == 0) {
            g_cond_wait(&keyCond, &keyMutex);
        } else if (until > now) {
            _ = g_cond_wait_until(&keyCond, &keyMutex, until);
        }
    }

    const now = g_get_monotonic_time();
    for (&timerDeadline) |*deadline| {
        if (deadline.* != 0 and deadline.* <= now) {
            deadline.* = 0;
        }
    }
    g_mutex_unlock(&keyMutex);

    if (st(STAT_CLK_WKUP_ENABLE)) {
        const minute = realMinute();
        if (minute != lastMinute) {
            if (lastMinute != 0) {
                calc_state |= STAT_CLK_WKUP_FLAG;
            }
            lastMinute = minute;
        }
    }
}

pub export fn sys_delay(ms_delay: u32) callconv(.c) void {
    // (gulong)ms_delay * 1000, which wraps where gulong is 32 bits wide
    g_usleep(@as(c_ulong, ms_delay) *% 1000);
}

pub export fn sys_current_ms() callconv(.c) u32 {
    // the conversion to uint32_t keeps the low 32 bits of the millisecond count
    return @truncate(@as(u64, @bitCast(@divTrunc(g_get_monotonic_time(), 1000))));
}

pub export fn sys_timer_start(timer_ix: c_int, ms_value: u32) callconv(.c) void {
    if (timer_ix < 0 or timer_ix >= SYS_TIMERS) {
        return;
    }
    g_mutex_lock(&keyMutex);
    timerDeadline[@intCast(timer_ix)] = g_get_monotonic_time() + @as(i64, ms_value) * 1000;
    g_mutex_unlock(&keyMutex);
}

pub export fn sys_timer_disable(timer_ix: c_int) callconv(.c) void {
    if (timer_ix < 0 or timer_ix >= SYS_TIMERS) {
        return;
    }
    g_mutex_lock(&keyMutex);
    timerDeadline[@intCast(timer_ix)] = 0;
    g_mutex_unlock(&keyMutex);
}

pub export fn reset_auto_off() callconv(.c) void {}

pub export fn get_vbat() callconv(.c) c_int {
    return 3100;
}

pub export fn rtc_wakeup_delay() callconv(.c) void {}
