// SPDX-License-Identifier: GPL-3.0-only
const shortcut_owned = @import("gtk_gui_shortcut.zig");
const events_owned = @import("gtk_gui_events.zig");
const setup_owned = @import("gtk_gui_setup.zig");
const shell_owned = @import("gtk_gui_shell.zig");
const keymap_owned = @import("gtk_gui_keymap.zig");
const label_owned = @import("gtk_gui_label.zig");
const css_owned = @import("gtk_gui_css.zig");
const display_owned = @import("gtk_gui_display.zig");
const keypress_owned = @import("gtk_gui_keypress.zig");
const setup_ui_owned = @import("gtk_gui_setup_ui.zig");
// The ported GTK entry point main() + program globals (was c47-gtk.c via the
// retired gtk_c47_gtk_legacy.c shim), the HP 82240B print-out window whose
// printerWindowByte the HAL object's sendByteIR calls, and hal/keys.c and
// hal/gui.c: the key buffer the GTK thread pushes to, and the calculator thread
// with the calls it hands the GTK thread.
comptime {
    _ = @import("gtk_c47_main.zig");
    _ = @import("gtk_printer_window.zig");
    _ = @import("gtk_keys_runtime.zig");
    _ = @import("gtk_calc_thread.zig");
    _ = events_owned;
    _ = shortcut_owned;
}

const GdkEventKey = @import("gtk_gui_host_decls.zig").GdkEventKey;

// gtk_init(int *argc, char ***argv): GTK removes the options it consumes from
// main's argument vector.
extern fn gtk_init(argc: *c_int, argv: *[*][*:0]u8) void;
extern fn gtk_main() void;
extern fn drawScreen(widget: ?*anyopaque, cr: ?*anyopaque, data: ?*anyopaque) c_int;
// c47-gtk.c global: set for the headless `--writeexportall` lane.
extern var writeExportAll: u8;
// c47.c global: --headless and the menu-dump lanes run with no interface.
extern var headlessMode: bool;
// hal/gui.c: runs a call on the GTK thread and returns when it has finished.
extern fn guiRunSync(func: *const fn (data: ?*anyopaque) callconv(.c) void, data: ?*anyopaque) void;
extern fn gtk_events_pending() c_int;
extern fn gtk_main_iteration() c_int;

fn settleUiModePass() void {
    display_owned.calcModeAimGui();
    while (gtk_events_pending() != 0) {
        _ = gtk_main_iteration();
    }
    display_owned.calcModeNormalGui();
    while (gtk_events_pending() != 0) {
        _ = gtk_main_iteration();
    }
}

pub export fn z47_setupUI_preamble() callconv(.c) void {
    setup_owned.configureWindowLayout();
    setup_owned.setupBackgroundImage();
    setup_owned.setupSoftkeyLabels();
    setup_owned.setupScreenBuffer();
}

pub export fn z47_setupUI_no_keyboard_shell() callconv(.c) void {
    shell_owned.setupShellWindow();
    shell_owned.wireShellEvents();
    shell_owned.setupShellScreen();
}

pub export fn z47_startup_init_ui(argc: *c_int, argv: *[*][*:0]u8) callconv(.c) void {
    gtk_init(argc, argv);
    setupUI();
    // c47-gtk.c guards the settle pass with !headlessMode: with no interface up
    // there is nothing to align and no event loop to pump it through.
    if (!headlessMode) {
        settleUiModePass();
    }
}

pub export fn z47_startup_enter_mainloop() callconv(.c) void {
    gtk_main();
}

pub export fn z47_keyCodeFromGdkKey(gdk_key: u32) callconv(.c) i16 {
    return keymap_owned.keyCodeFromGdkKey(gdk_key);
}

pub export fn z47_is_valid_utf8(s: [*c]const u8, error_offset: [*c]usize) callconv(.c) bool {
    return label_owned.isValidUtf8(s, error_offset);
}

pub export fn z47_prepareCssData() callconv(.c) void {
    css_owned.prepareCssData();
}

pub export fn z47_print_label_bytes(data: [*c]const u8, length: c_int) callconv(.c) void {
    label_owned.printLabelBytes(data, length);
}

pub export fn z47_check_label_consistency(lbl: [*c]const u8, context: [*c]const u8) callconv(.c) bool {
    return label_owned.checkLabelConsistency(lbl, context);
}

pub export fn z47_check_utf_string(widget_name: [*c]const u8, what: [*c]const u8, s: [*c]const u8) callconv(.c) bool {
    return label_owned.checkUtfString(widget_name, what, s);
}

pub export fn z47_labelCaptionTam(key: *const label_owned.calcKey_t, button: ?*anyopaque) callconv(.c) void {
    label_owned.labelCaptionTam(key, button);
}

pub export fn z47_labelCaptionAimFa(key: *const label_owned.calcKey_t, lbl_f: ?*anyopaque) callconv(.c) void {
    label_owned.labelCaptionAimFa(key, lbl_f);
}

pub export fn z47_labelCaptionNormal(key: *const label_owned.calcKey_t, button: ?*anyopaque, lbl_f: ?*anyopaque, lbl_g: ?*anyopaque, lbl_l: ?*anyopaque) callconv(.c) void {
    label_owned.labelCaptionNormal(key, button, lbl_f, lbl_g, lbl_l);
}

// The bezel and the key labels are GTK widgets, so they change on the GTK thread,
// while the calculator thread waits.
fn calcModeNormalGuiNow(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    display_owned.calcModeNormalGui();
}

fn calcModeAimGuiNow(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    display_owned.calcModeAimGui();
}

fn calcModeTamGuiNow(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    display_owned.calcModeTamGui();
}

pub export fn calcModeTamGui() callconv(.c) void {
    if (!headlessMode) {
        guiRunSync(&calcModeTamGuiNow, null);
    }
}

pub export fn hideAllWidgets() callconv(.c) void {
    display_owned.hideAllWidgets();
}

pub export fn calcModeAimGui() callconv(.c) void {
    if (!headlessMode) {
        guiRunSync(&calcModeAimGuiNow, null);
    }
}

pub export fn calcModeNormalGui() callconv(.c) void {
    if (!headlessMode) {
        guiRunSync(&calcModeNormalGuiNow, null);
    }
}

pub export fn moveLabels() callconv(.c) void {
    display_owned.moveLabels();
}

pub export fn debugLabelConsistency(lbl: [*c]const u8, ctx: [*c]const u8, key: ?*const label_owned.calcKey_t, btn: ?*anyopaque, show_btn: bool) callconv(.c) bool {
    return display_owned.debugLabelConsistency(lbl, ctx, key, btn, show_btn);
}

pub export fn z47_labelCaptionAim(key: *const label_owned.calcKey_t, button: ?*anyopaque, lbl_g: ?*anyopaque, lbl_l: ?*anyopaque) callconv(.c) void {
    label_owned.labelCaptionAim(key, button, lbl_g, lbl_l);
}

pub export fn btnClicked_NU(widget: ?*anyopaque, data: ?[*:0]const u8) callconv(.c) void {
    shortcut_owned.btnClickedNU(widget, data);
}

pub export fn sendKey(sent: i16) callconv(.c) void {
    shortcut_owned.sendKey(sent);
}

pub export fn checkNormal(key_nr: i16, item: i16) callconv(.c) bool {
    return shortcut_owned.checkNormal(key_nr, item);
}

pub export fn shortCutCommand(
    widget: ?*anyopaque,
    key: c_int,
    key_code: c_int,
    condition1: bool,
    exit_if_in_nim: bool,
    disable: bool,
    shift: [*:0]const u8,
    key_for_btn_clicked: [*:0]const u8,
    modes: u16,
    required_calc_mode2: i16,
    item_for_run_function: i16,
) callconv(.c) bool {
    return shortcut_owned.shortCutCommand(
        widget,
        key,
        key_code,
        condition1,
        exit_if_in_nim,
        disable,
        shift,
        key_for_btn_clicked,
        modes,
        required_calc_mode2,
        item_for_run_function,
    );
}

pub export fn shortCutFNCommand(
    widget: ?*anyopaque,
    key: c_int,
    key_code: c_int,
    condition1: bool,
    disable: bool,
    shift: [*:0]const u8,
    key_for_btn_clicked: [*:0]const u8,
    modes: u16,
    required_calc_mode2: i16,
    item_for_run_function: i16,
) callconv(.c) bool {
    return shortcut_owned.shortCutFnCommand(
        widget,
        key,
        key_code,
        condition1,
        disable,
        shift,
        key_for_btn_clicked,
        modes,
        required_calc_mode2,
        item_for_run_function,
    );
}

pub export fn setupUI() callconv(.c) void {
    setup_ui_owned.setupUI();
}

pub export fn z47_drawScreen_wrapper(widget: ?*anyopaque, cr: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    // The headless `--writeexportall` lane runs the GTK startup with no visible
    // window; a "draw" can then fire against a not-fully-realized destination and
    // cairo/pixman compositing reads an unmapped region (intermittent SEGV that
    // broke the dist `make-testpgms` packaging step). There is nothing to paint
    // when exporting headlessly, so skip it.
    if (writeExportAll != 0) return 0; // FALSE
    return drawScreen(widget, cr, data);
}
