// SPDX-License-Identifier: GPL-3.0-only
const shortcut_owned = @import("gtk_gui_shortcut.zig");
const keypress_owned = @import("gtk_gui_keypress.zig");
const printer_window = @import("gtk_printer_window.zig");

const calcKey_t = extern struct {
    keyId: i16,
    primary: i16,
    fShifted: i16,
    gShifted: i16,
    keyLblAim: i16,
    primaryAim: i16,
    fShiftedAim: i16,
    gShiftedAim: i16,
    primaryTam: i16,
};

const tamState_t = extern struct {
    mode: u16,
    function: i16,
    alpha: bool,
    currentOperation: i16,
    dot: bool,
    indirect: bool,
    digitsSoFar: i16,
    value0: i16,
    value: i16,
    min: i16,
    max: i16,
    key: i16,
    keyAlpha: bool,
    keyDot: bool,
    keyIndirect: bool,
    keyInputFinished: bool,
};

const GdkEventKey = @import("gtk_gui_host_decls.zig").GdkEventKey;

// The leading fields of GdkEventButton, as far as button: the mouse handlers read
// the event through GTK's pointer and never copy it.
const GdkEventButton = extern struct {
    type: c_int,
    window: ?*anyopaque,
    send_event: i8,
    time: u32,
    x: f64,
    y: f64,
    axes: ?*f64,
    state: c_uint,
    button: c_uint,
};
const GDK_DOUBLE_BUTTON_PRESS: c_int = 5;
const GDK_TRIPLE_BUTTON_PRESS: c_int = 6;

const KEY_fg: i16 = 1893;
const ITM_SHIFTf: i16 = 1731;
const ITM_SHIFTg: i16 = 1732;
const FLAG_USER: u16 = 0x8014;

const GDK_KEY_Shift_L: u32 = 65505;
const GDK_KEY_Shift_R: u32 = 65506;
const GDK_KEY_Control_L: u32 = 65507;
const GDK_KEY_Control_R: u32 = 65508;
const GDK_KEY_Alt_R: u32 = 65514;
const GDK_KEY_F1: u32 = 65470;
const GDK_KEY_F2: u32 = 65471;
const GDK_KEY_F3: u32 = 65472;
const GDK_KEY_F4: u32 = 65473;
const GDK_KEY_F5: u32 = 65474;
const GDK_KEY_F6: u32 = 65475;
const GDK_KEY_P: u32 = 80;
const GDK_KEY_p: u32 = 112;
const GDK_CONTROL_MASK: u32 = 1 << 2;

// The key state the press handler keeps, which the release reads.
const kp = keypress_owned;

pub var previousEventStateR: u32 = 0;
pub var previousEventKeyR: u32 = 0;

extern var shiftF: bool;
extern var shiftG: bool;
extern var forceFf: bool;
extern var tam: tamState_t;
extern var kbd_usr: [37]calcKey_t;
extern fn getSystemFlag(flag: i32) bool;
extern var doRefreshSoftMenu: bool;
extern fn refreshStatusBar() void;
extern fn refreshScreen(source: u16) void;
extern fn showShiftState() void;
extern fn gtk_widget_queue_draw(widget: ?*anyopaque) void;
extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn exit(code: c_int) noreturn;
extern fn keyPushKey(data: [*:0]const u8, press: bool, button: u8) void;
extern fn keyPushPcEvent(event: *const GdkEventKey, press: bool) void;
extern fn keyPushQuit() void;

// A mouse press on a key goes to the key buffer, with the f shift for the middle
// button and the g shift for the right one. GTK repeats the press of a double or
// triple click, and the repeat is not a press of its own.
pub fn guiKeyPressed(widget: ?*anyopaque, event: *const GdkEventButton, data: [*:0]const u8) callconv(.c) c_int {
    _ = widget;
    if (event.type != GDK_DOUBLE_BUTTON_PRESS and event.type != GDK_TRIPLE_BUTTON_PRESS) {
        keyPushKey(data, true, @truncate(event.button));
    }
    return 0; // Let GTK continue event processing
}

pub fn guiKeyReleased(widget: ?*anyopaque, event: *const GdkEventButton, data: [*:0]const u8) callconv(.c) c_int {
    _ = widget;
    _ = event;
    keyPushKey(data, false, 1);
    return 0; // Let GTK continue event processing
}

// A PC key event goes to the key buffer as a host event. The main loop processes
// it with pcKeyHandle(), and code that pops it while the calculator is busy takes
// the calculator keys it maps to in CM_NORMAL.
pub fn keyReleased(widget: ?*anyopaque, event: *const GdkEventKey, data: ?*anyopaque) callconv(.c) c_int {
    _ = widget;
    _ = data;
    keyPushPcEvent(event, false);
    return 0;
}

// The press twin of keyReleased. Ctrl+P is a window of the simulator only, and is
// shown or hidden here on the GTK thread.
pub fn keyPressed(widget: ?*anyopaque, event: *const GdkEventKey, data: ?*anyopaque) callconv(.c) c_int {
    _ = widget;
    _ = data;
    if ((event.state & GDK_CONTROL_MASK) != 0 and (event.keyval == GDK_KEY_p or event.keyval == GDK_KEY_P)) {
        // Ctrl+P is taken from the event state, not from CTRL_State: the print-out
        // window takes the focus, so a Control press often goes to it and
        // CTRL_State stays 0
        _ = printf("key pressed: CTRL+p Print-out window\n");
        printer_window.printerWindowToggle();
    }
    keyPushPcEvent(event, true);
    return 0;
}

// Processes a PC keyboard event on the calculator thread. With busy set, code that
// runs pops the event: the calculator keys the event maps to in CM_NORMAL go to
// the key buffer, and nothing else acts.
pub export fn pcKeyHandle(event: *const GdkEventKey, press: bool, busy: bool) callconv(.c) void {
    var keyEvent = event.*;
    shortcut_owned.pcKeyBusy = busy;
    if (press) {
        _ = keypress_owned.keyPressedCImpl(null, &keyEvent, null);
    } else {
        _ = keyReleasedNow(null, &keyEvent);
    }
    shortcut_owned.pcKeyBusy = false;
}

fn keyReleasedNow(widget: ?*anyopaque, event: *const GdkEventKey) c_int {
    if (kp.event_keyval == event.keyval + kp.CTRL_State) {
        kp.event_keyval = 99999999;
    }

    // C47SpecialKey_Ctrl_Released and C47SpecialKey_AltGr_Released test the state
    // against 0b00000, so neither is ever true and both branches are omitted.

    const standard_keys = shortcut_owned.currentStdKeyboard();
    const busy = shortcut_owned.pcKeyBusy;

    switch (event.keyval) {
        GDK_KEY_Shift_L, GDK_KEY_Shift_R => {
            kp.event_command_shift = 0;
            if (kp.SHIFT_State != 0) { // f-shift activated on the release of the shift key, to allow for standard PC shifted chars
                if (forceFf and !busy) { // --ff: the PC shift key steps none, f, g, none, so a second press reaches g as the single fg key does
                    if (!shiftF and !shiftG) {
                        shiftF = true;
                    } else if (shiftF) {
                        shiftF = false;
                        shiftG = true;
                    } else {
                        shiftG = false;
                    }
                    refreshStatusBar();
                    showShiftState();
                } else if (shortcut_owned.checkNormal(0, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "00") else if (shortcut_owned.checkNormal(10, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "10") else if (shortcut_owned.checkNormal(11, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "11") else if (shortcut_owned.checkNormal(0, ITM_SHIFTf)) shortcut_owned.pcKeyClicked(widget, "00") else if (shortcut_owned.checkNormal(10, ITM_SHIFTf)) shortcut_owned.pcKeyClicked(widget, "10") else if (shortcut_owned.checkNormal(11, ITM_SHIFTf)) shortcut_owned.pcKeyClicked(widget, "11") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[10].primary else standard_keys[10].primary) == ITM_SHIFTf) shortcut_owned.pcKeyClicked(widget, "10") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[0].primary else standard_keys[0].primary) == KEY_fg) shortcut_owned.pcKeyClicked(widget, "00") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[10].primary else standard_keys[10].primary) == KEY_fg) shortcut_owned.pcKeyClicked(widget, "10") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[11].primary else standard_keys[11].primary) == KEY_fg) shortcut_owned.pcKeyClicked(widget, "11") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[27].primary else standard_keys[27].primary) == KEY_fg) shortcut_owned.pcKeyClicked(widget, "27") else if (!busy) {
                    shiftF = !shiftF;
                    shiftG = false;
                    refreshStatusBar();
                    showShiftState();
                }
            } else {
                // A previous key consumed the physical Shift modifier.
                // Repaint the softmenu using the restored alphaCase.
                doRefreshSoftMenu = true;
                refreshScreen(117);
            }
            kp.SHIFT_State = 0;
        },

        GDK_KEY_Control_L, GDK_KEY_Control_R => {
            if (kp.CTRL_State != 0 and !kp.ctrlUsed) {
                if (shortcut_owned.checkNormal(0, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "00") else if (shortcut_owned.checkNormal(10, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "10") else if (shortcut_owned.checkNormal(11, KEY_fg)) shortcut_owned.pcKeyClicked(widget, "11") else if (shortcut_owned.checkNormal(0, ITM_SHIFTg)) shortcut_owned.pcKeyClicked(widget, "00") else if (shortcut_owned.checkNormal(10, ITM_SHIFTg)) shortcut_owned.pcKeyClicked(widget, "10") else if (shortcut_owned.checkNormal(11, ITM_SHIFTg)) shortcut_owned.pcKeyClicked(widget, "11") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[11].primary else standard_keys[11].primary) == ITM_SHIFTg) shortcut_owned.pcKeyClicked(widget, "11") else if ((if (getSystemFlag(FLAG_USER)) kbd_usr[27].primary else standard_keys[27].primary) == KEY_fg) { // one key steps none, f, g, none
                    const noShift = !shiftF and !shiftG;
                    shortcut_owned.pcKeyClicked(widget, "27");
                    if (noShift) {
                        shortcut_owned.pcKeyClicked(widget, "27");
                    }
                } else if (!busy) {
                    shiftF = false;
                    shiftG = !shiftG;
                    refreshStatusBar();
                    showShiftState();
                }
            }
            kp.CTRL_State = 0;
            kp.ctrlUsed = false;
            kp.event_keyval = 99999999;
        },

        GDK_KEY_F1 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "1"),
        GDK_KEY_F2 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "2"),
        GDK_KEY_F3 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "3"),
        GDK_KEY_F4 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "4"),
        GDK_KEY_F5 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "5"),
        GDK_KEY_F6 => if (shortcut_owned.isLabelText() or tam.mode == 0 or shortcut_owned.alphaArrowsOffAndUpDn()) shortcut_owned.btnFnClickedR(widget, "6"),
        else => {},
    }

    if (event.keyval != GDK_KEY_Shift_L and event.keyval != GDK_KEY_Shift_R) {
        kp.SHIFT_State = 0;
    }

    previousEventStateR = event.state;
    previousEventKeyR = event.keyval;
    return 0;
}

// Closing the window switches the calculator off: the main loop takes the
// request, and the simulator saves and closes when the main loop ends. A script
// run saves nothing, and a second close leaves at once.
var quitPushed: bool = false;
pub fn deleteCalc(widget: ?*anyopaque, event: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    _ = widget;
    _ = event;
    _ = data;
    if (scriptingActive or quitPushed) {
        exit(0);
    }
    quitPushed = true;
    keyPushQuit();
    return 1;
}

// Set by the T47 DSL while a script runs.
pub export var scriptingActive: bool = false;

const GDK_KEY_PRESS: c_int = 8;
const GDK_KEY_RELEASE: c_int = 9;
const GDK_CURRENT_TIME: u32 = 0;

// The key scriptInjectGtkKey hands the GTK thread, which guiRunSync waits for,
// and whether the window received it.
const ScriptKey = struct {
    keyval: u32,
    injected: c_int,
};
var scriptKey: ScriptKey = .{ .keyval = 0, .injected = 0 };

extern var frmCalc: ?*anyopaque;
extern fn gtk_widget_get_realized(widget: ?*anyopaque) c_int;
extern fn gtk_widget_get_window(widget: ?*anyopaque) ?*anyopaque;
extern fn gtk_widget_has_focus(widget: ?*anyopaque) c_int;
extern fn gtk_widget_grab_focus(widget: ?*anyopaque) void;
extern fn gtk_events_pending() c_int;
extern fn gtk_main_iteration() c_int;
extern fn gdk_window_get_display(window: ?*anyopaque) ?*anyopaque;
extern fn gdk_display_get_default_seat(display: ?*anyopaque) ?*anyopaque;
extern fn gdk_seat_get_keyboard(seat: ?*anyopaque) ?*anyopaque;
extern fn g_object_ref(object: ?*anyopaque) ?*anyopaque;
// GdkEvent is a union whose key member starts it, so the events are bound as
// that member. gdk_event_new sets every field to 0.
extern fn gdk_event_new(event_type: c_int) ?*GdkEventKey;
extern fn gdk_event_set_device(event: *GdkEventKey, device: ?*anyopaque) void;
extern fn gdk_event_put(event: *const GdkEventKey) void;
extern fn gdk_event_free(event: *GdkEventKey) void;
extern fn guiRunSync(func: *const fn (data: ?*anyopaque) callconv(.c) void, data: ?*anyopaque) void;
extern fn keyDispatchNow() void;

// Fills a new key event the way a press on the window would: the window, sent,
// at the current time, no modifier, the key. The other fields stay 0.
fn fillScriptKeyEvent(key: *GdkEventKey, window: ?*anyopaque, keyval: u32) void {
    key.window = g_object_ref(window);
    key.send_event = 1;
    key.time = GDK_CURRENT_TIME;
    key.state = 0;
    key.keyval = keyval;
}

// Puts a press and a release of the key to the window, on the GTK thread, and
// has GTK deliver them: keyPressed and keyReleased push them to the key buffer.
fn injectGtkKey(data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const keyval = scriptKey.keyval;
    scriptKey.injected = 0;
    if (frmCalc == null or gtk_widget_get_realized(frmCalc) == 0) {
        return;
    }

    const window = gtk_widget_get_window(frmCalc) orelse return;

    if (gtk_widget_has_focus(frmCalc) == 0) {
        gtk_widget_grab_focus(frmCalc);
    }

    const display = gdk_window_get_display(window);
    const seat = if (display != null) gdk_display_get_default_seat(display) else null;
    const keyboard = if (seat != null) gdk_seat_get_keyboard(seat) else null;
    const press_event = gdk_event_new(GDK_KEY_PRESS);
    const release_event = gdk_event_new(GDK_KEY_RELEASE);
    const press = press_event orelse {
        if (release_event) |release| gdk_event_free(release);
        return;
    };
    const release = release_event orelse {
        gdk_event_free(press);
        return;
    };

    fillScriptKeyEvent(press, window, keyval);
    fillScriptKeyEvent(release, window, keyval);

    if (keyboard != null) {
        gdk_event_set_device(press, keyboard);
        gdk_event_set_device(release, keyboard);
    }
    gdk_event_put(press);
    gdk_event_put(release);
    gdk_event_free(press);
    gdk_event_free(release);

    while (gtk_events_pending() != 0) {
        _ = gtk_main_iteration();
    }
    scriptKey.injected = 1;
}

// A key press of the T47 DSL with the window up. The script is the main loop
// that empties the key buffer.
pub export fn scriptInjectGtkKey(keyval: u32) callconv(.c) c_int {
    scriptKey = .{ .keyval = keyval, .injected = 0 };
    guiRunSync(&injectGtkKey, null);
    keyDispatchNow();
    return scriptKey.injected;
}

// Headless twin of scriptInjectGtkKey: no window to receive an event, so the
// key goes to the key buffer directly. The key handlers read keyval and state
// only, and the release clears event_keyval and SHIFT_State. The script is the
// main loop that empties the buffer.
pub export fn scriptInjectKeyHeadless(keyval: u32) callconv(.c) c_int {
    const keyEvent: GdkEventKey = .{ .type = 0, .window = null, .send_event = 0, .time = 0, .state = 0, .keyval = keyval };
    keyPushPcEvent(&keyEvent, true);
    keyDispatchNow();
    keyPushPcEvent(&keyEvent, false);
    keyDispatchNow();
    return 1;
}

pub fn onConfigureEvent(widget: ?*anyopaque, event: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    _ = event;
    _ = data;

    gtk_widget_queue_draw(widget);
    return 0;
}
