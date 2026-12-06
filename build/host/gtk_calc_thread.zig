// SPDX-License-Identifier: GPL-3.0-only
//
// The calculator thread and the calls it makes to GTK (c47-gtk/hal/gui.c). GTK
// runs in the main thread only, so a call from the calculator thread is queued
// to the main thread, and the calculator thread waits for it to finish. While it
// waits it changes no calculator state, so the call may take what it needs from
// there.

const GThread = opaque {};
const GMutex = extern union { p: ?*anyopaque, i: [2]c_uint };
const GCond = extern union { p: ?*anyopaque, i: [2]c_uint };
pub const GThreadFunc = *const fn (data: ?*anyopaque) callconv(.c) ?*anyopaque;
const G_SOURCE_REMOVE: c_int = 0;

extern fn g_thread_new(name: [*:0]const u8, func: GThreadFunc, data: ?*anyopaque) ?*GThread;
extern fn g_thread_join(thread: *GThread) ?*anyopaque;
extern fn g_thread_self() *GThread;
extern fn g_mutex_lock(mutex: *GMutex) void;
extern fn g_mutex_unlock(mutex: *GMutex) void;
extern fn g_cond_broadcast(cond: *GCond) void;
extern fn g_cond_wait(cond: *GCond, mutex: *GMutex) void;
// GLib hands the call back to runGuiCall as the pointer it was given.
extern fn g_main_context_invoke(context: ?*anyopaque, function: *const fn (call: *GuiCall) callconv(.c) c_int, data: *GuiCall) void;
extern fn gdk_atom_intern_static_string(name: [*:0]const u8) ?*anyopaque;
extern fn gtk_clipboard_get(selection: ?*anyopaque) ?*anyopaque;
extern fn gtk_clipboard_clear(clipboard: ?*anyopaque) void;
extern fn gtk_clipboard_set_text(clipboard: ?*anyopaque, text: [*:0]const u8, len: c_int) void;

extern var headlessMode: bool;

const GuiCall = struct {
    func: *const fn (data: ?*anyopaque) callconv(.c) void,
    data: ?*anyopaque,
    done: bool,
};

var calcThread: ?*GThread = null;
var guiCallMutex: GMutex = .{ .p = null };
var guiCallCond: GCond = .{ .p = null };

fn runGuiCall(call: *GuiCall) callconv(.c) c_int {
    call.func(call.data);
    g_mutex_lock(&guiCallMutex);
    call.done = true;
    g_cond_broadcast(&guiCallCond);
    g_mutex_unlock(&guiCallMutex);
    return G_SOURCE_REMOVE;
}

pub export fn guiStartCalcThread(threadMain: GThreadFunc, data: ?*anyopaque) callconv(.c) void {
    calcThread = g_thread_new("calculator", threadMain, data);
}

pub export fn guiJoinCalcThread() callconv(.c) void {
    if (calcThread) |thread| {
        _ = g_thread_join(thread);
        calcThread = null;
    }
}

/// True on the calculator thread while GTK runs in the main thread.
pub export fn guiOnCalcThread() callconv(.c) bool {
    return calcThread != null and g_thread_self() == calcThread.?;
}

/// Runs func on the GTK thread and returns when it has finished. Called on the
/// GTK thread, or with no calculator thread, it runs func at once.
pub export fn guiRunSync(func: *const fn (data: ?*anyopaque) callconv(.c) void, data: ?*anyopaque) callconv(.c) void {
    if (!guiOnCalcThread()) {
        func(data);
        return;
    }
    var call: GuiCall = .{ .func = func, .data = data, .done = false };
    g_main_context_invoke(null, &runGuiCall, &call);
    g_mutex_lock(&guiCallMutex);
    while (!call.done) {
        g_cond_wait(&guiCallCond, &guiCallMutex);
    }
    g_mutex_unlock(&guiCallMutex);
}

// The text guiSetClipboardText hands the GTK thread. The calculator thread waits
// in guiRunSync until the GTK thread has taken it.
var clipboardText: [*:0]const u8 = "";

fn setClipboardText(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    const clipboard = gtk_clipboard_get(gdk_atom_intern_static_string("CLIPBOARD"));
    gtk_clipboard_clear(clipboard);
    gtk_clipboard_set_text(clipboard, "", 0); //JM FOUND TIP TO PROPERLY CLEAR CLIPBOARD
    gtk_clipboard_set_text(clipboard, clipboardText, -1);
}

/// Puts text on the PC clipboard.
pub export fn guiSetClipboardText(text: [*:0]const u8) callconv(.c) void {
    if (headlessMode) {
        return;
    }
    clipboardText = text;
    guiRunSync(&setClipboardText, null);
}
