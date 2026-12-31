// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors

//! Zig port of src/c47-gtk/hal/martelWindow.c: the Martel print-out window of the
//! simulator. It decodes the bytes of the printer set to the Martel model as a Martel
//! MCP8850B or MCP7850B prints them, on paper of 384 dots. The buttons are those of the
//! HP 82240 print-out window. sendByteIR() sends the bytes here instead of to that window
//! while the Martel model is selected; the window opens at the first bytes, when the
//! Martel model is selected, and when printing is turned on with it.
//!
//! The bytes are those print.zig sends to the Martel printer:
//!   ESC 0 '!' n sets the print mode; the mode is taken and has no effect here, as
//!   print.zig always prints in the default mode;
//!   ESC 0 '*' m n1 n2 and n1 + 256 n2 columns: a bit image. With m 32 or 33 a column is
//!   3 bytes, 24 dots, the most significant bit at the top, as printLcd() and
//!   printGraphic24() send it; with another m a column is 1 byte, and each of its dots is
//!   3 dots high;
//!   ESC n, n 1 to 166: n columns of HP 82240 graphics, bit 0 at the top; ESC 250 to 255
//!   set and clear underline and expanded, as on the HP 82240;
//!   a character 32 to 255 of the HP 82240 font, in a cell of 16 dots; '\n' ends the line.
//!   0x04 prints as the character 1/4, as the Martel prints it.
//! A print line is 24 dots high. An HP 82240 dot is 2 x 2 dots, so a character of 7 HP
//! 82240 columns and its spacing fill a cell of 16 dots: 24 characters a line. The cell
//! size and the place of the HP 82240 dots in the line follow from the bytes and the
//! 384-dot line; they are not measured on a Martel printer.

const std = @import("std");
const opts = @import("host_gtk_options");
const gtk_decls = @import("gtk_gui_host_decls.zig");
// The other print-out window declares the GTK calls and the helpers the two share.
const printer_window = @import("gtk_printer_window.zig");

const GtkWidget = gtk_decls.GtkWidget;
const GdkRectangle = gtk_decls.GdkRectangle;
const CairoContext = printer_window.CairoContext;
const CairoSurface = printer_window.CairoSurface;
const TRUE = printer_window.TRUE;
const FALSE = printer_window.FALSE;

const ir_printing = opts.ir_printing;

const paper_dots = 384; // dots of a paper line
const line_rows = 24; // dot rows of a print line
const cell_dots = 16; // dots of a character cell
const hp_dot = 2; // dots of an HP 82240 dot, in each direction
const hp_top = 4; // dot row of the top of an HP 82240 line in a print line
const max_rows = 200000; // dot rows kept; the oldest lines go first
const margin = 8; // pixels of white paper around the print-out in the window
const quarter = 0xf7; // the HP 82240 code of the character 1/4
const min_scale = 0.5; // screen pixels per dot in the narrowest window
const default_width = 166 * 2 + 2 * margin + 24; // that of the HP 82240 print-out window

const CAIRO_FILTER_GOOD: c_int = 1;
const GTK_POLICY_ALWAYS: c_int = 0;

const Row = [paper_dots]bool; // true for a dark dot

const State = enum {
    text,
    escape,
    command, // after ESC 0
    mode, // after ESC 0 '!'
    image_m, // after ESC 0 '*'
    image_n1,
    image_n2,
    image_data,
    hp_graphics, // after ESC n
};

const gpa = std.heap.c_allocator;

var state: State = .text;
var paper: std.ArrayList(Row) = .empty; // the ended lines, one entry per dot row
var line: [line_rows]Row = @splat(@splat(false)); // the line being printed
var column: usize = 0; // the next dot of the line
var line_used = false;
var image_mode: u8 = 0;
var image_columns: u16 = 0; // bit image columns still to come
var column_data: [3]u8 = undefined;
var byte_count: usize = 0; // bytes of column_data received
var hp_graphics: u8 = 0; // HP 82240 graphics columns still to come
var expanded = false;
var underlined = false;
var text: std.ArrayList(u8) = .empty; // UTF-8 characters of the print-out, graphic data excluded

var window: ?*GtkWidget = null;
var drawing: ?*GtkWidget = null;
var scrolled: ?*GtkWidget = null;
var scale: f64 = 1.0; // screen pixels per dot: the paper fills the width of the window
// x, y: offset from the calculator window; width, height: size. Width is 0 until the
// window was hidden once.
var geometry: GdkRectangle = .{ .x = 0, .y = 0, .width = 0, .height = 0 };

extern var headlessMode: bool;
extern fn gtk_window_set_transient_for(window: ?*GtkWidget, parent: ?*GtkWidget) void;

fn paperRows() usize {
    return paper.items.len + @as(usize, if (line_used) line_rows else 0);
}

fn resizeDrawing() void {
    if (drawing == null) return;
    const height = @as(f64, @floatFromInt(paperRows())) * scale;
    gtk_decls.gtk_widget_set_size_request(drawing, @as(c_int, paper_dots * min_scale) + 2 * margin, @as(c_int, @trunc(height)) + 2 * margin);
    printer_window.gtk_widget_queue_draw(drawing);
}

fn endLine() void {
    if (paper.items.len + line_rows > max_rows) {
        paper.replaceRangeAssumeCapacity(0, paper.items.len + line_rows - max_rows, &.{});
    }
    paper.appendSlice(gpa, &line) catch @panic("Martel print-out: out of memory");
    line = @splat(@splat(false));
    column = 0;
    line_used = false;
    resizeDrawing();
    _ = printer_window.g_idle_add(scrollToEnd, null);
}

fn scrollToEnd(data: ?*anyopaque) callconv(.c) c_int {
    _ = data;
    printer_window.scrollToEnd(scrolled);
    return printer_window.G_SOURCE_REMOVE;
}

// A column or a character that does not fit goes to the next line.
fn makeRoom(width: usize) void {
    if (column + width > paper_dots) {
        endLine();
    }
    line_used = true;
}

// A column of HP 82240 graphics, bit 0 at the top.
fn hpColumn(dots: u8) void {
    const width: usize = if (expanded) 2 * hp_dot else hp_dot;

    makeRoom(width);
    for (0..8) |bit| {
        if ((dots >> @intCast(bit)) & 1 == 0) continue;
        for (line[hp_top + bit * hp_dot ..][0..hp_dot]) |*row| {
            @memset(row[column..][0..width], true);
        }
    }
    column += width;
}

fn character(c: u8) void {
    const spacing: u8 = if (underlined) 0x80 else 0x00;
    const cell: usize = if (expanded) 2 * cell_dots else cell_dots;

    printer_window.appendCharacter(&text, c);
    makeRoom(cell);
    const end = column + cell;
    hpColumn(spacing);
    for (printer_window.glyph(c)) |dots| {
        hpColumn(dots | spacing);
    }
    while (column < end) {
        hpColumn(spacing);
    }
}

// The bytes of a bit image column for the current image mode.
fn imageColumnBytes() usize {
    return if (image_mode == 32 or image_mode == 33) 3 else 1;
}

// A bit image column, the most significant bit at the top.
fn imageColumn() void {
    makeRoom(1);
    const bytes = imageColumnBytes();
    const dot_rows = 3 / bytes; // rows of a dot: the 8 dots of a one-byte column fill the line too
    for (&line, 0..) |*row, y| {
        const dot = y / dot_rows;
        const shift: u3 = @intCast(7 - dot % 8);
        if ((column_data[dot / 8] >> shift) & 1 != 0) {
            row[column] = true;
        }
    }
    column += 1;
}

// Decodes one byte of the Martel byte stream.
fn martelByte(c: u8) void {
    switch (state) {
        .text => switch (c) {
            27 => state = .escape,
            '\n' => {
                text.append(gpa, '\n') catch {};
                endLine();
            },
            0x04 => character(quarter),
            ' '...255 => character(c),
            else => {},
        },
        .escape => {
            state = .text;
            switch (c) {
                0 => state = .command,
                1...166 => {
                    hp_graphics = c;
                    state = .hp_graphics;
                },
                250 => underlined = false,
                251 => underlined = true,
                252 => expanded = false,
                253 => expanded = true,
                255 => { // reset
                    expanded = false;
                    underlined = false;
                },
                else => {},
            }
        },
        .command => state = switch (c) {
            '!' => .mode,
            '*' => .image_m,
            else => .text,
        },
        .mode => state = .text,
        .image_m => {
            image_mode = c;
            state = .image_n1;
        },
        .image_n1 => {
            image_columns = c;
            state = .image_n2;
        },
        .image_n2 => {
            image_columns += @as(u16, c) * 256;
            byte_count = 0;
            state = if (image_columns > 0) .image_data else .text;
        },
        .image_data => {
            column_data[byte_count] = c;
            byte_count += 1;
            if (byte_count < imageColumnBytes()) return;
            byte_count = 0;
            imageColumn();
            image_columns -= 1;
            if (image_columns == 0) {
                state = .text;
            }
        },
        .hp_graphics => {
            hpColumn(c);
            hp_graphics -= 1;
            if (hp_graphics == 0) {
                state = .text;
            }
        },
    }
}

// The print-out as an image of one pixel a dot, with the line not ended yet.
fn paperImage(border: usize) ?*CairoSurface {
    const row_count = paperRows();
    const width = paper_dots + 2 * border;
    const height = row_count + 2 * border;
    const surface = printer_window.cairo_image_surface_create(printer_window.CAIRO_FORMAT_RGB24, @intCast(width), @intCast(height));

    printer_window.cairo_surface_flush(surface);
    // A print-out of no rows, or taller than cairo's largest image, has no data to write.
    const data = printer_window.cairo_image_surface_get_data(surface) orelse return surface;
    const stride: usize = @intCast(printer_window.cairo_image_surface_get_stride(surface));
    for (0..height) |y| {
        // An RGB24 pixel is one native-order u32.
        const pixels = std.mem.bytesAsSlice(u32, (data + y * stride)[0 .. width * 4]);
        @memset(pixels, 0xFFFFFF);
        if (y < border or y - border >= row_count) continue;
        const row = y - border;
        const dots = if (row < paper.items.len) &paper.items[row] else &line[row - paper.items.len];
        for (dots, pixels[border..][0..paper_dots]) |dark, *pixel| {
            if (dark) pixel.* = 0x000000;
        }
    }
    printer_window.cairo_surface_mark_dirty(surface);
    return surface;
}

fn pngImage() ?*CairoSurface {
    return paperImage(0);
}

// The paper centred in the window, scale screen pixels a dot.
fn drawPaper(widget: ?*GtkWidget, cr: ?*CairoContext, data: ?*anyopaque) callconv(.c) c_int {
    _ = data;
    const surface = paperImage(0);
    defer printer_window.cairo_surface_destroy(surface);
    const allocated_width: f64 = @floatFromInt(printer_window.gtk_widget_get_allocated_width(widget));

    printer_window.cairo_set_source_rgb(cr, 1.0, 1.0, 1.0);
    printer_window.cairo_paint(cr);
    printer_window.cairo_translate(cr, (allocated_width - paper_dots * scale) / 2, margin);
    printer_window.cairo_scale(cr, scale, scale);
    printer_window.cairo_set_source_surface(cr, surface, 0, 0);
    printer_window.cairo_pattern_set_filter(printer_window.cairo_get_source(cr), if (scale == @trunc(scale)) printer_window.CAIRO_FILTER_NEAREST else CAIRO_FILTER_GOOD);
    printer_window.cairo_paint(cr);
    return FALSE;
}

fn resizeDrawingIdle(data: ?*anyopaque) callconv(.c) c_int {
    _ = data;
    resizeDrawing();
    return printer_window.G_SOURCE_REMOVE;
}

// The paper follows the window width.
fn drawingAllocated(widget: ?*GtkWidget, allocation: *const GdkRectangle, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    const width: f64 = @floatFromInt(allocation.width - 2 * margin);
    const fitted = @max(width / paper_dots, min_scale);
    if (fitted != scale) {
        scale = fitted;
        _ = printer_window.g_idle_add(resizeDrawingIdle, null); // the height of the drawing follows the scale; it is not changed inside the allocation
    }
}

fn save(widget: ?*GtkWidget, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    printer_window.savePng(window, "Martel", "martel.png", &pngImage);
}

// The line in progress and the state of the decoder stay, so a print that arrives goes on.
fn clear(widget: ?*GtkWidget, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    paper.clearRetainingCapacity();
    text.clearRetainingCapacity();
    resizeDrawing();
}

fn advance(widget: ?*GtkWidget, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    martelByte('\n');
}

fn copyText(widget: ?*GtkWidget, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    const clipboard = printer_window.gtk_clipboard_get(printer_window.GDK_SELECTION_CLIPBOARD);
    printer_window.gtk_clipboard_set_text(clipboard, text.items.ptr, @intCast(text.items.len));
}

fn copyImage(widget: ?*GtkWidget, data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = data;
    printer_window.copySurface(paperImage(margin));
}

// Keeps the offset from the calculator window and the size. On Wayland the offset is 0.
fn saveGeometry() void {
    var calc_x: c_int = 0;
    var calc_y: c_int = 0;

    printer_window.gtk_window_get_position(printer_window.frmCalc, &calc_x, &calc_y);
    printer_window.gtk_window_get_position(window, &geometry.x, &geometry.y);
    geometry.x -= calc_x;
    geometry.y -= calc_y;
    printer_window.gtk_window_get_size(window, &geometry.width, &geometry.height);
}

// At the saved offset from the calculator window, or to the right of the calculator
// window before the first hide.
fn placeWindow() void {
    var calc_x: c_int = 0;
    var calc_y: c_int = 0;

    printer_window.gtk_window_get_position(printer_window.frmCalc, &calc_x, &calc_y);
    if (geometry.width > 0) {
        printer_window.gtk_window_move(window, calc_x + geometry.x, calc_y + geometry.y);
        printer_window.gtk_window_resize(window, geometry.width, geometry.height);
    } else {
        var calc_width: c_int = 0;
        var calc_height: c_int = 0;
        printer_window.gtk_window_get_size(printer_window.frmCalc, &calc_width, &calc_height);
        printer_window.gtk_window_move(window, calc_x + calc_width + margin, calc_y);
    }
}

// Hides the window and hands the keyboard focus back to the calculator window.
fn hide() void {
    saveGeometry();
    printer_window.gtk_widget_hide(window);
    printer_window.gtk_window_present_with_time(printer_window.frmCalc, printer_window.gtk_get_current_event_time());
}

fn keyPressed(widget: ?*GtkWidget, event: *const gtk_decls.GdkEventKey, data: ?*anyopaque) callconv(.c) c_int {
    _ = data;
    if ((event.state & printer_window.GDK_CONTROL_MASK) != 0) {
        switch (event.keyval) {
            printer_window.GDK_KEY_a, printer_window.GDK_KEY_A => advance(widget, null),
            printer_window.GDK_KEY_c, printer_window.GDK_KEY_C => copyText(widget, null),
            printer_window.GDK_KEY_i, printer_window.GDK_KEY_I => copyImage(widget, null),
            printer_window.GDK_KEY_l, printer_window.GDK_KEY_L => clear(widget, null),
            printer_window.GDK_KEY_w, printer_window.GDK_KEY_W => hide(),
            else => return FALSE,
        }
        return TRUE;
    }
    if (event.keyval == printer_window.GDK_KEY_Escape) {
        hide();
        return TRUE;
    }
    return FALSE;
}

// Closing the window hides it; the print-out is kept.
fn deleted(widget: ?*GtkWidget, event: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    _ = event;
    _ = data;
    saveGeometry();
    printer_window.gtk_widget_hide(widget);
    return TRUE;
}

fn createWindow() void {
    var calc_width: c_int = 0;
    var calc_height: c_int = 0;
    const connect = printer_window.connect;
    const addButton = printer_window.addButton;
    const gtk_box_pack_start = printer_window.gtk_box_pack_start;

    window = gtk_decls.gtk_window_new(printer_window.GTK_WINDOW_TOPLEVEL);
    gtk_decls.gtk_window_set_title(window, "Martel print-out");
    gtk_window_set_transient_for(window, printer_window.frmCalc);
    printer_window.gtk_window_get_size(printer_window.frmCalc, &calc_width, &calc_height);
    gtk_decls.gtk_window_set_default_size(window, default_width, calc_height); // as high as the calculator window
    connect(window, "delete-event", &deleted);
    connect(window, "key-press-event", &keyPressed);

    const box = printer_window.gtk_box_new(printer_window.GTK_ORIENTATION_VERTICAL, 4);
    gtk_decls.gtk_container_add(window, box);

    const buttons = printer_window.gtk_box_new(printer_window.GTK_ORIENTATION_HORIZONTAL, 4);
    printer_window.gtk_container_set_border_width(buttons, 4);
    addButton(buttons, "Advance", "Advance the paper by one line (Ctrl+A)", &advance);
    addButton(buttons, "Clear", "Clear the print-out (Ctrl+L)", &clear);
    addButton(buttons, "Copy text", "Copy the printed characters to the clipboard (Ctrl+C). Glyphs sent as graphic data are not included.", &copyText);
    addButton(buttons, "Copy image", "Copy the print-out to the clipboard as image (Ctrl+I)", &copyImage);
    addButton(buttons, "Save PNG...", "Save the print-out as a PNG file", &save);
    gtk_box_pack_start(box, buttons, FALSE, FALSE, 4);

    drawing = gtk_decls.gtk_drawing_area_new();
    connect(drawing, "draw", &drawPaper);
    connect(drawing, "size-allocate", &drawingAllocated);
    scrolled = printer_window.gtk_scrolled_window_new(null, null);
    printer_window.gtk_scrolled_window_set_policy(scrolled, printer_window.GTK_POLICY_AUTOMATIC, GTK_POLICY_ALWAYS);
    gtk_decls.gtk_container_add(scrolled, drawing);
    gtk_box_pack_start(box, scrolled, TRUE, TRUE, 0);
    resizeDrawing();
}

fn isShown() bool {
    return window != null and printer_window.gtk_widget_get_visible(window) != 0;
}

pub fn martelWindowShow() void {
    if (comptime !ir_printing) return;
    if (headlessMode) return;
    if (window == null) {
        createWindow();
        placeWindow();
        printer_window.gtk_widget_show_all(window);
        return;
    }
    if (!isShown()) {
        placeWindow();
    }
    printer_window.gtk_window_present(window);
}

pub fn martelWindowHide() void {
    if (isShown()) {
        hide();
    }
}

pub fn martelWindowToggle() void {
    if (isShown()) {
        hide();
    } else {
        martelWindowShow();
    }
}

// The byte martelWindowByte hands the GTK thread, which guiRunSync waits for.
var pending_byte: u8 = 0;

/// Decodes one byte. The window is GTK's, so a byte from the calculator thread is decoded
/// on the GTK thread.
pub fn martelWindowByte(c: u8) void {
    if (comptime !ir_printing) return;
    pending_byte = c;
    printer_window.guiRunSync(&decodePending, null);
}

fn decodePending(unused: ?*anyopaque) callconv(.c) void {
    _ = unused;
    if (!isShown()) {
        martelWindowShow();
    }
    martelByte(pending_byte);
    resizeDrawing();
}
