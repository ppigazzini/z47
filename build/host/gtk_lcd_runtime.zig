// SPDX-License-Identifier: GPL-3.0-only
// The simulator's LCD buffer: upstream's c47-gtk/hal/lcd.c.
const std = @import("std");

// lcd_buffer holds one bit per pixel with the DMCP polarity: a set bit is a
// white pixel and a clear bit a black one. LCD_write_line paints it that way,
// bitblt24's BLT_OR clears bits (draws black) and BLT_ANDN sets them (draws
// white), and lcd_fill_rect takes its val as a flag, not as a byte: 0 selects
// BLT_ANDN and fills white, anything else selects BLT_OR and fills black. The
// names LCD_SET_VALUE (0, fills white) and LCD_EMPTY_VALUE (255, fills black)
// come from dmcp.h and are the other way round from what they suggest.
const SCREEN_WIDTH: u32 = 400;
const SCREEN_HEIGHT: u32 = 240;
const ON_PIXEL: u32 = 0x303030;
const OFF_PIXEL: u32 = 0xe0e0e0;
const LCD_LINE_SIZE: u32 = 50;
// defines.h: the simulator with an on-screen keyboard keeps the standard screen.
const BIG_SCREEN_COEF: c_int = 1;
const GDK_PRIORITY_REDRAW: c_int = 120; // G_PRIORITY_HIGH_IDLE + 20
const G_SOURCE_REMOVE: c_int = 0;
const CAIRO_FORMAT_RGB24: c_int = 1;
const CAIRO_FILTER_FAST: c_int = 0;
const BLT_OR: c_int = 0;
const BLT_ANDN: c_int = 1;
const BLT_XOR: c_int = 2;
const BLT_NONE: c_int = 0;
const BLT_SET: c_int = 1;

extern var lcd_buffer: [*c]u8;
extern var screenData: [*c]u32;
extern var screenStride: c_short;
extern var screen: ?*anyopaque;
extern var headlessMode: bool;
extern var backToDMCP: bool;
extern var screenUpdatingMode: u8;

const GMutex = extern union { p: ?*anyopaque, i: [2]c_uint };

extern fn abort() noreturn;
extern fn printf(format: [*c]const u8, ...) c_int;
extern fn g_mutex_lock(mutex: *GMutex) void;
extern fn g_mutex_unlock(mutex: *GMutex) void;
extern fn g_idle_add_full(priority: c_int, function: *const fn (?*anyopaque) callconv(.c) c_int, data: ?*anyopaque, notify: ?*const fn (?*anyopaque) callconv(.c) void) c_uint;
extern fn gtk_widget_queue_draw_area(widget: ?*anyopaque, x: c_int, y: c_int, width: c_int, height: c_int) void;
extern fn fnScreenDump(unusedButMandatoryParameter: u16) void;

var screenMutex: GMutex = .{ .p = null }; // guards screenData, which the calculator thread writes and the GTK thread paints from
var damageTop: c_int = SCREEN_HEIGHT; // the band of GTK rows written since the last redraw request
var damageBottom: c_int = -1;
var redrawQueued: bool = false;
var bufCleared: c_int = 0;

fn linePtr(row: u32) [*c]u8 {
    return lcd_buffer + (52 * row);
}

pub export fn lcd_line_addr(row: c_int) callconv(.c) [*c]u8 {
    if (row < 0 or row >= SCREEN_HEIGHT) {
        _ = printf("lcd_line_addr: row out of range\n");
        abort();
    }

    linePtr(@intCast(row))[0] = 1;
    return linePtr(@intCast(row)) + 2;
}

fn queueScreenDraw(unused: ?*anyopaque) callconv(.c) c_int {
    _ = unused;
    g_mutex_lock(&screenMutex);
    const top = damageTop;
    const bottom = damageBottom;
    damageTop = SCREEN_HEIGHT;
    damageBottom = -1;
    redrawQueued = false;
    g_mutex_unlock(&screenMutex);
    if (screen != null and bottom >= top) {
        gtk_widget_queue_draw_area(screen, 0, top * BIG_SCREEN_COEF, @as(c_int, SCREEN_WIDTH) * BIG_SCREEN_COEF, (bottom - top + 1) * BIG_SCREEN_COEF);
    }
    return G_SOURCE_REMOVE;
}

pub export fn LCD_write_line(line_buf: [*c]u8) callconv(.c) void {
    if (line_buf[1] >= SCREEN_HEIGHT) {
        _ = printf("LCD_write_line: row out of range\n");
        abort();
    }

    const row: u32 = line_buf[1];
    const stride: usize = @intCast(screenStride);
    const line_start = screenData + ((SCREEN_HEIGHT - row) * stride) - 1;

    g_mutex_lock(&screenMutex);
    var i: u32 = 0;
    while (i < 50) : (i += 1) {
        const tmp_char: u8 = line_buf[i + 2];
        var j: u32 = 0;
        while (j < 8) : (j += 1) {
            const pixel = if (((tmp_char >> @intCast(j)) & 1) != 0) OFF_PIXEL else ON_PIXEL;
            (line_start - (i * 8) - j)[0] = pixel;
        }
    }

    line_buf[0] = 0; // Mark updated
    const gtkRow: c_int = @intCast(SCREEN_HEIGHT - row - 1);
    damageTop = @min(damageTop, gtkRow);
    damageBottom = @max(damageBottom, gtkRow);
    const queue = !redrawQueued and !headlessMode and screen != null;
    if (queue) {
        redrawQueued = true;
    }
    g_mutex_unlock(&screenMutex);
    if (queue) {
        _ = g_idle_add_full(GDK_PRIORITY_REDRAW - 1, &queueScreenDraw, null, null); // GTK draws on the main thread
    }
}

extern fn cairo_image_surface_create_for_data(data: [*c]u32, format: c_int, width: c_int, height: c_int, stride: c_int) ?*anyopaque;
extern fn cairo_scale(cr: ?*anyopaque, sx: f64, sy: f64) void;
extern fn cairo_set_source_surface(cr: ?*anyopaque, surface: ?*anyopaque, x: f64, y: f64) void;
extern fn cairo_surface_mark_dirty(surface: ?*anyopaque) void;
extern fn cairo_get_source(cr: ?*anyopaque) ?*anyopaque;
extern fn cairo_pattern_set_filter(pattern: ?*anyopaque, filter: c_int) void;
extern fn cairo_paint(cr: ?*anyopaque) void;
extern fn cairo_surface_destroy(surface: ?*anyopaque) void;
extern fn gdk_pixbuf_get_from_surface(surface: ?*anyopaque, src_x: c_int, src_y: c_int, width: c_int, height: c_int) ?*anyopaque;
extern fn g_object_unref(object: ?*anyopaque) void;
extern fn gdk_atom_intern_static_string(name: [*:0]const u8) ?*anyopaque;
extern fn gtk_clipboard_get(selection: ?*anyopaque) ?*anyopaque;
extern fn gtk_clipboard_clear(clipboard: ?*anyopaque) void;
extern fn gtk_clipboard_set_text(clipboard: ?*anyopaque, text: [*:0]const u8, len: c_int) void;
extern fn gtk_clipboard_set_image(clipboard: ?*anyopaque, pixbuf: ?*anyopaque) void;

pub export fn drawScreen(widget: ?*anyopaque, cr: ?*anyopaque, data: ?*anyopaque) callconv(.c) c_int {
    _ = widget;
    _ = data;
    if (headlessMode) return 0;

    g_mutex_lock(&screenMutex);
    const imageSurface = cairo_image_surface_create_for_data(screenData, CAIRO_FORMAT_RGB24, SCREEN_WIDTH, SCREEN_HEIGHT, @as(c_int, screenStride) * 4);
    if (BIG_SCREEN_COEF != 1) {
        cairo_scale(cr, BIG_SCREEN_COEF, BIG_SCREEN_COEF);
    }
    cairo_set_source_surface(cr, imageSurface, 0, 0);
    cairo_surface_mark_dirty(imageSurface);
    cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_FAST); // Quartz antialiases GOOD at device scale, so a 1 px damage strip covers its row only in part.
    cairo_paint(cr);
    cairo_surface_destroy(imageSurface);
    g_mutex_unlock(&screenMutex);

    return 0;
}

// A band of screen rows the clipboard takes as an image.
const ScreenBand = extern struct {
    first: c_int,
    count: c_int,
};

// guiRunSync, bound at the band it hands the GTK thread.
extern fn guiRunSync(func: *const fn (band: *const ScreenBand) callconv(.c) void, data: *const ScreenBand) void;

// Puts a band of screen rows on the clipboard as an image
fn copyScreenBandToClipboard(band: *const ScreenBand) callconv(.c) void {
    const clipboard = gtk_clipboard_get(gdk_atom_intern_static_string("CLIPBOARD"));
    gtk_clipboard_clear(clipboard);
    gtk_clipboard_set_text(clipboard, "", 0); //JM FOUND TIP TO PROPERLY CLEAR CLIPBOARD

    g_mutex_lock(&screenMutex);
    const imageSurface = cairo_image_surface_create_for_data(screenData, CAIRO_FORMAT_RGB24, SCREEN_WIDTH, SCREEN_HEIGHT, @as(c_int, screenStride) * 4);
    const pixbuf = gdk_pixbuf_get_from_surface(imageSurface, 0, band.first, SCREEN_WIDTH, band.count);
    cairo_surface_destroy(imageSurface);
    g_mutex_unlock(&screenMutex);
    gtk_clipboard_set_image(clipboard, pixbuf);
    g_object_unref(pixbuf);
}

pub export fn copyScreenToClipboard() callconv(.c) void {
    const band: ScreenBand = .{ .first = 0, .count = SCREEN_HEIGHT };
    guiRunSync(&copyScreenBandToClipboard, &band);
}

pub export fn copyMenuToClipboard() callconv(.c) void {
    const band: ScreenBand = .{ .first = 170, .count = SCREEN_HEIGHT - 170 };
    if (!snapMenusOk()) {
        return;
    }
    guiRunSync(&copyScreenBandToClipboard, &band);
}

// The X register band to the clipboard, the bold numericFont band fnSNAPX writes
// to disk. BOLD is forced, the band repainted, grabbed, and the flag put back.
pub export fn copyRegisterXImageToClipboard() callconv(.c) void {
    const boldWasSet = getSystemFlag(FLAG_BOLD);
    const band: ScreenBand = .{
        .first = Y_POSITION_OF_REGISTER_X_LINE - @as(c_int, if (getRegisterDataType(REGISTER_X) == dtString) 0 else 3),
        .count = Y_POSITION_OF_MENU_TOP - Y_POSITION_OF_REGISTER_X_LINE,
    };

    if (!snapRegistersOk()) {
        return;
    }
    setSystemFlag(FLAG_BOLD);
    screenUpdatingMode = SCRUPD_AUTO;
    refreshScreen(165);
    lcd_refresh(); // the grab takes screenData, which gets the bold line when it is pushed
    guiRunSync(&copyScreenBandToClipboard, &band);
    if (!boldWasSet) {
        clearSystemFlag(FLAG_BOLD);
        screenUpdatingMode = SCRUPD_AUTO; // force a full repaint, else the X line stays bold on screen
        refreshScreen(166);
    }
}

// SNAP_REGISTERS_OK / SNAP_MENUS_OK (defines.h): valid in any mode bar a SHOW page.
const MNU_SHOW: i16 = 3119;
const FLAG_BOLD: c_int = 0x8069;
const REGISTER_X: i16 = 100;
const dtString: u32 = 5;
const SCRUPD_AUTO: u8 = 0x00;
const Y_POSITION_OF_REGISTER_X_LINE: c_int = 132;
const Y_POSITION_OF_MENU_TOP: c_int = 171; // SCREEN_HEIGHT - SOFTMENU_HEIGHT*3
extern fn currentMenu() i16;
extern fn getSystemFlag(flag: c_int) bool;
extern fn setSystemFlag(flag: c_uint) void;
extern fn clearSystemFlag(flag: c_uint) void;
extern fn getRegisterDataType(regist: i16) u32;
extern fn refreshScreen(source: u16) void;
fn snapRegistersOk() bool {
    return currentMenu() != -MNU_SHOW;
}
fn snapMenusOk() bool {
    return currentMenu() != -MNU_SHOW;
}

pub export fn lcd_clear_buf() callconv(.c) void {
    var row: u32 = 0;
    while (row < SCREEN_HEIGHT) : (row += 1) {
        const line_buf = linePtr(row);

        var c: u32 = 2;
        while (c < 52) : (c += 1) {
            line_buf[c] = 255;
        }

        line_buf[1] = @intCast(SCREEN_HEIGHT - row - 1);
        line_buf[0] = 1;
        LCD_write_line(line_buf);
    }
}

pub export fn lcd_refresh() callconv(.c) void {
    var row: u32 = 0;
    while (row < SCREEN_HEIGHT) : (row += 1) {
        if (linePtr(row)[0] != 0) { // check dirty flag byte for line
            LCD_write_line(linePtr(row));
        }
    }
}

// lcd_refresh for the simulator, which pushes at once and has nothing to wait for
pub export fn lcd_refresh_dma() callconv(.c) void {
    lcd_refresh();
}

pub export fn lcd_refresh_wait() callconv(.c) void {
    lcd_refresh();
}

// write every line regardless update mark
pub export fn lcd_forced_refresh() callconv(.c) void {
    var row: u32 = 0;
    while (row < SCREEN_HEIGHT) : (row += 1) {
        LCD_write_line(linePtr(row));
    }
}

// The simulator window has no power state: switching the LCD off ends the main
// loop, and so the simulator.
pub export fn LCD_power_on() callconv(.c) void {}

pub export fn LCD_power_off(clear: c_int) callconv(.c) void {
    _ = clear;
    backToDMCP = true; // the simulator closes when the calculator switches off
}

pub export fn draw_power_off_image(allow_errors: c_int) callconv(.c) void {
    _ = allow_errors;
}

pub export fn lcd_set_buf_cleared(val: c_int) callconv(.c) void {
    bufCleared = val;
}

pub export fn lcd_get_buf_cleared() callconv(.c) c_int {
    return bufCleared;
}

pub export fn lcd_refresh_lines(ln: u8, cnt: u8) callconv(.c) void {
    if (@as(u16, ln) + @as(u16, cnt) >= SCREEN_HEIGHT) {
        _ = printf("lcd_refresh_lines: range out of bounds\n");
        abort();
    }

    var row: u32 = ln;
    while (row < @as(u32, ln) + @as(u32, cnt)) : (row += 1) {
        LCD_write_line(linePtr(row));
    }
}

// write a capture of the screen, as SNAP does
pub export fn create_screenshot(report_error: c_int) callconv(.c) c_int {
    _ = report_error;
    fnScreenDump(0);
    return 0;
}

pub export fn bitblt24(x_in: u32, dx: u32, y: u32, val: u32, blt_op: c_int, fill: c_int) callconv(.c) void {
    if (dx < 1 or dx > 24) return;
    if (x_in >= SCREEN_WIDTH or x_in + dx > SCREEN_WIDTH) return;

    const x = SCREEN_WIDTH - dx - x_in;
    const byte_i = x >> 3;
    const bit_off = x & 7;
    const lowmask = (@as(u32, 1) << @intCast(dx)) - 1;
    const bytes_needed = (bit_off + dx + 7) / 8;

    const srcbits: u32 = (val & lowmask) << @intCast(bit_off);
    // BLT_SET: the dx columns are written white before BLT_OR and black before BLT_ANDN
    const fillbits: u32 = if (fill == BLT_SET) lowmask << @intCast(bit_off) else 0;

    const srcbytes = [4]u8{
        @truncate(srcbits >> 0),
        @truncate(srcbits >> 8),
        @truncate(srcbits >> 16),
        @truncate(srcbits >> 24),
    };
    const fillbytes = [4]u8{
        @truncate(fillbits >> 0),
        @truncate(fillbits >> 8),
        @truncate(fillbits >> 16),
        @truncate(fillbits >> 24),
    };

    const base = lcd_buffer + (y * (LCD_LINE_SIZE + 2)) + byte_i + 2;

    var i: u32 = 0;
    while (i < bytes_needed) : (i += 1) {
        switch (blt_op) {
            BLT_OR => base[i] = (base[i] | fillbytes[i]) & ~srcbytes[i],
            BLT_XOR => base[i] ^= srcbytes[i],
            BLT_ANDN => base[i] = (base[i] & ~fillbytes[i]) | srcbytes[i],
            else => return,
        }
    }

    lcd_buffer[y * (LCD_LINE_SIZE + 2)] = 1;
}

pub export var clearScreenCounter: i16 = 0;

pub export fn lcd_fill_rect(x: u32, y: u32, dx: u32, dy: u32, val: c_int) callconv(.c) void {
    // Unsigned wraparound (as in C) so an off-screen rect from a negative-width
    // caller is rejected by the bounds test rather than panicking.
    const end_x = x +% dx;
    const end_y = y +% dy;

    if (end_x > SCREEN_WIDTH or end_y > SCREEN_HEIGHT) return;

    // val is a flag: 0 (LCD_SET_VALUE) fills white through BLT_ANDN, anything
    // else fills black through BLT_OR.
    const blt_op: c_int = if (val != 0) BLT_OR else BLT_ANDN;

    var col: u32 = x;
    while (col < end_x) : (col += 24) {
        const cols = if (end_x - col < 24) (end_x - col) else 24;

        var line: u32 = y;
        while (line < end_y) : (line += 1) {
            bitblt24(col, cols, line, 0xFFFFFF, blt_op, BLT_NONE);
        }
    }
}

// Reads one pixel off the surface LCD_write_line writes, so a capture takes an
// overlay too, not only what the composition left in lcd_buffer. The screen
// and menu dumps use it to serialise the LCD into a BMP. bool_t is a one-byte
// 0/1 here.
pub export fn lcd_buffer_pixel_on(x: u32, y: u32) callconv(.c) u8 {
    if (x >= SCREEN_WIDTH or y >= SCREEN_HEIGHT) {
        return 0;
    }
    const stride: usize = @intCast(screenStride);
    return @intFromBool(screenData[(y + 1) * stride - SCREEN_WIDTH + x] == ON_PIXEL);
}
